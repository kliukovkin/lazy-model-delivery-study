#!/usr/bin/env bash
# Campaign VIII (v11): filesystem-derived pressure on a shared partition with a
# lossy index. PRE-REGISTRATION-v11.md is the design; this script is its procedure.
#
#   70-v11-trial.sh run  <P|C|S|SQ> <label>   WORKSTATION: one trial end to end
#   70-v11-trial.sh node <P|C|S|SQ> <label>   NODE: the trial itself (launched by `run`)
#   70-v11-trial.sh adopt <arm> <label>       WORKSTATION: finish `run` for a trial whose
#                                             node side is already running (its baseline was
#                                             taken by the `run` that launched it)
#
# Arms:  P  plain sweep, no filler (the event schedule is still computed and
#           recorded as phase markers, but nothing is written)
#        C  control, filler events on /data (another filesystem)
#        S  shared, filler events on the cache partition
#        SQ shared, as S, with [cache_accounting] queue_size = 256
#        CQ control, as C, with queue_size = 256      (added after S1, operator order)
#        SQ16 / CQ16  as SQ / CQ with queue_size = 16 (fallback if 256 does not drop)
# Budget 50 GB (watermarks 0.95/0.85: high 47.5, low 42.5, band 5 GB) for every
# arm; queue_size 8192 except SQ. Both are written into the snapshotter config on
# the node before hard_reset, and the budget is asserted from the running
# metrics afterwards.
#
# Filler events (one fallocate call each, cumulative 3, 13, 21, 29 GB):
#   E1  +3 GB  at the first poll at or after 150 s into the read with
#              du >= low AND the dropped-update counter higher than it was 15 s
#              earlier; forced at 400 s (flagged) if that never happens
#   E2  +10 GB E1 + 180 s
#   E3a +8 GB  E2 + 180 s
#   E3b +8 GB  E3a + 10 s
# Sampling: the v10 15 s sampler, plus a 2 s metrics sampler and a back-to-back
# du sampler that run from 20 s before to 120 s after each event (for E1, from
# 130 s into the read, i.e. 20 s before the earliest E1).
#
# v10 fixes carried: du pipeline tolerant of failure (L4), ISO journal kept apart
# from 91-collect-one's copy (L5), stale v1x pods removed before hard_reset (L5),
# pgrep pattern that cannot match its own carrier shell (L6).
set -euo pipefail
MODE="${1:?usage: 70-v11-trial.sh <run|node> <P|C|S|SQ> <label>}"
ARM="${2:?arm P, C, S or SQ}"
LABEL="${3:?label}"
case "${ARM}" in P|C|S|SQ|CQ|SQ16|CQ16) ;; *) echo "arm must be P, C, S, SQ, CQ, SQ16 or CQ16" >&2; exit 2;; esac
SAMPLE_S="${SAMPLE_S:-15}"
FAST_S="${FAST_S:-2}"
E1_EARLIEST_S="${E1_EARLIEST_S:-150}"
E1_FORCE_S="${E1_FORCE_S:-400}"
DROP_WINDOW_S="${DROP_WINDOW_S:-15}"
E2_AFTER_S="${E2_AFTER_S:-180}"
E3A_AFTER_S="${E3A_AFTER_S:-180}"
E3B_AFTER_S="${E3B_AFTER_S:-10}"
PRE_S="${PRE_S:-20}"
POST_S="${POST_S:-120}"
EVENT_SIZES="${EVENT_SIZES:-3000000000 10000000000 8000000000 8000000000}"
EVENT_NAMES="E1 E2 E3a E3b"

# =================================================================== workstation
if [ "${MODE}" = "run" ] || [ "${MODE}" = "adopt" ]; then
  HERE="$(cd "$(dirname "$0")" && pwd)"
  RES="${HERE}/../results"
  REGOUT="${RES}/v11/${LABEL}-registry"; mkdir -p "${REGOUT}"
  log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${HERE}/../TIMELINE.txt" >&2; }
  R="/data/v11/${LABEL}"

  if [ "${MODE}" = "run" ]; then
  log "trial ${LABEL} arm ${ARM}: registry baseline"
  "${HERE}/rsh.sh" reg "set -e; mkdir -p ${R}
    IFACE=\$(ip -o -4 route show to default | awk '{print \$5}' | head -1)
    sudo docker logs registry 2>&1 | wc -l > ${R}/reglog-offset-before.txt
    echo iface=\${IFACE} > ${R}/egress.txt
    echo tx_before=\$(awk -v i=\"\${IFACE}:\" '\$1==i {print \$10}' /proc/net/dev) >> ${R}/egress.txt
    echo window_begin_epoch=\$(date +%s.%N) >> ${R}/egress.txt
    echo window_begin_utc=\$(date -u +%FT%T.%3NZ) >> ${R}/egress.txt"

  log "trial ${LABEL}: launching node side (detached)"
  ( "${HERE}/rsh.sh" -n node1 "cd ~/bench && rm -f /data/v11-done-${LABEL}; setsid nohup sg docker -c 'bash ~/bench/70-v11-trial.sh node ${ARM} ${LABEL}' > ~/bench/v11-${LABEL}.log 2>&1 < /dev/null & disown; exit 0" >/dev/null 2>&1 || true ) &
  sleep 20
  else
  log "trial ${LABEL}: adopting the node side already running (baseline taken by its run)"
  fi

  ok=0
  for _ in $(seq 1 360); do
    if "${HERE}/rsh.sh" node1 "test -f /data/v11-done-${LABEL}" >/dev/null 2>&1; then ok=1; break; fi
    if ! "${HERE}/rsh.sh" node1 "pgrep -f '[7]0-v11-trial.sh node ${ARM} ${LABEL}' >/dev/null" >/dev/null 2>&1; then
      sleep 5
      "${HERE}/rsh.sh" node1 "test -f /data/v11-done-${LABEL}" >/dev/null 2>&1 && { ok=1; break; }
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
  "${HERE}/rsh.sh" node1 "cat ~/bench/v11-${LABEL}.log" > "${RES}/v11/${LABEL}-node-driver.log" 2>&1 || true
  "${HERE}/92-fetch.sh" "v11/${LABEL}" node1 || log "WARN: fetch failed for ${LABEL}"
  log "trial ${LABEL}: collected"
  cat "${REGOUT}/egress.txt"; head -2 "${REGOUT}/registry-blobs.txt"
  cat "${RES}/v11/${LABEL}/SUMMARY.txt" 2>/dev/null || true
  [ "${ok}" = 1 ]
  exit $?
fi

# =================================================================== node
[ "${MODE}" = "node" ] || { echo "mode must be run, adopt or node" >&2; exit 2; }
. "$(dirname "$0")/env.sh"
. "$(dirname "$0")/lib.sh"
need docker; need kubectl

IMG="${MODEL_IMG_B}"
OUT="${RESULTS_DIR}/v11/${LABEL}"
DONE="/data/v11-done-${LABEL}"
PART_BYTES=$(df -B1 --output=size "${STARGZ_CACHE_MOUNT}" | tail -1 | tr -d ' ')
LOW=$(awk -v b="${CACHE_BUDGET_BYTES}" -v w="${CACHE_LOW_WM}" 'BEGIN{printf "%.0f", b*w}')
HIGH=$(awk -v b="${CACHE_BUDGET_BYTES}" -v w="${CACHE_HIGH_WM}" 'BEGIN{printf "%.0f", b*w}')
QS=8192
case "${ARM}" in
  P)  FDIR="";;
  C)  FDIR="/data";;
  S)  FDIR="${STARGZ_CACHE_MOUNT}";;
  SQ) FDIR="${STARGZ_CACHE_MOUNT}"; QS=256;;
  CQ) FDIR="/data"; QS=256;;
  SQ16) FDIR="${STARGZ_CACHE_MOUNT}"; QS=16;;
  CQ16) FDIR="/data"; QS=16;;
esac
FILLER="${FDIR:+${FDIR}/v11filler.img}"
STEPFILE="${OUT}/.step"
READDONE="${OUT}/.read-done"
FASTON="${OUT}/.fast-on"
rm -rf "${OUT}" "${DONE}"; mkdir -p "${OUT}"
POD="v11-$(echo "${LABEL}" | tr '[:upper:]' '[:lower:]')"
REB0=0
N="$(NODE_CTR)"
CFG=/etc/containerd-stargz-grpc/config.toml

assert_kubelet_wont_evict() {
  local t; t="$(kubelet_eviction_thresholds)"
  echo "kubelet_eviction=${t}"
  echo "asserted_utc=$(date -u +%FT%TZ)"
  kubelet_eviction_disabled || die "kubelet would evict on a full partition (thresholds: ${t}) -- v5 F8"
}
invalid() { echo "$1" > "${OUT}/WHY-INVALID.txt"; mv "${OUT}" "${OUT}-INVALID"; touch "${DONE}"; exit 1; }

fs_df() { df -B1 --output=used,avail "$1" 2>/dev/null | tail -1 | awk '{print $1","$2}'; }
filler_alloc() { [ -n "${FILLER}" ] && sudo du -B1 "${FILLER}" 2>/dev/null | awk '{print $1}' || true; }

v11_header() { echo "$(sample_header),df_cache_used,df_cache_avail,df_data_used,df_data_avail,rescans,filler_alloc,step"; }
v11_row() {
  local base reb
  base="$(sample_row)"
  reb=$(echo "${base}" | awk -F, '{print $20}')
  printf '%s,%s,%s,%s,%s,%s\n' "${base}" "$(fs_df "${STARGZ_CACHE_MOUNT}")" "$(fs_df /data)" \
    "$(awk -v a="${reb:-0}" -v b="${REB0}" 'BEGIN{printf "%.0f", a-b}')" \
    "$(filler_alloc)" "$(cat "${STEPFILE}" 2>/dev/null || echo none)"
}
fast_metrics_row() {
  local m; m="$(sg_metrics)"
  printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$(date +%s.%N)" \
    "$(metric_sum "${m}" stargz_cache_bytes_used)" \
    "$(metric_one "${m}" stargz_fs_cache_pressure_bytes)" \
    "$(metric_one "${m}" stargz_cache_index_dropped_events_total)" \
    "$(metric_sum "${m}" stargz_fs_cache_evictions_total)" \
    "$(metric_sum "${m}" stargz_fs_cache_evicted_bytes_total)" \
    "$(metric_sum "${m}" stargz_fs_cache_writes_skipped_total)" \
    "$(metric_one "${m}" stargz_cache_index_rebuilds_total)" \
    "$(metric_one "${m}" stargz_cache_index_rebuild_in_progress)" \
    "$(fs_df "${STARGZ_CACHE_MOUNT}")" \
    "$(filler_alloc)" "$(cat "${STEPFILE}" 2>/dev/null || echo none)"
}
PIDS=()
start_samplers() {
  v11_header > "${OUT}/sampler.csv"
  ( while :; do v11_row >> "${OUT}/sampler.csv" 2>/dev/null || true; sleep "${SAMPLE_S}"; done ) </dev/null >/dev/null 2>&1 &
  PIDS+=($!)
  echo "ts_epoch,metric_bytes,pressure,dropped,evictions,evicted_bytes,writes_skipped,rebuilds,rebuilding,df_cache_used,df_cache_avail,filler_alloc,step" > "${OUT}/fast-metrics.csv"
  ( while :; do
      if [ -f "${FASTON}" ]; then fast_metrics_row >> "${OUT}/fast-metrics.csv" 2>/dev/null || true; sleep "${FAST_S}"
      else sleep 1; fi
    done ) </dev/null >/dev/null 2>&1 &
  PIDS+=($!)
  echo "t_begin,t_end,du_http,du_fs,du_total" > "${OUT}/fast-du.csv"
  ( while :; do
      if [ -f "${FASTON}" ]; then
        b=$(date +%s.%N); d="$(cache_du)"; e=$(date +%s.%N)
        echo "${d}" | awk -v b="${b}" -v e="${e}" '{printf "%s,%s,%s,%s,%s\n", b, e, $1, $2, $1+$2}' >> "${OUT}/fast-du.csv" || true
      else sleep 1; fi
    done ) </dev/null >/dev/null 2>&1 &
  PIDS+=($!)
}
stop_samplers() { local p; for p in "${PIDS[@]+"${PIDS[@]}"}"; do kill "${p}" 2>/dev/null || true; done; PIDS=(); }

# Latest du_total from the back-to-back du sampler if it is fresh, else measure.
du_now() {
  local last age
  last=$(tail -1 "${OUT}/fast-du.csv" 2>/dev/null || true)
  age=$(echo "${last}" | awk -F, -v n="$(date +%s.%N)" 'NF==5 && $2+0>0 {printf "%.0f", n-$2; exit} {print 9999}')
  if [ "${age:-9999}" -le 6 ]; then echo "${last}" | awk -F, '{print $5}'
  else cache_du | awk '{print $1+$2}'; fi
}

stepper() { # stepper <read_begin_epoch>
  local t0="${1%.*}" now el dropped hist="" e1=0 forced=0 reason="" du p
  echo "event,size_bytes,cum_target_bytes,due_epoch,start_epoch,end_epoch,achieved_bytes,rc,error,forced,cond_du,cond_dropped,cond_dropped_15s_ago,cond_pressure,written" > "${OUT}/events.csv"
  echo "phase,event,$(v11_header)" > "${OUT}/event-snaps.csv"
  # dropped-counter history, one sample per ~2 s, as "epoch:dropped"
  while :; do
    [ -f "${READDONE}" ] && break
    now=$(date +%s); el=$(( now - t0 ))
    [ "${el}" -ge $(( E1_EARLIEST_S - PRE_S )) ] && touch "${FASTON}"
    dropped=$(metric_one "$(sg_metrics)" stargz_cache_index_dropped_events_total)
    hist="${hist} ${now}:${dropped}"
    hist=$(echo "${hist}" | tr ' ' '\n' | awk -F: -v n="${now}" 'NF==2 && n-$1 <= 60' | tr '\n' ' ')
    if [ "${el}" -ge "${E1_EARLIEST_S}" ]; then
      local old; old=$(echo "${hist}" | tr ' ' '\n' | awk -F: -v n="${now}" -v w="${DROP_WINDOW_S}" 'NF==2 && n-$1 >= w {v=$2} END{print v+0}')
      du=$(du_now)
      if awk -v d="${du:-0}" -v l="${LOW}" 'BEGIN{exit !(d>=l)}' && awk -v a="${dropped:-0}" -v b="${old}" 'BEGIN{exit !(a>b)}'; then
        e1=1; reason="${du},${dropped},${old}"; break
      fi
      if [ "${el}" -ge "${E1_FORCE_S}" ]; then
        e1=1; forced=1; reason="${du},${dropped},${old}"; break
      fi
    fi
    sleep 2
  done
  if [ "${e1}" != 1 ]; then
    echo "E1,NA,NA,NA,NA,NA,NA,NA,read finished before E1,0,NA,NA,NA,NA,0" >> "${OUT}/events.csv"
    rm -f "${FASTON}"; return 0
  fi
  [ "${forced}" = 1 ] && echo "E1 forced at ${E1_FORCE_S} s: condition never met" > "${OUT}/FLAG-E1-FORCED.txt"
  local te1; te1=$(date +%s)
  local -a dues=("${te1}" $(( te1 + E2_AFTER_S )) $(( te1 + E2_AFTER_S + E3A_AFTER_S )) $(( te1 + E2_AFTER_S + E3A_AFTER_S + E3B_AFTER_S )))
  local -a sizes; read -r -a sizes <<< "${EVENT_SIZES}"
  local -a names; read -r -a names <<< "${EVENT_NAMES}"
  local i cum=0 s e res rc err ach cond written
  for i in 0 1 2 3; do
    local due="${dues[$i]}" ev="${names[$i]}" sz="${sizes[$i]}"
    cum=$(( cum + sz ))
    # fast window: off between windows, on PRE_S before each event
    while [ "$(date +%s)" -lt "${due}" ] && [ ! -f "${READDONE}" ]; do
      now=$(date +%s)
      if [ "${now}" -ge $(( due - PRE_S )) ]; then touch "${FASTON}"
      elif [ "${i}" -gt 0 ] && [ "${now}" -ge $(( dues[i-1] + POST_S )) ]; then rm -f "${FASTON}"; fi
      sleep 1
    done
    if [ -f "${READDONE}" ]; then
      echo "${ev},${sz},${cum},${due},NA,NA,NA,NA,read finished before this event,${forced},NA,NA,NA,NA,0" >> "${OUT}/events.csv"
      continue
    fi
    touch "${FASTON}"
    if [ "${i}" = 0 ]; then cond="${reason}"; else cond="NA,NA,NA"; fi
    p=$(metric_one "$(sg_metrics)" stargz_fs_cache_pressure_bytes)
    echo "pre,${ev},$(v11_row)" >> "${OUT}/event-snaps.csv"
    echo "${ev}" > "${STEPFILE}"
    s=$(date +%s.%N); rc=0; err=none; written=0
    if [ -n "${FILLER}" ]; then
      [ "${i}" = 0 ] && sudo rm -f "${FILLER}" && sudo touch "${FILLER}"
      ach=$(sudo stat -c %s "${FILLER}")
      if res=$(sudo fallocate -o "${ach}" -l "${sz}" "${FILLER}" 2>&1); then written=1
      else rc=1; err="$(echo "${res}" | tr ',\n' ';  ' | cut -c1-120)"
        echo "${ev} fallocate failed: ${err}" >> "${OUT}/FLAG-FALLOCATE-FAILED.txt"; fi
      ach=$(sudo stat -c %s "${FILLER}")
    else
      ach=0; err="arm P: marker only, nothing written"
    fi
    e=$(date +%s.%N)
    echo "${ev},${sz},${cum},${due},${s},${e},${ach},${rc},${err},${forced},${cond},${p},${written}" >> "${OUT}/events.csv"
    echo "post,${ev},$(v11_row)" >> "${OUT}/event-snaps.csv"
    log "event ${ev}: +${sz} (cum ${cum}) -> achieved ${ach} rc ${rc} ${err}"
  done
  # close the last window
  local endw=$(( dues[3] + POST_S ))
  while [ "$(date +%s)" -lt "${endw}" ] && [ ! -f "${READDONE}" ]; do sleep 1; done
  rm -f "${FASTON}"
  echo "after-events" > "${STEPFILE}"
}

log "=== v11 trial ${LABEL}: arm ${ARM}, filler ${FILLER:-none}, queue_size ${QS}, budget ${CACHE_BUDGET_BYTES} ==="
echo "pre-reset" > "${STEPFILE}"
kubectl -n "${TEST_NS}" get pods -o name 2>/dev/null | grep -E '^pod/v1[01]-' > "${OUT}/stale-pods-removed.txt" || true
while read -r sp; do [ -n "${sp}" ] && teardown_pod "${sp#pod/}"; done < "${OUT}/stale-pods-removed.txt"

# config for this arm: budget and queue size, written before the restart
docker exec "${N}" sh -c "sed -i -e 's/^  queue_size = .*/  queue_size = ${QS}/' -e 's/^  bytes = .*/  bytes = ${CACHE_BUDGET_BYTES}/' ${CFG}"
docker exec "${N}" cat "${CFG}" > "${OUT}/config.toml"
grep -q "^  queue_size = ${QS}\$" "${OUT}/config.toml" || invalid "config does not carry queue_size = ${QS}"
grep -q "^  bytes = ${CACHE_BUDGET_BYTES}\$" "${OUT}/config.toml" || invalid "config does not carry bytes = ${CACHE_BUDGET_BYTES}"
docker exec "${N}" grep ExecStart /etc/systemd/system/stargz-snapshotter.service > "${OUT}/unit-execstart.txt" 2>&1 || true
grep -q -- '--log-level=debug' "${OUT}/unit-execstart.txt" || invalid "snapshotter is not at log level debug"

if ! hard_reset > "${OUT}/hard-reset.txt" 2>&1; then invalid "hard_reset failed before any measurement"; fi
sudo rm -f "${STARGZ_CACHE_MOUNT}/v11filler.img" /data/v11filler.img
sg_pids > "${OUT}/daemons.txt" 2>&1 || true
grep -q 'stargz-fuse-manager.*-log-level debug' "${OUT}/daemons.txt" || invalid "fuse manager is not at log level debug"
if ! ( assert_kubelet_wont_evict ) > "${OUT}/kubelet.txt" 2>&1; then invalid "kubelet eviction not disabled on the running kubelet"; fi
wait_for 300 "index load finished" index_not_rebuilding || log "WARN: index still rebuilding after 300 s"
M0="$(sg_metrics)"
BUD=$(metric_one "${M0}" stargz_fs_cache_budget_bytes)
awk -v a="${BUD}" -v b="${CACHE_BUDGET_BYTES}" 'BEGIN{exit !(a+0==b+0)}' || invalid "running budget ${BUD} != ${CACHE_BUDGET_BYTES}"
sync; sudo sh -c 'echo 3 > /proc/sys/vm/drop_caches' 2>/dev/null || log "  (could not drop page cache)"
REB0=$(metric_one "$(sg_metrics)" stargz_cache_index_rebuilds_total)
{ echo "experiment=v11-shared-partition-lossy"; echo "label=${LABEL}"; echo "arm=${ARM}"
  echo "filler=${FILLER:-none}"; echo "queue_size=${QS}"; echo "budget_bytes=${CACHE_BUDGET_BYTES}"
  echo "budget_running=${BUD}"; echo "high_bytes=${HIGH}"; echo "low_bytes=${LOW}"
  echo "high_wm=${CACHE_HIGH_WM}"; echo "low_wm=${CACHE_LOW_WM}"; echo "policy=${CACHE_POLICY}"
  echo "event_sizes=${EVENT_SIZES}"; echo "e1_earliest_s=${E1_EARLIEST_S}"; echo "e1_force_s=${E1_FORCE_S}"
  echo "drop_window_s=${DROP_WINDOW_S}"; echo "e2_after_s=${E2_AFTER_S}"; echo "e3a_after_s=${E3A_AFTER_S}"; echo "e3b_after_s=${E3B_AFTER_S}"
  echo "sample_s=${SAMPLE_S}"; echo "fast_s=${FAST_S}"; echo "pre_s=${PRE_S}"; echo "post_s=${POST_S}"
  echo "partition_bytes=${PART_BYTES}"; echo "image=${IMG}"; echo "b_files=${B_FILES}"
  echo "sha=$(awk -F= '/^sha=/{print $2}' /data/stargz-bin-ours/PROVENANCE.txt 2>/dev/null)"
  echo "rebuilds_at_start=${REB0}"
  echo "cache_fs=$(findmnt -no SOURCE "${STARGZ_CACHE_MOUNT}")"; echo "data_fs=$(findmnt -no SOURCE /data)"
  echo "fm_started_epoch=$(date +%s)"
  echo "started_utc=$(date -u +%FT%TZ)"
  echo "df_cache_at_start=$(df -B1 "${STARGZ_CACHE_MOUNT}" | tail -1)"
  echo "df_data_at_start=$(df -B1 /data | tail -1)"; } > "${OUT}/meta.txt"

echo "pre-read" > "${STEPFILE}"
start_samplers
trap 'stop_samplers' EXIT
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
sleep 45
stop_samplers; trap - EXIT

# --------------------------------------------------------------- evidence bundle
# Everything below runs BEFORE the pod is torn down and BEFORE the filler is removed.
set +e
sg_metrics_snapshotter > "${OUT}/metrics-after.txt"
docker exec "${N}" journalctl -u stargz-snapshotter --no-pager -o short-iso-precise > "${OUT}/journal-stargz-iso.txt" 2>&1
docker exec "${N}" journalctl -u kubelet --no-pager -o short-iso-precise --since "$(date -u -d "@${RB%.*}" '+%F %T') UTC" > "${OUT}/journal-kubelet.txt" 2>&1
docker exec "${N}" sh -c "cat ${STARGZ_ROOT_IN_NODE}/stargz-fuse-manager.log 2>/dev/null" > "${OUT}/fuse-manager.log" 2>&1
grep -E 'reconciled against the filesystem|rescanning the cache tree|reconciliation rescan (complete|failed)|rebuilt index by scanning' "${OUT}/fuse-manager.log" > "${OUT}/reconcile-lines.jsonl"
( assert_kubelet_wont_evict ) > "${OUT}/kubelet-after.txt" 2>&1
kubectl -n "${TEST_NS}" get events --sort-by=.lastTimestamp > "${OUT}/pod-events.txt" 2>&1
kubectl get events -A --sort-by=.lastTimestamp > "${OUT}/k8s-events-all.txt" 2>&1
kubectl -n "${TEST_NS}" get pod "${POD}" -o wide > "${OUT}/pod-at-end.txt" 2>&1
echo "pod_phase_at_end=$(pod_phase "${POD}")" >> "${OUT}/meta.txt"
echo "pod_restarts_at_end=$(pod_restarts "${POD}")" >> "${OUT}/meta.txt"
{ echo "--- cache partition ---"; df -B1 "${STARGZ_CACHE_MOUNT}"
  echo "--- /data ---"; df -B1 /data; } > "${OUT}/df-after.txt"
{ echo "# httpcache fscache stargzroot snapshotter total"; cache_du
  echo "--- filler ---"; [ -n "${FILLER}" ] && sudo ls -ls --block-size=1 "${FILLER}"
  echo "--- cache partition top level ---"; { sudo du -x -B1 -d1 "${STARGZ_CACHE_MOUNT}" 2>/dev/null; } | sort -n; } > "${OUT}/du-after.txt" 2>&1
kubelet_view > "${OUT}/kubelet-view-after.txt" 2>&1
{ echo "journal_no_space=$(grep -ci 'no space left' "${OUT}/journal-stargz-iso.txt")"
  echo "fuse_manager_no_space=$(grep -ci 'no space left' "${OUT}/fuse-manager.log")"
  echo "index_commit_failed_journal=$(grep -c 'failed to commit index updates' "${OUT}/journal-stargz-iso.txt")"
  echo "index_commit_failed_fm=$(grep -c 'failed to commit index updates' "${OUT}/fuse-manager.log")"
  echo "rescan_started_fm=$(grep -c 'rescanning the cache tree to regain an accurate index' "${OUT}/fuse-manager.log")"
  echo "rescan_complete_fm=$(grep -c 'reconciliation rescan complete' "${OUT}/fuse-manager.log")"
  echo "rescan_failed_fm=$(grep -c 'reconciliation rescan failed' "${OUT}/fuse-manager.log")"
  echo "reconciled_lines_fm=$(grep -c 'reconciled against the filesystem' "${OUT}/fuse-manager.log")"
  echo "emergency_eviction_fm=$(grep -c 'emergency eviction freed cache space' "${OUT}/fuse-manager.log")"
} > "${OUT}/log-counts.txt"
M="$(cat "${OUT}/metrics-after.txt")"
{ grep -E '^(READ|ERRNOS|DIRSTAT|LISTDIR|BADFILE)' "${OUT}/full-read.txt"
  echo "--- read_s --- $(awk -F= '/^read_s=/{print $2}' "${OUT}/meta.txt")"
  echo "--- events ---"; cat "${OUT}/events.csv"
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
rm -f "${READDONE}" "${STEPFILE}" "${FASTON}"
cat "${OUT}/SUMMARY.txt"
# 91-collect-one writes its own plain-format journal-stargz.txt; the ISO copy above is kept.
bash "$(dirname "$0")/91-collect-one.sh" "v11/${LABEL}" || log "WARN: collection failed"

# --------------------------------------------------------------- teardown
teardown_pod "${POD}"
[ -n "${FILLER}" ] && sudo rm -f "${FILLER}"
touch "${DONE}"
log "=== v11 trial ${LABEL}: done ==="
