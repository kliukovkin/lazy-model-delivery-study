#!/usr/bin/env bash
# Campaign XI (v14), REGISTRY host (the campaign X recipe, unchanged): download the pinned revision of
# Qwen/Qwen2.5-32B-Instruct anonymously, verify every shard's sha256 against the
# Hub's (loader/files.json, from the Hub API), build the model image exactly as
# the synthetic one was built (docker build of a busybox:1.36 image, one COPY per
# layer, gzip, push; then ctr-remote image convert --oci --estargz, push), and
# build the loader image.
#
# Layers: all image files in file-name order, a new layer whenever the next file
# would take the current one past 20 GB. Files: the 17 safetensors shards and the
# 6 json files of the revision (PRE-REGISTRATION-v13 "Files").
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REG_PORT=5000
REPO="Qwen/Qwen2.5-32B-Instruct"
FILES_JSON="${HERE}/loader/files.json"
REV=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["revision"])' "${FILES_JSON}")
DL=/data/v14/hf/${REV}
WORK=/data/v14/build
OUT=/data/v14/build-record
MODEL_IMG_GZ="localhost:${REG_PORT}/qwen2.5-32b-instruct:gzip-${REV:0:12}"
MODEL_IMG="localhost:${REG_PORT}/qwen2.5-32b-instruct:estargz-${REV:0:12}"
LOADER_IMG="localhost:${REG_PORT}/v14-loader:1"
LAYER_MAX=20000000000
log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" >&2; }
mkdir -p "${DL}" "${WORK}" "${OUT}" /data/tmp

# ------------------------------------------------------------------ download
log "downloading ${REPO} @ ${REV} (anonymous)"
python3 - "${FILES_JSON}" > "${OUT}/download-list.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for s in d["shards"]:
    print(s["name"], s["bytes"], s["sha256"])
for s in d["json"]:
    print(s["name"], s["bytes"], "-")
PY
fetch() { # fetch <name> <bytes>
  local n="$1" b="$2" have
  have=$(stat -c %s "${DL}/${n}" 2>/dev/null || echo 0)
  if [ "${have}" = "${b}" ]; then echo "present ${n}"; return 0; fi
  curl -sSfL --retry 5 --retry-delay 5 -A bench-client -o "${DL}/${n}.part" \
    "https://huggingface.co/${REPO}/resolve/${REV}/${n}" && mv "${DL}/${n}.part" "${DL}/${n}"
  echo "fetched ${n} $(stat -c %s "${DL}/${n}")"
}
export -f fetch; export DL REPO REV
T0=$(date +%s)
awk '{print $1, $2}' "${OUT}/download-list.txt" | xargs -P 6 -n 2 bash -c 'fetch "$0" "$1"' | tee "${OUT}/download.log"
echo "download_s=$(( $(date +%s) - T0 ))" >> "${OUT}/download.log"

log "verifying sizes and sha256 against the Hub"
FAIL=0
: > "${OUT}/verify.txt"
while read -r n b want; do
  got_b=$(stat -c %s "${DL}/${n}")
  if [ "${got_b}" != "${b}" ]; then echo "SIZE-MISMATCH ${n} ${got_b} != ${b}" | tee -a "${OUT}/verify.txt"; FAIL=1; continue; fi
  if [ "${want}" != "-" ]; then
    got=$(sha256sum "${DL}/${n}" | awk '{print $1}')
    if [ "${got}" = "${want}" ]; then echo "OK ${n} ${b} ${got}" >> "${OUT}/verify.txt"
    else echo "SHA-MISMATCH ${n} ${got} != ${want}" | tee -a "${OUT}/verify.txt"; FAIL=1; fi
  else
    echo "OK-SIZE ${n} ${b} (not LFS; size checked)" >> "${OUT}/verify.txt"
  fi
done < "${OUT}/download-list.txt"
[ "${FAIL}" = 0 ] || { log "verification FAILED -- refusing to build"; exit 1; }
log "all $(grep -c '^OK' "${OUT}/verify.txt") files verified"

# ------------------------------------------------------------------ model image
if ! curl -sf "http://localhost:${REG_PORT}/v2/qwen2.5-32b-instruct/manifests/gzip-${REV:0:12}" >/dev/null 2>&1; then
  rm -rf "${WORK}/ctx"; mkdir -p "${WORK}/ctx"
  python3 - "${DL}" "${WORK}/ctx" "${LAYER_MAX}" > "${OUT}/layers.txt" <<'PY'
import os, sys
src, ctx, lim = sys.argv[1], sys.argv[2], int(sys.argv[3])
files = sorted(f for f in os.listdir(src) if not f.endswith(".part"))
layer, size = 0, 0
os.makedirs(os.path.join(ctx, "layer-0"), exist_ok=True)
for f in files:
    b = os.path.getsize(os.path.join(src, f))
    if size > 0 and size + b > lim:
        layer += 1; size = 0
        os.makedirs(os.path.join(ctx, "layer-%d" % layer), exist_ok=True)
    os.link(os.path.join(src, f), os.path.join(ctx, "layer-%d" % layer, f))
    size += b
    print("layer-%d %s %d" % (layer, f, b))
print("layers=%d" % (layer + 1))
PY
  n=$(awk -F= '/^layers=/{print $2}' "${OUT}/layers.txt")
  { echo "FROM busybox:1.36"
    echo 'RUN echo "kserve:x:10:10:kserve:/:/bin/sh" >> /etc/passwd'
    for i in $(seq 0 $(( n - 1 ))); do echo "COPY layer-${i} /models/qwen2.5-32b-instruct"; done
  } > "${WORK}/ctx/Dockerfile"
  cp "${WORK}/ctx/Dockerfile" "${OUT}/Dockerfile.model"
  log "docker build (${n} layers, gzip)"
  docker build -q -t "${MODEL_IMG_GZ}" "${WORK}/ctx" | tee "${OUT}/docker-build.txt"
  docker push "${MODEL_IMG_GZ}" > "${OUT}/docker-push.txt"
  docker rmi "${MODEL_IMG_GZ}" >/dev/null 2>&1 || true
  docker builder prune -af >/dev/null 2>&1 || true
fi
if ! curl -sf -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' \
     "http://localhost:${REG_PORT}/v2/qwen2.5-32b-instruct/manifests/estargz-${REV:0:12}" >/dev/null 2>&1; then
  log "eStargz conversion (ctr-remote image convert --oci --estargz)"
  # shellcheck disable=SC2024  # root runs ctr-remote; the log is ours
  sudo bash -c "
    export TMPDIR=/data/tmp
    set -e
    ctr-remote image pull --plain-http ${MODEL_IMG_GZ}
    ctr-remote image convert --oci --estargz ${MODEL_IMG_GZ} ${MODEL_IMG}
    ctr-remote image push --plain-http ${MODEL_IMG} ${MODEL_IMG}
    echo CONVERT_DONE_OK
  " > "${OUT}/estargz-convert.log" 2>&1
  tail -2 "${OUT}/estargz-convert.log"
fi

# ------------------------------------------------------------------ loader image
if ! curl -sf "http://localhost:${REG_PORT}/v2/v14-loader/manifests/1" -H 'Accept: application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json' >/dev/null 2>&1; then
  rm -rf "${WORK}/loader"; cp -R "${HERE}/loader" "${WORK}/loader"
  log "building the loader image"
  docker build -t "${LOADER_IMG}" "${WORK}/loader" > "${OUT}/loader-build.txt" 2>&1
  docker push "${LOADER_IMG}" > "${OUT}/loader-push.txt"
fi
docker run --rm --network none "${LOADER_IMG}" python -c "import sys, torch, safetensors, numpy; print('python', sys.version.split()[0], 'torch', torch.__version__, 'safetensors', safetensors.__version__, 'numpy', numpy.__version__)" | tee "${OUT}/loader-versions.txt"
grep -o "python:3.12-slim@sha256:[0-9a-f]*" "${OUT}/loader-build.txt" | head -1 > "${OUT}/loader-base-digest.txt" || true

# ------------------------------------------------------------------ record digests
A='Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json'
{ echo "revision=${REV}"
  echo "model_image=${MODEL_IMG}"
  echo "model_image_digest=$(curl -sI -H "${A}" "http://localhost:${REG_PORT}/v2/qwen2.5-32b-instruct/manifests/estargz-${REV:0:12}" | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r')"
  echo "model_image_gzip=${MODEL_IMG_GZ}"
  echo "model_image_gzip_digest=$(curl -sI -H "${A}" "http://localhost:${REG_PORT}/v2/qwen2.5-32b-instruct/manifests/gzip-${REV:0:12}" | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r')"
  echo "loader_image=${LOADER_IMG}"
  echo "loader_image_digest=$(curl -sI -H "${A}" "http://localhost:${REG_PORT}/v2/v14-loader/manifests/1" | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r')"
  echo "loader_base=$(cat "${OUT}/loader-base-digest.txt" 2>/dev/null)"
  echo "built_utc=$(date -u +%FT%TZ)"
} | tee "${OUT}/IMAGES.txt"
grep -q 'model_image_digest=sha256:' "${OUT}/IMAGES.txt" || { log "model image digest missing"; exit 1; }
grep -q 'loader_image_digest=sha256:' "${OUT}/IMAGES.txt" || { log "loader image digest missing"; exit 1; }
# the eStargz manifest's layers, for the record
curl -s -H "${A}" "http://localhost:${REG_PORT}/v2/qwen2.5-32b-instruct/manifests/estargz-${REV:0:12}" > "${OUT}/estargz-manifest.json"
echo "V13 REGISTRY BUILD OK"
