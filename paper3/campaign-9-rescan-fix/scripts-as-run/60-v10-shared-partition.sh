#!/usr/bin/env bash
# Campaign VII (v10): shared partition under growing non-cache data.
# PRE-REGISTRATION-v10.md is the design; this script is its procedure.
#
#   60-v10-shared-partition.sh run  <A|B> <label>   WORKSTATION: one trial end to end
#   60-v10-shared-partition.sh node <A|B> <label>   NODE: the trial itself (launched by `run`)
#
# One trial = hard_reset, kubelet-eviction assertion, deploy pod, full read
# (mount_probe 0 280) in the background, and a filler stepper that grows ONE
# fallocate'd file to 50/70/85/95% of PART_BYTES (the cache partition's size),
# first step 120 s after the read starts, 180 s between steps.
#   arm A (shared):  the filler lives on the cache partition (${STARGZ_CACHE_MOUNT})
#   arm B (control): the filler lives on /data, a different filesystem
# A 15 s sampler records the v9 sampler columns plus df of both filesystems,
# the rescan count, the rebuilding flag, the filler's allocated bytes and a
# step-marker column. Registry egress per blob is cut from the registry access
# log as in v9b. The evidence bundle is collected at trial end BEFORE the pod is
# torn down and before the filler is removed.
#
# The filler grows in 1 GiB fallocate increments (halving down to 64 MiB on
# failure), not in one call. On arm A a later step can ask for more than the
# partition has free; a single fallocate would then fail outright and the step
# would exercise nothing. Growing incrementally takes whatever the partition
# will give, and steps.csv records the bytes actually achieved next to the target.
set -euo pipefail
MODE="${1:?usage: 60-v10-shared-partition.sh <run|node> <A|B> <label>}"
ARM="${2:?arm A or B}"
LABEL="${3:?label}"
case "${ARM}" in A|B) ;; *) echo "arm must be A or B" >&2; exit 2;; esac
STEPS_PCT="${STEPS_PCT:-50 70 85 95}"
FIRST_STEP_S="${FIRST_STEP_S:-120}"
STEP_GAP_S="${STEP_GAP_S:-180}"
SAMPLE_S="${SAMPLE_S:-15}"

# =================================================================== workstation
if [ "${MODE}" = "run" ]; then
  HERE="$(cd "$(dirname "$0")" && pwd)"
  RES="${HERE}/../results"
  REGOUT="${RES}/v10/${LABEL}-registry"; mkdir -p "${REGOUT}"
  log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${HERE}/../TIMELINE.txt" >&2; }
  R="/data/v10/${LABEL}"

  log "trial ${LABEL} arm ${ARM}: registry baseline"
  "${HERE}/rsh.sh" reg "set -e; mkdir -p ${R}
    IFACE=\$(ip -o -4 route show to default | awk '{print \$5}' | head -1)
    sudo docker logs registry 2>&1 | wc -l > ${R}/reglog-offset-before.txt
    echo iface=\${IFACE} > ${R}/egress.txt
    echo tx_before=\$(awk -v i=\"\${IFACE}:\" '\$1==i {print \$10}' /proc/net/dev) >> ${R}/egress.txt
    echo window_begin_epoch=\$(date +%s.%N) >> ${R}/egress.txt
    echo window_begin_utc=\$(date -u +%FT%T.%3NZ) >> ${R}/egress.txt"

  log "trial ${LABEL}: launching node side (detached)"
  ( "${HERE}/rsh.sh" -n node1 "cd ~/bench && rm -f /data/v10-done-${LABEL}; setsid nohup sg docker -c 'bash ~/bench/60-v10-shared-partition.sh node ${ARM} ${LABEL}' > ~/bench/v10-${LABEL}.log 2>&1 < /dev/null & disown; exit 0" >/dev/null 2>&1 || true ) &
  sleep 20

  # Wait for done; notice a node script that has died (v9b's 2.5 h stall).
  ok=0
  for _ in $(seq 1 360); do
    if "${HERE}/rsh.sh" node1 "test -f /data/v10-done-${LABEL}" >/dev/null 2>&1; then ok=1; break; fi
    if ! "${HERE}/rsh.sh" node1 "pgrep -f '[6]0-v10-shared-partition.sh node ${ARM} ${LABEL}' >/dev/null" >/dev/null 2>&1; then
      sleep 5
      "${HERE}/rsh.sh" node1 "test -f /data/v10-done-${LABEL}" >/dev/null 2>&1 && { ok=1; break; }
      log "trial ${LABEL}: node script is gone and no done marker"; break
    fi
    sleep 15
  done
  log "trial ${LABEL}: node side finished (ok=${ok}); cutting registry window"
  "${HERE}/rsh.sh" reg "set -e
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
  for f in egress.txt reglog-offset-before.txt; do
    "${HERE}/rsh.sh" reg "cat ${R}/${f}" > "${REGOUT}/${f}" 2>/dev/null || true
  done
  "${HERE}/rsh.sh" reg "gzip -c ${R}/registry-access.log" > "${REGOUT}/registry-access.log.gz" 2>/dev/null || true
  "${HERE}/rsh.sh" node1 "tail -40 ~/bench/v10-${LABEL}.log" > "${REGOUT}/node-driver-tail.txt" 2>&1 || true
  "${HERE}/rsh.sh" node1 "cat ~/bench/v10-${LABEL}.log" > "${RES}/v10/${LABEL}-node-driver.log" 2>&1 || true
  "${HERE}/92-fetch.sh" "v10/${LABEL}" node1 || log "WARN: fetch failed for ${LABEL}"
  log "trial ${LABEL}: collected"
  cat "${REGOUT}/egress.txt"; head -3 "${REGOUT}/registry-blobs.txt"
  cat "${RES}/v10/${LABEL}/SUMMARY.txt" 2>/dev/null || true
  [ "${ok}" = 1 ]
  exit $?
fi

# =================================================================== node
[ "${MODE}" = "node" ] || { echo "mode must be run or node" >&2; exit 2; }
. "$(dirname "$0")/env.sh"
. "$(dirname "$0")/lib.sh"
need docker; need kubectl

IMG="${MODEL_IMG_B}"
OUT="${RESULTS_DIR}/v10/${LABEL}"
DONE="/data/v10-done-${LABEL}"
PART_BYTES=$(df -B1 --output=size "${STARGZ_CACHE_MOUNT}" | tail -1 | tr -d ' ')
case "${ARM}" in
  A) FDIR="${STARGZ_CACHE_MOUNT}";;
  B) FDIR="/data";;
esac
FILLER="${FDIR}/v10filler.img"
STEPFILE="${OUT}/.step"
READDONE="${OUT}/.read-done"
rm -rf "${OUT}" "${DONE}"; mkdir -p "${OUT}"
POD="v10-$(echo "${LABEL}" | tr '[:upper:]' '[:lower:]')"
REB0=0

assert_kubelet_wont_evict() {
  local t; t="$(kubelet_eviction_thresholds)"
  echo "kubelet_eviction=${t}"
  echo "asserted_utc=$(date -u +%FT%TZ)"
  kubelet_eviction_disabled || die "kubelet would evict on a full partition (thresholds: ${t}) -- v5 F8"
}

fs_df() { df -B1 --output=used,avail "$1" 2>/dev/null | tail -1 | awk '{print $1","$2}'; }
filler_alloc() { sudo du -B1 "${FILLER}" 2>/dev/null | awk '{print $1}' || true; }

v10_header() { echo "$(sample_header),df_cache_used,df_cache_avail,df_data_used,df_data_avail,rescans,filler_alloc,step"; }
v10_row() {
  local base reb
  base="$(sample_row)"
  reb=$(echo "${base}" | awk -F, '{print $20}')
  printf '%s,%s,%s,%s,%s,%s\n' "${base}" "$(fs_df "${STARGZ_CACHE_MOUNT}")" "$(fs_df /data)" \
    "$(awk -v a="${reb:-0}" -v b="${REB0}" 'BEGIN{printf "%.0f", a-b}')" \
    "$(filler_alloc)" "$(cat "${STEPFILE}" 2>/dev/null || echo none)"
}
V10_SAMPLER_PID=""
start_v10_sampler() {
  v10_header > "${OUT}/sampler.csv"
  ( while :; do v10_row >> "${OUT}/sampler.csv" 2>/dev/null; sleep "${SAMPLE_S}"; done ) </dev/null >/dev/null 2>&1 &
  V10_SAMPLER_PID=$!
}
stop_v10_sampler() { [ -n "${V10_SAMPLER_PID}" ] && kill "${V10_SAMPLER_PID}" 2>/dev/null; V10_SAMPLER_PID=""; }

# grow_filler <target_bytes> -> prints "achieved_bytes rc first_error"
grow_filler() {
  local target="$1" cur inc rc=0 err=""
  sudo touch "${FILLER}"
  cur=$(sudo stat -c %s "${FILLER}")
  inc=$(( 1 << 30 ))
  while [ "${cur}" -lt "${target}" ]; do
    local n=$(( target - cur )); [ "${n}" -gt "${inc}" ] && n="${inc}"
    if e=$(sudo fallocate -o "${cur}" -l "${n}" "${FILLER}" 2>&1); then
      cur=$(( cur + n ))
    else
      rc=1; [ -z "${err}" ] && err="$(echo "${e}" | tr ',\n' ';  ' | cut -c1-120)"
      inc=$(( inc / 2 ))
      [ "${inc}" -lt $(( 64 << 20 )) ] && break
    fi
  done
  echo "${cur} ${rc} ${err:-none}"
}

stepper() { # stepper <read_begin_epoch>
  local t0="$1" i=0 pct target due res
  echo "step,pct,target_bytes,due_epoch,start_epoch,end_epoch,achieved_bytes,rc,first_error" > "${OUT}/steps.csv"
  echo "phase,step_pct,$(v10_header)" > "${OUT}/step-snaps.csv"
  for pct in ${STEPS_PCT}; do
    due=$(( ${t0%.*} + FIRST_STEP_S + i * STEP_GAP_S ))
    while [ "$(date +%s)" -lt "${due}" ] && [ ! -f "${READDONE}" ]; do sleep 1; done
    target=$(( PART_BYTES * pct / 100 ))
    if [ -f "${READDONE}" ]; then
      echo "s${pct},${pct},${target},${due},NA,NA,NA,NA,read finished before this step" >> "${OUT}/steps.csv"
      i=$(( i + 1 )); continue
    fi
    echo "pre,${pct},$(v10_row)" >> "${OUT}/step-snaps.csv"
    echo "s${pct}-growing" > "${STEPFILE}"
    local s e; s=$(date +%s.%N)
    res=$(grow_filler "${target}")
    e=$(date +%s.%N)
    echo "s${pct}" > "${STEPFILE}"
    echo "s${pct},${pct},${target},${due},${s},${e},$(echo "${res}" | awk '{print $1}'),$(echo "${res}" | awk '{print $2}'),$(echo "${res}" | cut -d' ' -f3-)" >> "${OUT}/steps.csv"
    echo "post,${pct},$(v10_row)" >> "${OUT}/step-snaps.csv"
    log "step s${pct}: target ${target} -> ${res}"
    # two short-lag snapshots, so the first 30 s after a step are seen at 15 s
    # resolution even if the sampler's phase is unlucky
    ( sleep 15; echo "+15,${pct},$(v10_row)" >> "${OUT}/step-snaps.csv"
      sleep 15; echo "+30,${pct},$(v10_row)" >> "${OUT}/step-snaps.csv" ) &
    i=$(( i + 1 ))
  done
  wait
}

log "=== v10 trial ${LABEL}: arm ${ARM}, filler ${FILLER}, partition ${PART_BYTES} B ==="
echo "pre-reset" > "${STEPFILE}"
# A trial whose node script died before its teardown leaves its pod behind
# (B1 did, see RUN-REPORT-v10). Remove every v10 pod first, and record it.
kubectl -n "${TEST_NS}" get pods -o name 2>/dev/null | grep '^pod/v10-' > "${OUT}/stale-pods-removed.txt" || true
while read -r p; do [ -n "${p}" ] && teardown_pod "${p#pod/}"; done < "${OUT}/stale-pods-removed.txt"
if ! hard_reset > "${OUT}/hard-reset.txt" 2>&1; then
  echo "hard_reset failed before any measurement" > "${OUT}/WHY-INVALID.txt"
  mv "${OUT}" "${OUT}-INVALID"; touch "${DONE}"; exit 1
fi
sudo rm -f "${STARGZ_CACHE_MOUNT}/v10filler.img" /data/v10filler.img
if ! ( assert_kubelet_wont_evict ) > "${OUT}/kubelet.txt" 2>&1; then
  echo "kubelet eviction not disabled on the running kubelet" > "${OUT}/WHY-INVALID.txt"
  mv "${OUT}" "${OUT}-INVALID"; touch "${DONE}"; exit 1
fi
wait_for 300 "index load finished" index_not_rebuilding || log "WARN: index still rebuilding after 300 s"
sync; sudo sh -c 'echo 3 > /proc/sys/vm/drop_caches' 2>/dev/null || log "  (could not drop page cache)"
REB0=$(metric_one "$(sg_metrics)" stargz_cache_index_rebuilds_total)
{ echo "experiment=v10-shared-partition"; echo "label=${LABEL}"; echo "arm=${ARM}"
  echo "filler=${FILLER}"; echo "steps_pct=${STEPS_PCT}"; echo "first_step_s=${FIRST_STEP_S}"; echo "step_gap_s=${STEP_GAP_S}"
  echo "sample_s=${SAMPLE_S}"; echo "partition_bytes=${PART_BYTES}"; echo "budget_bytes=${CACHE_BUDGET_BYTES}"
  echo "high_wm=${CACHE_HIGH_WM}"; echo "low_wm=${CACHE_LOW_WM}"; echo "policy=${CACHE_POLICY}"
  echo "image=${IMG}"; echo "b_files=${B_FILES}"
  echo "sha=$(awk -F= '/^sha=/{print $2}' /data/stargz-bin-ours/PROVENANCE.txt 2>/dev/null)"
  echo "rebuilds_at_start=${REB0}"
  echo "cache_fs=$(findmnt -no SOURCE "${STARGZ_CACHE_MOUNT}")"; echo "data_fs=$(findmnt -no SOURCE /data)"
  echo "started_utc=$(date -u +%FT%TZ)"
  echo "df_cache_at_start=$(df -B1 "${STARGZ_CACHE_MOUNT}" | tail -1)"
  echo "df_data_at_start=$(df -B1 /data | tail -1)"; } > "${OUT}/meta.txt"

echo "pre-read" > "${STEPFILE}"
start_v10_sampler
trap 'stop_v10_sampler' EXIT
t0=$(now)
deploy_pod "${POD}" "${IMG}" normal 3
if wait_for 300 "pod ready" pod_ready "${POD}"; then
  echo "deploy_to_ready_s=$(elapsed "${t0}")" >> "${OUT}/meta.txt"
else
  kubectl -n "${TEST_NS}" describe pod "${POD}" > "${OUT}/pod-describe.txt" 2>&1 || true
  echo "deploy_to_ready_s=NEVER" >> "${OUT}/meta.txt"
fi

echo "read" > "${STEPFILE}"
RB=$(now)
{ echo "read_begin_utc=$(date -u +%FT%T.%3NZ)"; echo "read_begin_epoch=${RB}"; } >> "${OUT}/meta.txt"
( full_read "${POD}" "${B_FILES}" > "${OUT}/full-read.txt" 2>&1 || true; touch "${READDONE}" ) &
READ_PID=$!
stepper "${RB}" > "${OUT}/stepper.log" 2>&1 &
STEP_PID=$!
wait "${READ_PID}" || true
{ echo "read_s=$(elapsed "${RB}")"; echo "read_end_utc=$(date -u +%FT%T.%3NZ)"; echo "read_end_epoch=$(now)"; } >> "${OUT}/meta.txt"
log "read finished: $(grep -E '^READ' "${OUT}/full-read.txt" || echo 'no READ line')"
wait "${STEP_PID}" || true
echo "post-read" > "${STEPFILE}"
# 45 s margin: long enough for one more rescan window to be visible after the read
sleep 45
stop_v10_sampler; trap - EXIT

# --------------------------------------------------------------- evidence bundle
# Everything below runs BEFORE the pod is torn down and BEFORE the filler is removed.
N="$(NODE_CTR)"
sg_metrics_snapshotter > "${OUT}/metrics-after.txt"
docker exec "${N}" journalctl -u stargz-snapshotter --no-pager -o short-iso-precise > "${OUT}/journal-stargz-iso.txt" 2>&1 || true
cp "${OUT}/journal-stargz-iso.txt" "${OUT}/journal-stargz.txt"
docker exec "${N}" journalctl -u kubelet --no-pager -o short-iso-precise --since "$(date -u -d "@${RB%.*}" '+%F %T') UTC" > "${OUT}/journal-kubelet.txt" 2>&1 \
  || docker exec "${N}" sh -c 'journalctl -u kubelet --no-pager -o short-iso-precise | tail -5000' > "${OUT}/journal-kubelet.txt" 2>&1 || true
docker exec "${N}" sh -c "cat ${STARGZ_ROOT_IN_NODE}/stargz-fuse-manager.log 2>/dev/null" > "${OUT}/fuse-manager.log" 2>&1 || true
( assert_kubelet_wont_evict ) > "${OUT}/kubelet-after.txt" 2>&1 || true
kubectl -n "${TEST_NS}" get events --sort-by=.lastTimestamp > "${OUT}/pod-events.txt" 2>&1 || true
kubectl get events -A --sort-by=.lastTimestamp > "${OUT}/k8s-events-all.txt" 2>&1 || true
kubectl -n "${TEST_NS}" get pod "${POD}" -o wide > "${OUT}/pod-at-end.txt" 2>&1 || true
echo "pod_phase_at_end=$(pod_phase "${POD}")" >> "${OUT}/meta.txt"
echo "pod_restarts_at_end=$(pod_restarts "${POD}")" >> "${OUT}/meta.txt"
{ echo "--- cache partition ---"; df -B1 "${STARGZ_CACHE_MOUNT}"
  echo "--- /data ---"; df -B1 /data; } > "${OUT}/df-after.txt"
{ echo "# httpcache fscache stargzroot snapshotter total"; cache_du
  echo "--- filler ---"; sudo ls -ls --block-size=1 "${FILLER}" 2>&1 || true
  echo "--- cache partition top level ---"; { sudo du -x -B1 -d1 "${STARGZ_CACHE_MOUNT}" 2>/dev/null || true; } | sort -n; } > "${OUT}/du-after.txt" || true
kubelet_view > "${OUT}/kubelet-view-after.txt" 2>&1 || true
{ echo "journal_no_space=$(grep -ci 'no space left' "${OUT}/journal-stargz-iso.txt" || true)"
  echo "fuse_manager_no_space=$(grep -ci 'no space left' "${OUT}/fuse-manager.log" || true)"
  echo "index_commit_failed_journal=$(grep -c 'failed to commit index updates' "${OUT}/journal-stargz-iso.txt" || true)"
  echo "index_commit_failed_fm=$(grep -c 'failed to commit index updates' "${OUT}/fuse-manager.log" || true)"
  echo "rescan_started_fm=$(grep -c 'rescanning the cache tree to regain an accurate index' "${OUT}/fuse-manager.log" || true)"
  echo "rescan_complete_fm=$(grep -c 'reconciliation rescan complete' "${OUT}/fuse-manager.log" || true)"
  echo "rescan_failed_fm=$(grep -c 'reconciliation rescan failed' "${OUT}/fuse-manager.log" || true)"
  echo "emergency_eviction_fm=$(grep -c 'emergency eviction freed cache space' "${OUT}/fuse-manager.log" || true)"
} > "${OUT}/log-counts.txt"
M="$(cat "${OUT}/metrics-after.txt")"
{ grep -E '^(READ|ERRNOS|DIRSTAT|LISTDIR|BADFILE)' "${OUT}/full-read.txt" || true
  echo "--- read_s --- $(awk -F= '/^read_s=/{print $2}' "${OUT}/meta.txt")"
  echo "--- steps ---"; cat "${OUT}/steps.csv"
  echo "--- log counts ---"; cat "${OUT}/log-counts.txt"
  echo "--- evictions --- $(metric_sum "${M}" stargz_fs_cache_evictions_total)"
  echo "--- evicted_bytes --- $(metric_sum "${M}" stargz_fs_cache_evicted_bytes_total)"
  echo "--- writes_skipped --- $(metric_sum "${M}" stargz_fs_cache_writes_skipped_total)"
  echo "--- fetch_errors --- $(metric_sum "${M}" stargz_fs_blob_fetch_errors_total)"
  echo "--- dropped --- $(metric_one "${M}" stargz_cache_index_dropped_events_total)"
  echo "--- rebuilds (start -> end) --- ${REB0} -> $(metric_one "${M}" stargz_cache_index_rebuilds_total)"
  echo "--- pod --- $(pod_phase "${POD}") restarts=$(pod_restarts "${POD}")"
} > "${OUT}/SUMMARY.txt"
rm -f "${READDONE}"
cat "${OUT}/SUMMARY.txt"
bash "$(dirname "$0")/91-collect-one.sh" "v10/${LABEL}" || log "WARN: collection failed"

# --------------------------------------------------------------- teardown
teardown_pod "${POD}"
sudo rm -f "${FILLER}"
touch "${DONE}"
log "=== v10 trial ${LABEL}: done ==="
