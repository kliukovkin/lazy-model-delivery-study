#!/usr/bin/env bash
# Campaign IX (v12) driver, WORKSTATION side. Runs after 09-v10-bringup.sh.
#   smoke (OLD on /cache-part, NEW on /cache-part-160: one short read with each
#   binary, which also exercises the cache-root switch with the image present),
#   then the trials in the pre-registered order, no reordering. Before each trial
#   the projected end (now + mean trial time so far + 10 min teardown margin) is
#   checked against the 9 h 30 m cap from SESSION-START; the first trial that
#   would cross it and every trial after it are dropped (cut from the end).
#   Then 99-aws-lifecycle.sh down + verify. 63-v10-capwatch.sh (CAP_S=34200)
#   enforces the cap independently.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TL="${HERE}/../TIMELINE.txt"
log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${TL}" >&2; }
S0=$(awk -F'epoch=' '/epoch=/{print $2}' "${HERE}/../SESSION-START.txt")
CAP=$(( S0 + 34200 ))
since() { echo $(( $(date +%s) - S0 )); }

A="BUDGET=50000000000 QS=256 ROOT=100 EVENTS=3000000000,10000000000,8000000000,8000000000 E1_FORCE=400"
B="BUDGET=50000000000 QS=8192 ROOT=100 EVENTS=3000000000,10000000000,8000000000,8000000000 E1_FORCE=400"
D="BUDGET=80000000000 QS=8192 ROOT=160 EVENTS=5000000000,16000000000,12000000000,12000000000 E1_FORCE=600"
TRIALS=(
  "A-old-1|BIN=OLD FILLER=cache ${A}"
  "A-new-1|BIN=NEW FILLER=cache ${A}"
  "A-ctl-new|BIN=NEW FILLER=data ${A}"
  "A-new-2|BIN=NEW FILLER=cache ${A}"
  "A-old-2|BIN=OLD FILLER=cache ${A}"
  "A-new-3|BIN=NEW FILLER=cache ${A}"
  "B-old-2|BIN=OLD FILLER=cache ${B}"
  "B-old-3|BIN=OLD FILLER=cache ${B}"
  "D-ctl-old|BIN=OLD FILLER=data ${D}"
  "D-new-1|BIN=NEW FILLER=cache ${D}"
  "D-old-1|BIN=OLD FILLER=cache ${D}"
  "D-ctl-new|BIN=NEW FILLER=data ${D}"
  "D-new-2|BIN=NEW FILLER=cache ${D}"
  "G1|BIN=NEW FILLER=data ${A} G1=1 OUTAGE=1"
)

analyse() { python3 -I "${HERE}/84-v12-analyse.py" "${HERE}/../results/v12" --json "${HERE}/../results/v12/V12-RESULT.json" > "${HERE}/../results/v12/V12-RESULT.txt" 2>&1 || true; }

log "campaign: re-pushing the harness as it stands now"
"${HERE}/push.sh" reg 2>/dev/null; "${HERE}/push.sh" node1 2>/dev/null
for sm in "smoke-old|BIN=OLD ROOT=100 BUDGET=50000000000 QS=8192 FILLER=none EVENTS=1,1,1,1 E1_FORCE=9999 PHASE2=0 FILES=10" \
          "smoke-new|BIN=NEW ROOT=160 BUDGET=80000000000 QS=8192 FILLER=none EVENTS=1,1,1,1 E1_FORCE=9999 PHASE2=0 FILES=10"; do
  lab="${sm%%|*}"; prm="${sm#*|}"
  log "campaign: ${lab} at +$(since)s (${prm})"
  # shellcheck disable=SC2086
  "${HERE}/80-v12-trial.sh" run "${lab}" ${prm} || true
  if ! grep -q 'attempted=10 ok=10 err=0' "${HERE}/../results/v12/${lab}/full-read.txt" 2>/dev/null; then
    log "campaign: ${lab} FAILED; no trial is run"; "${HERE}/99-aws-lifecycle.sh" down 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY.txt"; exit 1
  fi
done

DURS=(); DROPPED=()
for t in "${TRIALS[@]}"; do
  lab="${t%%|*}"; prm="${t#*|}"
  if [ "${#DROPPED[@]}" -gt 0 ]; then DROPPED+=("${lab}"); continue; fi
  est=1600
  if [ "${#DURS[@]}" -gt 0 ]; then tot=0; for d in "${DURS[@]}"; do tot=$(( tot + d )); done; est=$(( tot / ${#DURS[@]} )); fi
  [ "${lab}" = "G1" ] && est=$(( est + 600 ))
  if [ $(( $(date +%s) + est + 600 )) -gt "${CAP}" ]; then
    log "campaign: ${lab} would end past the cap (+$(since)s now, est ${est}s); dropping it and everything after it"
    DROPPED+=("${lab}"); continue
  fi
  a0=$(date +%s)
  log "campaign: ${lab} at +$(since)s (${prm})"
  # shellcheck disable=SC2086
  "${HERE}/80-v12-trial.sh" run "${lab}" ${prm} || log "${lab} returned non-zero"
  DURS+=($(( $(date +%s) - a0 )))
  analyse
done
[ "${#DROPPED[@]}" -gt 0 ] && log "campaign: dropped by the cap: ${DROPPED[*]}"
log "campaign: trials done at +$(since)s; tearing down"
"${HERE}/99-aws-lifecycle.sh" down 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY.txt"
log "campaign: teardown done at +$(since)s"
