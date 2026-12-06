#!/usr/bin/env bash
# Campaign VIII (v11) driver, second half, WORKSTATION side. Replaces 72 after S1.
#
# Operator order correction received during S1 (recorded in RUN-REPORT-v11 as a
# deviation from the pre-registered order): P1 and C1 dropped no update at all
# with queue_size 8192 and a 50 GB budget, E1 had to be forced in both, and S1's
# events all landed not lossy. So S2 is NOT run. Instead:
#   SQ1 (shared, queue_size 256; already running when 72 was stopped: adopted here)
#   SQ2 (replicate)   CQ1 (control: queue_size 256, filler on /data)
#   SQ3 only if the projected session end stays under 4 h 30 m
# If SQ1 shows no dropped update by 400 s (E1 forced with the dropped counter at
# 0), every later trial uses queue_size 16 instead (arms SQ16 / CQ16).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TL="${HERE}/../TIMELINE.txt"
log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${TL}" >&2; }
S0=$(awk -F'epoch=' '/epoch=/{print $2}' "${HERE}/../SESSION-START.txt")
since() { echo $(( $(date +%s) - S0 )); }
LIMIT=16200
DURS=()
analyse() { python3 -I "${HERE}/71-v11-analyse.py" "${HERE}/../results/v11" > "${HERE}/../results/v11/V11-RESULT.txt" 2>&1 || true; }
run_trial() { # run_trial <arm> <label>
  local a0; a0=$(date +%s)
  log "campaign: ${2} (arm ${1}) at +$(since)s"
  "${HERE}/70-v11-trial.sh" run "$1" "$2" || log "${2} returned non-zero"
  DURS+=($(( $(date +%s) - a0 )))
  analyse
}

log "campaign (73): adopting SQ1 at +$(since)s"
a0=$(date +%s)
"${HERE}/70-v11-trial.sh" adopt SQ SQ1 || log "SQ1 returned non-zero"
DURS+=($(( $(date +%s) - a0 + 20 )))
analyse

E="${HERE}/../results/v11/SQ1/events.csv"
forced=$(awk -F, '$1=="E1"{print $10}' "${E}" 2>/dev/null)
cdrop=$(awk -F, '$1=="E1"{print $12}' "${E}" 2>/dev/null)
if [ "${forced}" = "1" ] && [ "${cdrop:-0}" = "0" ]; then
  log "campaign: SQ1 had no dropped update by 400 s (E1 forced, dropped=0): later trials use queue_size 16"
  SQA=SQ16; CQA=CQ16
else
  log "campaign: SQ1 dropped updates before E1 (forced=${forced}, dropped at E1=${cdrop}): later trials keep queue_size 256"
  SQA=SQ; CQA=CQ
fi
run_trial "${SQA}" SQ2
run_trial "${CQA}" CQ1

tot=0; for d in "${DURS[@]}"; do tot=$(( tot + d )); done
avg=$(( tot / ${#DURS[@]} ))
proj=$(( $(since) + avg + 300 ))
log "campaign: mean trial ${avg}s; projected session end with SQ3 = +${proj}s (limit ${LIMIT})"
if [ "${proj}" -le "${LIMIT}" ]; then
  run_trial "${SQA}" SQ3
else
  log "campaign: SQ3 skipped, it would take the session past 4 h 30 m"
fi
log "campaign: trials done at +$(since)s; tearing down"
"${HERE}/99-aws-lifecycle.sh" down 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY.txt"
log "campaign: teardown done at +$(since)s"
