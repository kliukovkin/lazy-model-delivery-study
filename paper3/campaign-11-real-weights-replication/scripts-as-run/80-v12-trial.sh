#!/usr/bin/env bash
# Campaign IX (v12) trial. PRE-REGISTRATION-v12.md is the design; this script is
# its procedure.
#
#   80-v12-trial.sh run  <label> KEY=VALUE...   WORKSTATION: one trial end to end
#   80-v12-trial.sh node <label> KEY=VALUE...   NODE: the trial itself (launched by `run`)
#
# Parameters (all written into the trial's meta.txt):
#   BIN=OLD|NEW          system under test (binaries built at bring-up, sha256 asserted
#                        against the running processes before the read)
#   ROOT=100|160         cache partition bound at /cache-root (/cache-part, /cache-part-160)
#   BUDGET=<bytes>       [cache_accounting.budget] bytes (watermarks 0.95/0.85)
#   QS=<n>               [cache_accounting] queue_size
#   FILLER=cache|data|none   where the filler events write
#   EVENTS=a,b,c,d       event sizes in bytes (E1 E2 E3a E3b), comma-separated
#   E1_FORCE=<s>         seconds after read start at which E1 is forced (flagged)
#   PHASE2=1|0           re-read the last 80 files 30 s after phase 1
#   G1=1|0               diagnostic observers (iostat, pidstat, strace on the manager)
#   OUTAGE=1|0           registry-outage check after the bundle, before teardown
#   FILES=<n>            files read in phase 1 (default 280; smoke uses a short read)
#
# Events: E1 at the first poll at or after 150 s with du >= low and the dropped
# counter higher than 15 s earlier (forced at E1_FORCE); E2 = E1 + 180 s;
# E3a = E2 + 180 s; E3b = E3a + 10 s. One fallocate call each.
# Samplers: 15 s v10 sampler; a 2 s metrics sampler for the WHOLE trial (writer
# publish gaps); a back-to-back du sampler from 20 s before to 120 s after each event.
set -euo pipefail
MODE="${1:?usage: 80-v12-trial.sh <run|node> <label> KEY=VALUE...}"
LABEL="${2:?label}"
shift 2
PARAMS=("$@")
BIN=""; ROOT=""; BUDGET=""; QS=""; FILLER=""; EVENTS=""; E1_FORCE=""; PHASE2=1; G1=0; OUTAGE=0; FILES=280
for kv in "${PARAMS[@]}"; do
  case "${kv}" in
    BIN=*) BIN="${kv#*=}";; ROOT=*) ROOT="${kv#*=}";; BUDGET=*) BUDGET="${kv#*=}";; QS=*) QS="${kv#*=}";;
    FILLER=*) FILLER="${kv#*=}";; EVENTS=*) EVENTS="${kv#*=}";; E1_FORCE=*) E1_FORCE="${kv#*=}";;
    PHASE2=*) PHASE2="${kv#*=}";; G1=*) G1="${kv#*=}";; OUTAGE=*) OUTAGE="${kv#*=}";; FILES=*) FILES="${kv#*=}";;
    *) echo "unknown parameter ${kv}" >&2; exit 2;;
  esac
done
case "${BIN}" in OLD|NEW) ;; *) echo "BIN must be OLD or NEW" >&2; exit 2;; esac
case "${ROOT}" in 100|160) ;; *) echo "ROOT must be 100 or 160" >&2; exit 2;; esac
case "${FILLER}" in cache|data|none) ;; *) echo "FILLER must be cache, data or none" >&2; exit 2;; esac
EVENTS="${EVENTS//,/ }"
[ -n "${BUDGET}" ] && [ -n "${QS}" ] && [ -n "${EVENTS}" ] && [ -n "${E1_FORCE}" ] || { echo "BUDGET, QS, EVENTS, E1_FORCE required" >&2; exit 2; }
SAMPLE_S=15; FAST_S=2; E1_EARLIEST_S=150; DROP_WINDOW_S=15
E2_AFTER_S=180; E3A_AFTER_S=180; E3B_AFTER_S=10; PRE_S=20; POST_S=120
P2_GAP_S=30; P2_LO=200; P2_HI=280
EVENT_NAMES="E1 E2 E3a E3b"

# =================================================================== workstation
if [ "${MODE}" = "run" ]; then
  HERE="$(cd "$(dirname "$0")" && pwd)"
  RES="${HERE}/../results"
  REGOUT="${RES}/v12/${LABEL}-registry"; mkdir -p "${REGOUT}"
  log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${HERE}/../TIMELINE.txt" >&2; }
  R="/data/v12/${LABEL}"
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
  ( "${HERE}/rsh.sh" -n node1 "cd ~/bench && rm -f /data/v12-done-${LABEL}; setsid nohup sg docker -c 'bash ~/bench/80-v12-trial.sh node ${LABEL} ${PARAMS[*]}' > ~/bench/v12-${LABEL}.log 2>&1 < /dev/null & disown; exit 0" >/dev/null 2>&1 || true ) &
  sleep 20
  ok=0
  for _ in $(seq 1 600); do
    if "${HERE}/rsh.sh" node1 "test -f /data/v12-done-${LABEL}" >/dev/null 2>&1; then ok=1; break; fi
    if ! "${HERE}/rsh.sh" node1 "pgrep -f '[8]0-v12-trial.sh node ${LABEL} ' >/dev/null" >/dev/null 2>&1; then
      sleep 5
      "${HERE}/rsh.sh" node1 "test -f /data/v12-done-${LABEL}" >/dev/null 2>&1 && { ok=1; break; }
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
  "${HERE}/rsh.sh" node1 "cat ~/bench/v12-${LABEL}.log" > "${RES}/v12/${LABEL}-node-driver.log" 2>&1 || true
  "${HERE}/92-fetch.sh" "v12/${LABEL}" node1 || log "WARN: fetch failed for ${LABEL}"
  log "trial ${LABEL}: collected"
  cat "${RES}/v12/${LABEL}/SUMMARY.txt" 2>/dev/null || true
  [ "${ok}" = 1 ]
  exit $?
fi

# =================================================================== node
[ "${MODE}" = "node" ] || { echo "mode must be run or node" >&2; exit 2; }
. "$(dirname "$0")/env.sh"
export CACHE_BUDGET_BYTES="${BUDGET}"
. "$(dirname "$0")/lib.sh"
need docker; need kubectl

IMG="${MODEL_IMG_B}"
OUT="${RESULTS_DIR}/v12/${LABEL}"
DONE="/data/v12-done-${LABEL}"
LOW=$(awk -v b="${BUDGET}" -v w="${CACHE_LOW_WM}" 'BEGIN{printf "%.0f", b*w}')
HIGH=$(awk -v b="${BUDGET}" -v w="${CACHE_HIGH_WM}" 'BEGIN{printf "%.0f", b*w}')
case "${BIN}" in OLD) BINDIR="${BIN_OLD_DIR}"; WANT_SHA="${OLD_SHA}";; NEW) BINDIR="${BIN_NEW_DIR}"; WANT_SHA="${NEW_SHA}";; esac
case "${ROOT}" in 100) ROOTPART="${CACHE_PART_100}";; 160) ROOTPART="${CACHE_PART_160}";; esac
case "${FILLER}" in cache) FILLERF="${STARGZ_CACHE_MOUNT}/v12filler.img";; data) FILLERF="/data/v12filler.img";; none) FILLERF="";; esac
STEPFILE="${OUT}/.step"; READDONE="${OUT}/.read-done"; FASTON="${OUT}/.fast-on"
rm -rf "${OUT}" "${OUT}-INVALID" "${DONE}"; mkdir -p "${OUT}"
POD="v12-$(echo "${LABEL}" | tr '[:upper:]' '[:lower:]')"
REB0=0
N="$(NODE_CTR)"
CFG=/etc/containerd-stargz-grpc/config.toml

assert_kubelet_wont_evict() {
  local t; t="$(kubelet_eviction_thresholds)"
  echo "kubelet_eviction=${t}"; echo "asserted_utc=$(date -u +%FT%TZ)"
  kubelet_eviction_disabled || die "kubelet would evict on a full partition (thresholds: ${t})"
}
flag() { echo "$2" >> "${OUT}/FLAG-$1.txt"; log "FLAG $1: $2"; }
fs_df() { df -B1 --output=used,avail "$1" 2>/dev/null | tail -1 | awk '{print $1","$2}'; }
filler_alloc() { if [ -n "${FILLERF}" ]; then sudo du -B1 "${FILLERF}" 2>/dev/null | awk '{print $1}'; fi; return 0; }

# ----------------------------------------------------------------- hard_reset hook
# Runs with both daemons stopped, FUSE mounts detached and the current root wiped.
cur_root_part() {
  local d; d=$(stat -c %d "${STARGZ_CACHE_MOUNT}")
  if [ "${d}" = "$(stat -c %d "${CACHE_PART_100}")" ]; then echo "${CACHE_PART_100}"
  elif [ "${d}" = "$(stat -c %d "${CACHE_PART_160}")" ]; then echo "${CACHE_PART_160}"
  else echo unknown; fi
}
v12_hook() {
  local cur; cur=$(cur_root_part)
  echo "root_before_hook=${cur}" >> "${OUT}/root-switch.txt"
  if [ "${cur}" != "${ROOTPART}" ]; then
    # Nothing may still be mounted under the node's view of the root.
    local left; left=$(docker exec "${N}" sh -c "awk '\$5 ~ \"^${STARGZ_ROOT_IN_NODE}/\" {print \$5}' /proc/self/mountinfo")
    if [ -n "${left}" ]; then
      echo "mounts still present under ${STARGZ_ROOT_IN_NODE}" >> "${OUT}/root-switch.txt"; return 1
    fi
    # Carry the snapshotter's state (snapshot metadata, unpacked non-lazy layers,
    # fusestore) so containerd's view stays consistent; never the cache, the index
    # or a filler.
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
  # the target root is wiped exactly as hard_reset wipes the current one
  sudo sh -c "rm -rf ${STARGZ_CACHE_MOUNT}/stargz/httpcache/* ${STARGZ_CACHE_MOUNT}/stargz/fscache/* ${STARGZ_CACHE_MOUNT}/*filler*.img /data/*filler*.img ${STARGZ_CACHE_MOUNT}/stargz/cache-accounting.db ${STARGZ_CACHE_MOUNT}/stargz/cache-accounting.db.corrupt" || true
  # the node must see the same filesystem
  local tag; tag="${ROOT}-$(date +%s)"
  echo "${tag}" | sudo tee "${STARGZ_CACHE_MOUNT}/.whoami" >/dev/null
  [ "$(docker exec "${N}" cat "${STARGZ_ROOT_IN_NODE}/.whoami" 2>/dev/null)" = "${tag}" ] || { echo "node does not see the switched root" >> "${OUT}/root-switch.txt"; return 1; }
  # install the trial's binaries (daemons are stopped, so no text-file-busy)
  local b
  for b in containerd-stargz-grpc stargz-fuse-manager; do
    docker cp "${BINDIR}/${b}" "${N}:/usr/local/bin/${b}" || return 1
  done
  return 0
}
HARD_RESET_HOOK=v12_hook

v12_header() { echo "$(sample_header),df_cache_used,df_cache_avail,df_data_used,df_data_avail,rescans,filler_alloc,step"; }
v12_row() {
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
  v12_header > "${OUT}/sampler.csv"
  ( while :; do v12_row >> "${OUT}/sampler.csv" 2>/dev/null || true; sleep "${SAMPLE_S}"; done ) </dev/null >/dev/null 2>&1 &
  PIDS+=($!)
  echo "ts_epoch,metric_bytes,pressure,dropped,evictions,evicted_bytes,writes_skipped,rebuilds,rebuilding,df_cache_used,df_cache_avail,filler_alloc,step" > "${OUT}/fast-metrics.csv"
  ( while :; do fast_metrics_row >> "${OUT}/fast-metrics.csv" 2>/dev/null || true; sleep "${FAST_S}"; done ) </dev/null >/dev/null 2>&1 &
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

# G1 observers: host-side, do not change the binary.
G1PIDS=()
start_g1() {
  local fm dev
  fm=$(pgrep -f '^/usr/local/bin/stargz-fuse-manager' | head -1)
  dev=$(lsblk -no PKNAME "$(findmnt -no SOURCE "${STARGZ_CACHE_MOUNT}" | sed 's/\[.*//')" 2>/dev/null | head -1)
  { echo "fm_host_pid=${fm}"; echo "device=${dev}"
    echo "goroutine_dump=not available: the shipped configuration sets no debug_address, and the accounting writer runs in the fuse manager, which has no debug endpoint"
  } > "${OUT}/g1-meta.txt"
  ( S_TIME_FORMAT=ISO iostat -x -t 1 "${dev}" > "${OUT}/g1-iostat.txt" 2>&1 ) & G1PIDS+=($!)
  ( S_TIME_FORMAT=ISO pidstat -dtu -h 1 -p "${fm}" > "${OUT}/g1-pidstat.txt" 2>&1 ) & G1PIDS+=($!)
  # --seccomp-bpf: the tracee stops only on the traced calls, not on every system
  # call; the set of traced calls is exactly the pre-registered one.
  sudo strace -f -tt -T -e trace=fsync,fdatasync,unlink,unlinkat --seccomp-bpf -p "${fm}" -o /data/g1-strace-"${LABEL}".txt 2>/data/g1-strace-"${LABEL}".err &
  G1PIDS+=($!)
  sleep 1
}
stop_g1() {
  local p
  for p in "${G1PIDS[@]+"${G1PIDS[@]}"}"; do kill "${p}" 2>/dev/null || true; done
  sudo pkill -INT -f "strace -f -tt -T -e trace=fsync" 2>/dev/null || true
  sleep 2
  pkill -f "iostat -x -t 1" 2>/dev/null || true; pkill -f "pidstat -dtu" 2>/dev/null || true
  G1PIDS=()
  if sudo test -f /data/g1-strace-"${LABEL}".txt; then
    # durations >= 0.1 s, kept in the bundle; the full trace is compressed alongside
    sudo grep -E '<[0-9]+[.][0-9]+>$' /data/g1-strace-"${LABEL}".txt | awk -F'<' '{d=$NF; sub(/>$/, "", d); if (d+0 >= 0.1) print}' > "${OUT}/g1-strace-slow.txt" 2>/dev/null || true
    # shellcheck disable=SC2024  # sudo reads the root-owned trace; the outputs are ours
    sudo sh -c "wc -l < /data/g1-strace-${LABEL}.txt" > "${OUT}/g1-strace-lines.txt" 2>/dev/null || true
    # shellcheck disable=SC2024
    sudo gzip -c /data/g1-strace-"${LABEL}".txt > "${OUT}/g1-strace.txt.gz" 2>/dev/null || true
    # shellcheck disable=SC2024
    sudo cat /data/g1-strace-"${LABEL}".err > "${OUT}/g1-strace-stderr.txt" 2>/dev/null || true
  fi
}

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
  echo "phase,event,$(v12_header)" > "${OUT}/event-snaps.csv"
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
        e1=1; reason="${du};${dropped};${old}"; break
      fi
      if [ "${el}" -ge "${E1_FORCE}" ]; then e1=1; forced=1; reason="${du};${dropped};${old}"; break; fi
    fi
    sleep 2
  done
  if [ "${e1}" != 1 ]; then
    echo "E1,NA,NA,NA,NA,NA,NA,NA,read finished before E1,0,NA,NA,NA,NA,0" >> "${OUT}/events.csv"
    rm -f "${FASTON}"; return 0
  fi
  [ "${forced}" = 1 ] && flag E1-FORCED "E1 forced at ${E1_FORCE} s: condition never met (du;dropped;dropped_15s_ago = ${reason})"
  local te1; te1=$(date +%s)
  local -a dues=("${te1}" $(( te1 + E2_AFTER_S )) $(( te1 + E2_AFTER_S + E3A_AFTER_S )) $(( te1 + E2_AFTER_S + E3A_AFTER_S + E3B_AFTER_S )))
  local -a sizes; read -r -a sizes <<< "${EVENTS}"
  local -a names; read -r -a names <<< "${EVENT_NAMES}"
  local i cum=0 s e res rc err ach cond written
  for i in 0 1 2 3; do
    local due="${dues[$i]}" ev="${names[$i]}" sz="${sizes[$i]}"
    cum=$(( cum + sz ))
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
    if [ "${i}" = 0 ]; then cond="${reason//;/,}"; else cond="NA,NA,NA"; fi
    p=$(metric_one "$(sg_metrics)" stargz_fs_cache_pressure_bytes)
    echo "pre,${ev},$(v12_row)" >> "${OUT}/event-snaps.csv"
    echo "${ev}" > "${STEPFILE}"
    s=$(date +%s.%N); rc=0; err=none; written=0
    if [ -n "${FILLERF}" ]; then
      if [ "${i}" = 0 ]; then sudo rm -f "${FILLERF}"; sudo touch "${FILLERF}"; fi
      ach=$(sudo stat -c %s "${FILLERF}")
      if res=$(sudo fallocate -o "${ach}" -l "${sz}" "${FILLERF}" 2>&1); then written=1
      else rc=1; err="$(echo "${res}" | tr ',\n' ';  ' | cut -c1-120)"; flag FALLOCATE-FAILED "${ev}: ${err}"; fi
      ach=$(sudo stat -c %s "${FILLERF}")
    else
      ach=0; err="no filler in this trial (marker only)"
    fi
    e=$(date +%s.%N)
    echo "${ev},${sz},${cum},${due},${s},${e},${ach},${rc},${err},${forced},${cond},${p},${written}" >> "${OUT}/events.csv"
    echo "post,${ev},$(v12_row)" >> "${OUT}/event-snaps.csv"
    log "event ${ev}: +${sz} (cum ${cum}) -> achieved ${ach} rc ${rc} ${err}"
  done
  local endw=$(( dues[3] + POST_S ))
  while [ "$(date +%s)" -lt "${endw}" ] && [ ! -f "${READDONE}" ]; do sleep 1; done
  rm -f "${FASTON}"
  echo "after-events" > "${STEPFILE}"
}

# Registry-outage check. Files are read one at a time with a 120 s timeout.
OUTAGE_PY='
import os, sys, time, errno
p = os.path.join("/mnt/models", sys.argv[1]); t0 = time.time(); nb = 0
try:
    with open(p, "rb") as f:
        while True:
            c = f.read(32 << 20)
            if not c: break
            nb += len(c)
    print("OK file=%s bytes=%d elapsed_s=%.3f" % (sys.argv[1], nb, time.time() - t0))
except OSError as e:
    print("ERR file=%s errno=%d %s bytes=%d elapsed_s=%.3f" % (sys.argv[1], e.errno, errno.errorcode.get(e.errno, "?"), nb, time.time() - t0))
'
outage_read() { # outage_read <file> <phase>
  local r rc
  r=$(timeout 125 kubectl -n "${TEST_NS}" exec "${POD}" -- timeout 120 python3 -c "${OUTAGE_PY}" "$1" 2>&1); rc=$?
  [ -z "${r}" ] && r="NORESULT file=$1"
  echo "$2,$(date -u +%FT%T.%3NZ),rc=${rc},${r}" | tr '\n' ' ' >> "${OUT}/outage.txt"; echo >> "${OUT}/outage.txt"
}
outage_check() {
  : > "${OUT}/outage.txt"
  echo "block,$(date -u +%FT%TZ),iptables -I OUTPUT -d ${REG_PRIV} -p tcp --dport ${REG_PORT} -j DROP (inside the kind node)" >> "${OUT}/outage.txt"
  docker exec "${N}" iptables -I OUTPUT -d "${REG_PRIV}" -p tcp --dport "${REG_PORT}" -j DROP
  local i
  for i in 276 277 278 279 280; do outage_read "ballast-${i}.bin" blocked-last5; done
  for i in 1 2 3 4 5; do outage_read "ballast-${i}.bin" blocked-first5; done
  docker exec "${N}" iptables -D OUTPUT -d "${REG_PRIV}" -p tcp --dport "${REG_PORT}" -j DROP
  echo "unblock,$(date -u +%FT%TZ)" >> "${OUT}/outage.txt"
  outage_read "ballast-1.bin" unblocked-first1
  docker exec "${N}" iptables -S OUTPUT > "${OUT}/outage-iptables-after.txt" 2>&1 || true
}

# =================================================================== trial
log "=== v12 trial ${LABEL}: ${PARAMS[*]} ==="
echo "pre-reset" > "${STEPFILE}"
kubectl -n "${TEST_NS}" get pods -o name 2>/dev/null | grep -E '^pod/v1[0-2]-' > "${OUT}/stale-pods-removed.txt" || true
while read -r sp; do [ -n "${sp}" ] && teardown_pod "${sp#pod/}"; done < "${OUT}/stale-pods-removed.txt"

docker exec "${N}" sh -c "sed -i -e 's/^  queue_size = .*/  queue_size = ${QS}/' -e 's/^  bytes = .*/  bytes = ${BUDGET}/' ${CFG}"
docker exec "${N}" cat "${CFG}" > "${OUT}/config.toml"
invalid() { echo "$1" > "${OUT}/WHY-INVALID.txt"; mv "${OUT}" "${OUT}-INVALID"; touch "${DONE}"; exit 1; }
grep -q "^  queue_size = ${QS}\$" "${OUT}/config.toml" || invalid "config does not carry queue_size = ${QS}"
grep -q "^  bytes = ${BUDGET}\$" "${OUT}/config.toml" || invalid "config does not carry bytes = ${BUDGET}"
docker exec "${N}" grep ExecStart /etc/systemd/system/stargz-snapshotter.service > "${OUT}/unit-execstart.txt" 2>&1 || true
grep -q -- '--log-level=debug' "${OUT}/unit-execstart.txt" || invalid "snapshotter is not at log level debug"

if ! hard_reset > "${OUT}/hard-reset.txt" 2>&1; then invalid "hard_reset (with root switch / binary install) failed before any measurement"; fi
sg_pids > "${OUT}/daemons.txt" 2>&1 || true
grep -q 'stargz-fuse-manager.*-log-level debug' "${OUT}/daemons.txt" || invalid "fuse manager is not at log level debug"

# The running binaries must be the intended ones.
WANT_GRPC=$(awk '$2 ~ /containerd-stargz-grpc$/ {print $1}' "${BINDIR}/SHA256SUMS.txt")
WANT_FM=$(awk '$2 ~ /stargz-fuse-manager$/ {print $1}' "${BINDIR}/SHA256SUMS.txt")
GPID=$(sg_grpc_pid); FPID=$(sg_fm_pid)
GOT_GRPC=$(docker exec "${N}" sha256sum "/proc/${GPID}/exe" 2>/dev/null | awk '{print $1}')
GOT_FM=$(docker exec "${N}" sha256sum "/proc/${FPID}/exe" 2>/dev/null | awk '{print $1}')
{ echo "bin=${BIN}"; echo "bindir=${BINDIR}"; echo "want_commit=${WANT_SHA}"
  echo "provenance_sha=$(awk -F= '/^sha=/{print $2}' "${BINDIR}/PROVENANCE.txt")"
  echo "want_grpc_sha256=${WANT_GRPC}"; echo "running_grpc_sha256=${GOT_GRPC} (pid ${GPID})"
  echo "want_fm_sha256=${WANT_FM}"; echo "running_fm_sha256=${GOT_FM} (pid ${FPID})"; } > "${OUT}/binary-assert.txt"
if [ -z "${GOT_FM}" ] || [ "${GOT_GRPC}" != "${WANT_GRPC}" ] || [ "${GOT_FM}" != "${WANT_FM}" ] || \
   [ "$(awk -F= '/^sha=/{print $2}' "${BINDIR}/PROVENANCE.txt")" != "${WANT_SHA}" ]; then
  flag WRONG-BINARY "running binaries do not match ${BIN} (${WANT_SHA}); see binary-assert.txt"
fi
[ "$(cur_root_part)" = "${ROOTPART}" ] || invalid "cache root is $(cur_root_part), wanted ${ROOTPART}"
if ! ( assert_kubelet_wont_evict ) > "${OUT}/kubelet.txt" 2>&1; then invalid "kubelet eviction not disabled on the running kubelet"; fi
wait_for 300 "index load finished" index_not_rebuilding || log "WARN: index still rebuilding after 300 s"
M0="$(sg_metrics)"
BUD=$(metric_one "${M0}" stargz_fs_cache_budget_bytes)
awk -v a="${BUD}" -v b="${BUDGET}" 'BEGIN{exit !(a+0==b+0)}' || invalid "running budget ${BUD} != ${BUDGET}"
sync; sudo sh -c 'echo 3 > /proc/sys/vm/drop_caches' 2>/dev/null || log "  (could not drop page cache)"
REB0=$(metric_one "$(sg_metrics)" stargz_cache_index_rebuilds_total)
PART_BYTES=$(df -B1 --output=size "${STARGZ_CACHE_MOUNT}" | tail -1 | tr -d ' ')
{ echo "experiment=v12-rescan-fix"; echo "label=${LABEL}"; echo "params=${PARAMS[*]}"
  echo "bin=${BIN}"; echo "commit=${WANT_SHA}"; echo "root=${ROOT}"; echo "root_partition=${ROOTPART}"
  echo "cache_fs=$(findmnt -no SOURCE "${STARGZ_CACHE_MOUNT}")"; echo "partition_bytes=${PART_BYTES}"
  echo "filler=${FILLER}"; echo "filler_path=${FILLERF:-none}"; echo "queue_size=${QS}"
  echo "budget_bytes=${BUDGET}"; echo "budget_running=${BUD}"; echo "high_bytes=${HIGH}"; echo "low_bytes=${LOW}"
  echo "high_wm=${CACHE_HIGH_WM}"; echo "low_wm=${CACHE_LOW_WM}"; echo "policy=${CACHE_POLICY}"
  echo "event_sizes=${EVENTS}"; echo "e1_earliest_s=${E1_EARLIEST_S}"; echo "e1_force_s=${E1_FORCE}"
  echo "drop_window_s=${DROP_WINDOW_S}"; echo "e2_after_s=${E2_AFTER_S}"; echo "e3a_after_s=${E3A_AFTER_S}"; echo "e3b_after_s=${E3B_AFTER_S}"
  echo "sample_s=${SAMPLE_S}"; echo "fast_s=${FAST_S}"; echo "pre_s=${PRE_S}"; echo "post_s=${POST_S}"
  echo "phase2=${PHASE2}"; echo "phase2_gap_s=${P2_GAP_S}"; echo "phase2_range=${P2_LO}:${P2_HI}"; echo "g1=${G1}"; echo "outage=${OUTAGE}"
  echo "image=${IMG}"; echo "files=${FILES}"; echo "rebuilds_at_start=${REB0}"
  echo "started_utc=$(date -u +%FT%TZ)"
  echo "df_cache_at_start=$(df -B1 "${STARGZ_CACHE_MOUNT}" | tail -1)"
  echo "df_data_at_start=$(df -B1 /data | tail -1)"; } > "${OUT}/meta.txt"

echo "pre-read" > "${STEPFILE}"
start_samplers
trap 'stop_samplers; stop_g1' EXIT
t0=$(now)
deploy_pod "${POD}" "${IMG}" normal 3
if wait_for 300 "pod ready" pod_ready "${POD}"; then
  echo "deploy_to_ready_s=$(elapsed "${t0}")" >> "${OUT}/meta.txt"
else
  kubectl -n "${TEST_NS}" describe pod "${POD}" > "${OUT}/pod-describe.txt" 2>&1 || true
  echo "deploy_to_ready_s=NEVER" >> "${OUT}/meta.txt"
fi
[ "${G1}" = 1 ] && start_g1

echo "read" > "${STEPFILE}"
RB=$(now)
{ echo "read_begin_utc=$(date -u +%FT%T.%3NZ)"; echo "read_begin_epoch=${RB}"; echo "p1_begin_epoch=${RB}"; } >> "${OUT}/meta.txt"
( full_read "${POD}" "${FILES}" > "${OUT}/full-read.txt" 2>&1 || true; touch "${READDONE}" ) &
READ_PID=$!
stepper "${RB}" > "${OUT}/stepper.log" 2>&1 &
STEP_PID=$!
wait "${READ_PID}" || true
P1E=$(now)
{ echo "read_s=$(elapsed "${RB}")"; echo "read_end_utc=$(date -u +%FT%T.%3NZ)"; echo "read_end_epoch=${P1E}"; echo "p1_end_epoch=${P1E}"; } >> "${OUT}/meta.txt"
log "phase 1 finished: $(grep -E '^READ' "${OUT}/full-read.txt" || echo 'no READ line')"
wait "${STEP_PID}" || true
echo "phase1-end" > "${STEPFILE}"
sg_metrics_snapshotter > "${OUT}/metrics-after-phase1.txt"
cache_du > "${OUT}/du-after-phase1.txt"

if [ "${PHASE2}" = 1 ]; then
  sleep "${P2_GAP_S}"
  echo "phase2" > "${STEPFILE}"
  P2B=$(now); echo "p2_begin_epoch=${P2B}" >> "${OUT}/meta.txt"
  mount_probe "${POD}" "${P2_LO}" "${P2_HI}" > "${OUT}/phase2-read.txt" 2>&1 || true
  P2E=$(now); { echo "p2_end_epoch=${P2E}"; echo "phase2_s=$(elapsed "${P2B}")"; } >> "${OUT}/meta.txt"
  log "phase 2 finished: $(grep -E '^READ' "${OUT}/phase2-read.txt" || echo 'no READ line')"
fi
echo "post-read" > "${STEPFILE}"
[ "${G1}" = 1 ] && stop_g1
sleep 45
stop_samplers; trap - EXIT

# --------------------------------------------------------------- evidence bundle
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
{ echo "--- cache partition ---"; df -B1 "${STARGZ_CACHE_MOUNT}"; echo "--- /data ---"; df -B1 /data; } > "${OUT}/df-after.txt"
{ echo "# httpcache fscache stargzroot snapshotter total"; cache_du
  echo "--- filler ---"; [ -n "${FILLERF}" ] && sudo ls -ls --block-size=1 "${FILLERF}"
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
{ echo "=== phase 1 ==="; grep -E '^(READ|ERRNOS|DIRSTAT|LISTDIR|BADFILE)' "${OUT}/full-read.txt"
  echo "=== phase 2 ==="; grep -E '^(READ|ERRNOS|DIRSTAT|LISTDIR|BADFILE)' "${OUT}/phase2-read.txt" 2>/dev/null || echo "not run"
  echo "--- read_s --- $(awk -F= '/^read_s=/{print $2}' "${OUT}/meta.txt")  phase2_s --- $(awk -F= '/^phase2_s=/{print $2}' "${OUT}/meta.txt")"
  echo "--- binary ---"; cat "${OUT}/binary-assert.txt"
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

if [ "${OUTAGE}" = 1 ]; then
  log "registry-outage check (after the bundle, before teardown)"
  outage_check
  cat "${OUT}/outage.txt"
fi

bash "$(dirname "$0")/91-collect-one.sh" "v12/${LABEL}" || log "WARN: collection failed"
teardown_pod "${POD}"
[ -n "${FILLERF}" ] && sudo rm -f "${FILLERF}"
sudo rm -f /data/g1-strace-"${LABEL}".txt
touch "${DONE}"
log "=== v12 trial ${LABEL}: done ==="
