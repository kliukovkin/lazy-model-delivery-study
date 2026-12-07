#!/usr/bin/env bash
# Campaign XI (v14) trial: replication of campaign X with a corrected precondition.
# PRE-REGISTRATION-v14.md is the design (campaign X's trial procedure, plus the cache
# root as a parameter); this script is its procedure.
#
#   95-v14-trial.sh run  <label> KEY=VALUE...   WORKSTATION: one trial end to end
#   95-v14-trial.sh node <label> KEY=VALUE...   NODE: the trial itself (launched by `run`)
#
# Parameters (written into meta.txt):
#   BIN=UP|OLD|NEW     UP = upstream v0.18.2 release (no [cache_accounting] stanza, as
#                      campaign II's vanilla arm); OLD = c2-eviction @ 6e87e34e; NEW =
#                      c2-eviction-r1 @ db9d2812. sha256 of both running daemons asserted.
#   PREFILL=0|90       90: a filler on the cache partition sized so that df Use% is 90%
#                      before the pod starts (Use% = used / (used + avail), as df prints it)
#   BUDGET=<bytes>     [cache_accounting.budget] bytes for OLD/NEW (queue_size 8192, shipped)
#   SHARDS=a:b         optional: loader shard index range (smoke reads one shard)
#   ROOT=100|160       cache partition bound at /cache-root: /cache-part (97.8 GB by df)
#                      or /cache-part-160 (156.4 GB), switched as in campaign IX
set -euo pipefail
MODE="${1:?usage: 95-v14-trial.sh <run|node> <label> KEY=VALUE...}"
LABEL="${2:?label}"
shift 2
PARAMS=("$@")
BIN=""; PREFILL=0; BUDGET=80000000000; SHARDS=""; ROOT=100
for kv in "${PARAMS[@]}"; do
  case "${kv}" in
    BIN=*) BIN="${kv#*=}";; PREFILL=*) PREFILL="${kv#*=}";; BUDGET=*) BUDGET="${kv#*=}";; SHARDS=*) SHARDS="${kv#*=}";; ROOT=*) ROOT="${kv#*=}";;
    *) echo "unknown parameter ${kv}" >&2; exit 2;;
  esac
done
case "${BIN}" in UP|OLD|NEW) ;; *) echo "BIN must be UP, OLD or NEW" >&2; exit 2;; esac
case "${PREFILL}" in 0|90) ;; *) echo "PREFILL must be 0 or 90" >&2; exit 2;; esac
case "${ROOT}" in 100|160) ;; *) echo "ROOT must be 100 or 160" >&2; exit 2;; esac
QS=8192; SAMPLE_S=15; FAST_S=2

# =================================================================== workstation
if [ "${MODE}" = "run" ]; then
  HERE="$(cd "$(dirname "$0")" && pwd)"
  RES="${HERE}/../results"
  REGOUT="${RES}/v14/${LABEL}-registry"; mkdir -p "${REGOUT}"
  log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${HERE}/../TIMELINE.txt" >&2; }
  R="/data/v14/${LABEL}"
  log "trial ${LABEL}: ${PARAMS[*]}: registry baseline + NIC sampler"
  "${HERE}/rsh.sh" reg "set -e; mkdir -p ${R}
    IFACE=\$(ip -o -4 route show to default | awk '{print \$5}' | head -1)
    sudo docker logs registry 2>&1 | wc -l > ${R}/reglog-offset-before.txt
    echo iface=\${IFACE} > ${R}/egress.txt
    echo tx_before=\$(awk -v i=\"\${IFACE}:\" '\$1==i {print \$10}' /proc/net/dev) >> ${R}/egress.txt
    echo window_begin_epoch=\$(date +%s.%N) >> ${R}/egress.txt
    echo window_begin_utc=\$(date -u +%FT%T.%3NZ) >> ${R}/egress.txt
    rm -f ${R}/nic.csv ${R}/.nic-stop
    setsid nohup bash ~/bench/81-v12-nic-sampler.sh \${IFACE} ${R}/nic.csv ${R}/.nic-stop >/dev/null 2>&1 < /dev/null & disown"
  log "trial ${LABEL}: launching node side (detached)"
  ( "${HERE}/rsh.sh" -n node1 "cd ~/bench && rm -f /data/v14-done-${LABEL}; setsid nohup sg docker -c 'bash ~/bench/95-v14-trial.sh node ${LABEL} ${PARAMS[*]}' > ~/bench/v14-${LABEL}.log 2>&1 < /dev/null & disown; exit 0" >/dev/null 2>&1 || true ) &
  sleep 20
  ok=0
  for _ in $(seq 1 600); do
    if "${HERE}/rsh.sh" node1 "test -f /data/v14-done-${LABEL}" >/dev/null 2>&1; then ok=1; break; fi
    if ! "${HERE}/rsh.sh" node1 "pgrep -f '[9]5-v14-trial.sh node ${LABEL} ' >/dev/null" >/dev/null 2>&1; then
      sleep 5
      "${HERE}/rsh.sh" node1 "test -f /data/v14-done-${LABEL}" >/dev/null 2>&1 && { ok=1; break; }
      log "trial ${LABEL}: node script is gone and no done marker"; break
    fi
    sleep 15
  done
  log "trial ${LABEL}: node side finished (ok=${ok}); cutting registry window"
  "${HERE}/rsh.sh" reg "set -e
    touch ${R}/.nic-stop
    IFACE=\$(awk -F= '/^iface=/{print \$2}' ${R}/egress.txt)
    TX0=\$(awk -F= '/^tx_before=/{print \$2}' ${R}/egress.txt)
    TX1=\$(awk -v i=\"\${IFACE}:\" '\$1==i {print \$10}' /proc/net/dev)
    { echo tx_after=\${TX1}; echo window_end_epoch=\$(date +%s.%N); echo window_end_utc=\$(date -u +%FT%T.%3NZ)
      echo tx_delta_bytes=\$(( TX1 - TX0 )); } >> ${R}/egress.txt
    sudo docker logs registry 2>&1 | tail -n +\$(( \$(cat ${R}/reglog-offset-before.txt) + 1 )) > ${R}/registry-access.log || true"
  "${HERE}/rsh.sh" reg "python3 - ${R}/registry-access.log" > "${REGOUT}/registry-blobs.txt" <<'PY'
import re, sys, collections
tot = collections.Counter(); cnt = collections.Counter(); allb = 0
for line in open(sys.argv[1], errors="replace"):
    if "response completed" not in line and "http.response.written" not in line:
        continue
    u = re.search(r'http\.request\.uri="([^"]+)"', line)
    w = re.search(r'http\.response\.written=(\d+)', line)
    if not (u and w):
        continue
    n = int(w.group(1)); allb += n
    m = re.search(r'/blobs/(sha256:[0-9a-f]+)', u.group(1))
    key = m.group(1) if m else u.group(1)
    tot[key] += n; cnt[key] += 1
print("total_response_bytes=%d" % allb)
print("total_response_GB=%.3f" % (allb / 1e9))
print()
print("%-75s %10s %16s" % ("blob/uri", "requests", "bytes"))
for k, v in tot.most_common(40):
    print("%-75s %10d %16d" % (k, cnt[k], v))
PY
  for f in egress.txt reglog-offset-before.txt nic.csv; do
    "${HERE}/rsh.sh" reg "cat ${R}/${f}" > "${REGOUT}/${f}" 2>/dev/null || true
  done
  "${HERE}/rsh.sh" reg "gzip -c ${R}/registry-access.log" > "${REGOUT}/registry-access.log.gz" 2>/dev/null || true
  "${HERE}/rsh.sh" node1 "cat ~/bench/v14-${LABEL}.log" > "${RES}/v14/${LABEL}-node-driver.log" 2>&1 || true
  "${HERE}/92-fetch.sh" "v14/${LABEL}" node1 || log "WARN: fetch failed for ${LABEL}"
  log "trial ${LABEL}: collected"
  cat "${RES}/v14/${LABEL}/SUMMARY.txt" 2>/dev/null || true
  [ "${ok}" = 1 ]
  exit $?
fi

# =================================================================== node
[ "${MODE}" = "node" ] || { echo "mode must be run or node" >&2; exit 2; }
. "$(dirname "$0")/env.sh"
export CACHE_BUDGET_BYTES="${BUDGET}"
. "$(dirname "$0")/lib.sh"
need docker; need kubectl
# MODEL_IMG, LOADER_IMG: written by 96-v14-campaign.sh from the registry build record
# shellcheck disable=SC1091
. "$(dirname "$0")/IMAGES.env"
: "${MODEL_IMG:?IMAGES.env must set MODEL_IMG}" "${LOADER_IMG:?IMAGES.env must set LOADER_IMG}"

OUT="${RESULTS_DIR}/v14/${LABEL}"
DONE="/data/v14-done-${LABEL}"
STEPFILE="${OUT}/.step"
rm -rf "${OUT}" "${OUT}-INVALID" "${DONE}"; mkdir -p "${OUT}"
POD="v14-$(echo "${LABEL}" | tr '[:upper:]' '[:lower:]')"
N="$(NODE_CTR)"
CFG=/etc/containerd-stargz-grpc/config.toml
CFG_OURS=/data/v14-config-ours.toml
FILLERF="${STARGZ_CACHE_MOUNT}/v14filler.img"
LOW=$(awk -v b="${BUDGET}" -v w="${CACHE_LOW_WM}" 'BEGIN{printf "%.0f", b*w}')
HIGH=$(awk -v b="${BUDGET}" -v w="${CACHE_HIGH_WM}" 'BEGIN{printf "%.0f", b*w}')
case "${BIN}" in
  UP)  BINDIR=/data/stargz-bin;  WANT_SHA="release ${STARGZ_VER}";;
  OLD) BINDIR="${BIN_OLD_DIR}"; WANT_SHA="${OLD_SHA}";;
  NEW) BINDIR="${BIN_NEW_DIR}"; WANT_SHA="${NEW_SHA}";;
esac
REB0=0

assert_kubelet_wont_evict() {
  local t; t="$(kubelet_eviction_thresholds)"
  echo "kubelet_eviction=${t}"; echo "asserted_utc=$(date -u +%FT%TZ)"
  kubelet_eviction_disabled || die "kubelet would evict on a full partition (thresholds: ${t})"
}
flag() { echo "$2" >> "${OUT}/FLAG-$1.txt"; log "FLAG $1: $2"; }
invalid() { echo "$1" > "${OUT}/WHY-INVALID.txt"; mv "${OUT}" "${OUT}-INVALID"; touch "${DONE}"; exit 1; }
fs_df() { df -B1 --output=used,avail "$1" 2>/dev/null | tail -1 | awk '{print $1","$2}'; }
filler_alloc() { sudo du -B1 "${FILLERF}" 2>/dev/null | awk '{print $1}'; return 0; }

# hard_reset hook: daemons stopped, FUSE detached, current root wiped. Switch the
# cache root if the trial needs the other partition (campaign IX procedure: carry the
# snapshotter's own state, never the cache, index or filler; check that the node sees
# the switched filesystem), wipe the target root, install the binaries.
case "${ROOT}" in 100) ROOTPART="${CACHE_PART_100}";; 160) ROOTPART="${CACHE_PART_160}";; esac
cur_root_part() {
  local d; d=$(stat -c %d "${STARGZ_CACHE_MOUNT}")
  if [ "${d}" = "$(stat -c %d "${CACHE_PART_100}")" ]; then echo "${CACHE_PART_100}"
  elif [ "${d}" = "$(stat -c %d "${CACHE_PART_160}")" ]; then echo "${CACHE_PART_160}"
  else echo unknown; fi
}
v14_hook() {
  local cur; cur=$(cur_root_part)
  echo "root_before_hook=${cur}" >> "${OUT}/root-switch.txt"
  if [ "${cur}" != "${ROOTPART}" ]; then
    local left; left=$(docker exec "${N}" sh -c "awk '\$5 ~ \"^${STARGZ_ROOT_IN_NODE}/\" {print \$5}' /proc/self/mountinfo")
    if [ -n "${left}" ]; then echo "mounts still present under ${STARGZ_ROOT_IN_NODE}" >> "${OUT}/root-switch.txt"; return 1; fi
    # shellcheck disable=SC2024  # sudo reads; the log is ours
    sudo rsync -aHAX --delete \
      --exclude '/stargz/httpcache/' --exclude '/stargz/fscache/' \
      --exclude '/stargz/cache-accounting.db*' --exclude '/*filler*.img' \
      --exclude '/stargz-fuse-manager.log' --exclude '/lost+found/' --exclude '/.whoami' \
      "${cur}/" "${ROOTPART}/" >> "${OUT}/root-switch.txt" 2>&1 || return 1
    sudo umount /cache-root || return 1
    sudo mount --bind "${ROOTPART}" /cache-root || return 1
    echo "switched ${cur} -> ${ROOTPART} at $(date -u +%FT%TZ)" >> "${OUT}/root-switch.txt"
  fi
  [ "$(cur_root_part)" = "${ROOTPART}" ] || return 1
  sudo sh -c "rm -rf ${STARGZ_CACHE_MOUNT}/stargz/httpcache/* ${STARGZ_CACHE_MOUNT}/stargz/fscache/* ${STARGZ_CACHE_MOUNT}/*filler*.img ${STARGZ_CACHE_MOUNT}/stargz/cache-accounting.db ${STARGZ_CACHE_MOUNT}/stargz/cache-accounting.db.corrupt" || true
  local tag; tag="${ROOT}-$(date +%s)"
  echo "${tag}" | sudo tee "${STARGZ_CACHE_MOUNT}/.whoami" >/dev/null
  [ "$(docker exec "${N}" cat "${STARGZ_ROOT_IN_NODE}/.whoami" 2>/dev/null)" = "${tag}" ] || { echo "node does not see the switched root" >> "${OUT}/root-switch.txt"; return 1; }
  local b
  for b in containerd-stargz-grpc stargz-fuse-manager; do
    docker cp "${BINDIR}/${b}" "${N}:/usr/local/bin/${b}" || return 1
  done
  return 0
}
HARD_RESET_HOOK=v14_hook

v14_header() { echo "$(sample_header),df_cache_used,df_cache_avail,df_data_used,df_data_avail,rescans,filler_alloc,step"; }
v14_row() {
  local base reb
  base="$(sample_row)"
  reb=$(echo "${base}" | awk -F, '{print $20}')
  printf '%s,%s,%s,%s,%s,%s\n' "${base}" "$(fs_df "${STARGZ_CACHE_MOUNT}")" "$(fs_df /data)" \
    "$(awk -v a="${reb:-0}" -v b="${REB0}" 'BEGIN{printf "%.0f", a-b}')" \
    "$(filler_alloc)" "$(cat "${STEPFILE}" 2>/dev/null || echo none)"
}
fast_metrics_row() {
  local m; m="$(sg_metrics)"
  # 10 arguments, 11 columns: fs_df prints "used,avail"
  printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$(date +%s.%N)" \
    "$(metric_sum "${m}" stargz_cache_bytes_used)" \
    "$(metric_one "${m}" stargz_fs_cache_pressure_bytes)" \
    "$(metric_one "${m}" stargz_cache_index_dropped_events_total)" \
    "$(metric_sum "${m}" stargz_fs_cache_evictions_total)" \
    "$(metric_sum "${m}" stargz_fs_cache_evicted_bytes_total)" \
    "$(metric_sum "${m}" stargz_fs_cache_writes_skipped_total)" \
    "$(metric_one "${m}" stargz_cache_index_rebuilds_total)" \
    "$(fs_df "${STARGZ_CACHE_MOUNT}")" "$(cat "${STEPFILE}" 2>/dev/null || echo none)"
}
PIDS=()
start_samplers() {
  v14_header > "${OUT}/sampler.csv"
  ( while :; do v14_row >> "${OUT}/sampler.csv" 2>/dev/null || true; sleep "${SAMPLE_S}"; done ) </dev/null >/dev/null 2>&1 &
  PIDS+=($!)
  echo "ts_epoch,metric_bytes,pressure,dropped,evictions,evicted_bytes,writes_skipped,rebuilds,df_cache_used,df_cache_avail,step" > "${OUT}/fast-metrics.csv"
  ( while :; do fast_metrics_row >> "${OUT}/fast-metrics.csv" 2>/dev/null || true; sleep "${FAST_S}"; done ) </dev/null >/dev/null 2>&1 &
  PIDS+=($!)
}
stop_samplers() { local p; for p in "${PIDS[@]+"${PIDS[@]}"}"; do kill "${p}" 2>/dev/null || true; done; PIDS=(); }

# =================================================================== trial
log "=== v14 trial ${LABEL}: ${PARAMS[*]} ==="
echo "pre-reset" > "${STEPFILE}"
kubectl -n "${TEST_NS}" get pods -o name 2>/dev/null | grep -E '^pod/v1[0-3]-' > "${OUT}/stale-pods-removed.txt" || true
while read -r sp; do [ -n "${sp}" ] && teardown_pod "${sp#pod/}"; done < "${OUT}/stale-pods-removed.txt"

# configuration for this binary
[ -f "${CFG_OURS}" ] || { docker exec "${N}" cat "${CFG}" > "${CFG_OURS}"; }
grep -q '^\[cache_accounting\]' "${CFG_OURS}" || invalid "saved configuration ${CFG_OURS} has no [cache_accounting] stanza"
if [ "${BIN}" = "UP" ]; then
  # campaign II's vanilla arm: the configuration without the accounting stanza
  awk '/^\[cache_accounting\]/{skip=1} skip && /^  policy = /{skip=0; next} !skip' "${CFG_OURS}" > "${OUT}/config.toml"
else
  sed -e "s/^  queue_size = .*/  queue_size = ${QS}/" -e "s/^  bytes = .*/  bytes = ${BUDGET}/" "${CFG_OURS}" > "${OUT}/config.toml"
fi
docker cp "${OUT}/config.toml" "${N}:${CFG}"
docker exec "${N}" cat "${CFG}" > "${OUT}/config-installed.toml"
cmp -s "${OUT}/config.toml" "${OUT}/config-installed.toml" || invalid "installed configuration differs from the intended one"
if [ "${BIN}" = "UP" ]; then
  grep -q 'cache_accounting' "${OUT}/config.toml" && invalid "UP configuration still carries cache_accounting"
else
  grep -q "^  queue_size = ${QS}\$" "${OUT}/config.toml" || invalid "config does not carry queue_size = ${QS}"
  grep -q "^  bytes = ${BUDGET}\$" "${OUT}/config.toml" || invalid "config does not carry bytes = ${BUDGET}"
fi
docker exec "${N}" grep ExecStart /etc/systemd/system/stargz-snapshotter.service > "${OUT}/unit-execstart.txt" 2>&1 || true

if ! hard_reset > "${OUT}/hard-reset.txt" 2>&1; then invalid "hard_reset (with binary install) failed before any measurement"; fi
sudo rm -f "${FILLERF}"
sg_pids > "${OUT}/daemons.txt" 2>&1 || true
[ "$(cur_root_part)" = "${ROOTPART}" ] || invalid "cache root is $(cur_root_part), wanted ${ROOTPART}"

WANT_GRPC=$(awk '$2 ~ /containerd-stargz-grpc$/ {print $1}' "${BINDIR}/SHA256SUMS.txt")
WANT_FM=$(awk '$2 ~ /stargz-fuse-manager$/ {print $1}' "${BINDIR}/SHA256SUMS.txt")
GPID=$(sg_grpc_pid); FPID=$(sg_fm_pid)
GOT_GRPC=$(docker exec "${N}" sha256sum "/proc/${GPID}/exe" 2>/dev/null | awk '{print $1}')
GOT_FM=$(docker exec "${N}" sha256sum "/proc/${FPID}/exe" 2>/dev/null | awk '{print $1}')
PROV="$( [ -f "${BINDIR}/PROVENANCE.txt" ] && awk -F= '/^sha=/{print $2}' "${BINDIR}/PROVENANCE.txt" || echo "release tarball $(cat "${BINDIR}/TARBALL-SHA256.txt" 2>/dev/null | awk '{print $1}')")"
{ echo "bin=${BIN}"; echo "bindir=${BINDIR}"; echo "want=${WANT_SHA}"; echo "provenance=${PROV}"
  echo "want_grpc_sha256=${WANT_GRPC}"; echo "running_grpc_sha256=${GOT_GRPC} (pid ${GPID})"
  echo "want_fm_sha256=${WANT_FM}"; echo "running_fm_sha256=${GOT_FM} (pid ${FPID})"; } > "${OUT}/binary-assert.txt"
if [ -z "${GOT_FM}" ] || [ "${GOT_GRPC}" != "${WANT_GRPC}" ] || [ "${GOT_FM}" != "${WANT_FM}" ]; then
  flag WRONG-BINARY "running binaries do not match ${BIN}; see binary-assert.txt"
fi
if [ "${BIN}" != "UP" ] && [ "${PROV}" != "${WANT_SHA}" ]; then flag WRONG-BINARY "provenance ${PROV} != ${WANT_SHA}"; fi
if ! ( assert_kubelet_wont_evict ) > "${OUT}/kubelet.txt" 2>&1; then invalid "kubelet eviction not disabled on the running kubelet"; fi
if [ "${BIN}" != "UP" ]; then
  wait_for 300 "index load finished" index_not_rebuilding || log "WARN: index still rebuilding after 300 s"
  BUD=$(metric_one "$(sg_metrics)" stargz_fs_cache_budget_bytes)
  awk -v a="${BUD}" -v b="${BUDGET}" 'BEGIN{exit !(a+0==b+0)}' || invalid "running budget ${BUD} != ${BUDGET}"
  REB0=$(metric_one "$(sg_metrics)" stargz_cache_index_rebuilds_total)
else
  BUD="n/a (upstream)"
fi

# pre-fill: df Use% = 90% before the pod starts
DF0="$(df -B1 "${STARGZ_CACHE_MOUNT}" | tail -1)"
if [ "${PREFILL}" = 90 ]; then
  read -r USED AVAIL < <(df -B1 --output=used,avail "${STARGZ_CACHE_MOUNT}" | tail -1)
  FILL=$(awk -v u="${USED}" -v a="${AVAIL}" 'BEGIN{printf "%.0f", 0.90*(u+a) - u}')
  sudo fallocate -l "${FILL}" "${FILLERF}" || invalid "pre-fill fallocate ${FILL} failed"
else
  FILL=0
fi
sync; sudo sh -c 'echo 3 > /proc/sys/vm/drop_caches' 2>/dev/null || log "  (could not drop page cache)"
DF1="$(df -B1 "${STARGZ_CACHE_MOUNT}" | tail -1)"
PART_BYTES=$(df -B1 --output=size "${STARGZ_CACHE_MOUNT}" | tail -1 | tr -d ' ')
{ echo "experiment=v14-real-weights-replication"; echo "label=${LABEL}"; echo "params=${PARAMS[*]}"
  echo "bin=${BIN}"; echo "commit_or_release=${WANT_SHA}"; echo "prefill_pct=${PREFILL}"; echo "prefill_bytes=${FILL}"
  echo "root=${ROOT}"; echo "root_partition=${ROOTPART}"
  echo "budget_bytes=${BUDGET}"; echo "budget_running=${BUD}"; echo "queue_size=${QS}"
  echo "high_bytes=${HIGH}"; echo "low_bytes=${LOW}"; echo "partition_bytes=${PART_BYTES}"
  echo "model_image=${MODEL_IMG}"; echo "loader_image=${LOADER_IMG}"; echo "shards_range=${SHARDS:-all}"
  echo "sample_s=${SAMPLE_S}"; echo "fast_s=${FAST_S}"; echo "rebuilds_at_start=${REB0}"
  echo "cache_fs=$(findmnt -no SOURCE "${STARGZ_CACHE_MOUNT}")"
  echo "df_cache_after_reset=${DF0}"; echo "df_cache_before_pod=${DF1}"
  echo "started_utc=$(date -u +%FT%TZ)"; } > "${OUT}/meta.txt"

echo "pre-read" > "${STEPFILE}"
start_samplers
trap 'stop_samplers' EXIT
t0=$(now)
NAME="${POD}" TEST_NS="${TEST_NS}" LOADER_IMG="${LOADER_IMG}" MODEL_IMG="${MODEL_IMG}" \
  envsubst < "${BENCH_ROOT}/templates/pod-loader.yaml" | kubectl apply -f - > "${OUT}/pod-apply.txt" 2>&1
if wait_for 600 "pod ready" pod_ready "${POD}"; then
  echo "deploy_to_ready_s=$(elapsed "${t0}")" >> "${OUT}/meta.txt"
else
  kubectl -n "${TEST_NS}" describe pod "${POD}" > "${OUT}/pod-describe.txt" 2>&1 || true
  echo "deploy_to_ready_s=NEVER" >> "${OUT}/meta.txt"
fi

echo "load" > "${STEPFILE}"
LB=$(now); echo "load_begin_epoch=${LB}" >> "${OUT}/meta.txt"
RANGE=(); [ -n "${SHARDS}" ] && RANGE=("${SHARDS%%:*}" "${SHARDS##*:}")
set +e
kubectl -n "${TEST_NS}" exec "${POD}" -- python /app/loader.py /mnt/models/qwen2.5-32b-instruct /app/files.json "${RANGE[@]+"${RANGE[@]}"}" \
  > "${OUT}/loader.jsonl" 2> "${OUT}/loader-stderr.txt"
LRC=$?
set -e
LE=$(now)
{ echo "load_end_epoch=${LE}"; echo "load_s=$(elapsed "${LB}")"; echo "loader_exec_rc=${LRC}"; } >> "${OUT}/meta.txt"
log "loader finished rc=${LRC}: $(grep '"kind": "summary"' "${OUT}/loader.jsonl" || echo 'no summary line')"
echo "post-load" > "${STEPFILE}"
sleep 30
stop_samplers; trap - EXIT

# --------------------------------------------------------------- evidence bundle
set +e
sg_metrics_snapshotter > "${OUT}/metrics-after.txt"
docker exec "${N}" journalctl -u stargz-snapshotter --no-pager -o short-iso-precise > "${OUT}/journal-stargz-iso.txt" 2>&1
docker exec "${N}" journalctl -u kubelet --no-pager -o short-iso-precise --since "$(date -u -d "@${t0%.*}" '+%F %T') UTC" > "${OUT}/journal-kubelet.txt" 2>&1
docker exec "${N}" sh -c "cat ${STARGZ_ROOT_IN_NODE}/stargz-fuse-manager.log 2>/dev/null" > "${OUT}/fuse-manager.log" 2>&1
grep -E 'reconciled against the filesystem|rescanning the cache tree|reconciliation rescan (complete|failed)|rebuilt index by scanning' "${OUT}/fuse-manager.log" > "${OUT}/reconcile-lines.jsonl"
( assert_kubelet_wont_evict ) > "${OUT}/kubelet-after.txt" 2>&1
kubectl -n "${TEST_NS}" get events --sort-by=.lastTimestamp > "${OUT}/pod-events.txt" 2>&1
kubectl get events -A --sort-by=.lastTimestamp > "${OUT}/k8s-events-all.txt" 2>&1
kubectl -n "${TEST_NS}" get pod "${POD}" -o wide > "${OUT}/pod-at-end.txt" 2>&1
echo "pod_phase_at_end=$(pod_phase "${POD}")" >> "${OUT}/meta.txt"
echo "pod_restarts_at_end=$(pod_restarts "${POD}")" >> "${OUT}/meta.txt"
{ echo "--- cache partition ---"; df -B1 "${STARGZ_CACHE_MOUNT}"; echo "--- /data ---"; df -B1 /data; } > "${OUT}/df-after.txt"
{ echo "# httpcache fscache stargzroot snapshotter total"; cache_du
  echo "--- filler ---"; sudo ls -ls --block-size=1 "${FILLERF}"
  echo "--- cache partition top level ---"; { sudo du -x -B1 -d1 "${STARGZ_CACHE_MOUNT}" 2>/dev/null; } | sort -n; } > "${OUT}/du-after.txt" 2>&1
kubelet_view > "${OUT}/kubelet-view-after.txt" 2>&1
{ echo "journal_no_space=$(grep -ci 'no space left' "${OUT}/journal-stargz-iso.txt")"
  echo "fuse_manager_no_space=$(grep -ci 'no space left' "${OUT}/fuse-manager.log")"
  echo "journal_input_output_error=$(grep -ci 'input/output error' "${OUT}/journal-stargz-iso.txt")"
  echo "fuse_manager_input_output_error=$(grep -ci 'input/output error' "${OUT}/fuse-manager.log")"
  echo "index_commit_failed_fm=$(grep -c 'failed to commit index updates' "${OUT}/fuse-manager.log")"
  echo "rescan_started_fm=$(grep -c 'rescanning the cache tree to regain an accurate index' "${OUT}/fuse-manager.log")"
  echo "rescan_complete_fm=$(grep -c 'reconciliation rescan complete' "${OUT}/fuse-manager.log")"
  echo "reconciled_lines_fm=$(grep -c 'reconciled against the filesystem' "${OUT}/fuse-manager.log")"
  echo "emergency_eviction_fm=$(grep -c 'emergency eviction freed cache space' "${OUT}/fuse-manager.log")"
} > "${OUT}/log-counts.txt"
M="$(cat "${OUT}/metrics-after.txt")"
{ grep '"kind": "summary"' "${OUT}/loader.jsonl" || echo "no loader summary (rc ${LRC})"
  echo "--- load_s --- $(awk -F= '/^load_s=/{print $2}' "${OUT}/meta.txt")"
  echo "--- binary ---"; cat "${OUT}/binary-assert.txt"
  echo "--- flags ---"; ls "${OUT}"/FLAG-* 2>/dev/null || echo none
  echo "--- log counts ---"; cat "${OUT}/log-counts.txt"
  echo "--- evictions --- $(metric_sum "${M}" stargz_fs_cache_evictions_total)"
  echo "--- evicted_bytes --- $(metric_sum "${M}" stargz_fs_cache_evicted_bytes_total)"
  echo "--- writes_skipped --- $(metric_sum "${M}" stargz_fs_cache_writes_skipped_total)"
  echo "--- fetch_errors --- $(grep '^stargz_fs_blob_fetch_errors_total' "${OUT}/metrics-after.txt" | tr '\n' ' ')"
  echo "--- dropped --- $(metric_one "${M}" stargz_cache_index_dropped_events_total)"
  echo "--- rebuilds (start -> end) --- ${REB0} -> $(metric_one "${M}" stargz_cache_index_rebuilds_total)"
  echo "--- pod --- $(pod_phase "${POD}") restarts=$(pod_restarts "${POD}")"
} > "${OUT}/SUMMARY.txt" 2>&1
rm -f "${STEPFILE}"
cat "${OUT}/SUMMARY.txt"
bash "$(dirname "$0")/91-collect-one.sh" "v14/${LABEL}" || log "WARN: collection failed"
teardown_pod "${POD}"
sudo rm -f "${FILLERF}"
touch "${DONE}"
log "=== v14 trial ${LABEL}: done ==="
