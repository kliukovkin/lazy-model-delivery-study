#!/usr/bin/env bash
# Campaign VIII (v11) driver, WORKSTATION side. Runs after 09-v10-bringup.sh.
#   smoke -> P1 -> C1 -> S1 -> [S1 check] -> S2 -> SQ1 -> S3 (only if the projected
#   session end stays under 4 h 30 m) -> 99-aws-lifecycle.sh down + verify.
# S1 check (TASK step 5): if no event of S1 landed while the index was lossy,
# SQ1 (forced lossy) runs next, before S2.
# The 5 h 30 m hard cap is enforced separately by 63-v10-capwatch.sh (CAP_S=19800).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TL="${HERE}/../TIMELINE.txt"
log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${TL}" >&2; }
S0=$(awk -F'epoch=' '/epoch=/{print $2}' "${HERE}/../SESSION-START.txt")
since() { echo $(( $(date +%s) - S0 )); }
LIMIT_S3=16200
DURS=()
run_trial() { # run_trial <arm> <label>
  local a0; a0=$(date +%s)
  log "campaign: ${2} (arm ${1}) at +$(since)s"
  "${HERE}/70-v11-trial.sh" run "$1" "$2" || log "${2} returned non-zero"
  DURS+=($(( $(date +%s) - a0 )))
  python3 -I "${HERE}/71-v11-analyse.py" "${HERE}/../results/v11" > "${HERE}/../results/v11/V11-RESULT.txt" 2>&1 || true
}

log "campaign: re-pushing the harness as it stands now"
"${HERE}/push.sh" reg 2>/dev/null; "${HERE}/push.sh" node1 2>/dev/null
log "campaign: smoke (18-smoke.sh) at +$(since)s"
"${HERE}/rsh.sh" node1 "cd ~/bench && sg docker -c 'bash ./18-smoke.sh'" 2>&1 | tee "${HERE}/../results-smoke.txt"
grep -q SMOKE_OK "${HERE}/../results-smoke.txt" || { log "smoke FAILED; not running any trial"; exit 1; }

run_trial P P1
run_trial C C1
run_trial S S1

# S1 check: did any S1 event land lossy?
lossy_s1=$(awk -F' [|] ' '$1=="S1" && $6 ~ /^yes/ {n++} END{print n+0}' "${HERE}/../results/v11/V11-RESULT.txt")
log "campaign: S1 events that landed lossy = ${lossy_s1}"
if [ "${lossy_s1}" -eq 0 ]; then
  log "campaign: no S1 event landed lossy; running SQ1 (forced lossy) next, as TASK step 5 requires"
  run_trial SQ SQ1
  run_trial S S2
else
  run_trial S S2
  run_trial SQ SQ1
fi

tot=0; for d in "${DURS[@]}"; do tot=$(( tot + d )); done
avg=$(( tot / ${#DURS[@]} ))
proj=$(( $(since) + avg + 300 ))
log "campaign: mean trial ${avg}s; projected session end with S3 = +${proj}s (limit ${LIMIT_S3})"
if [ "${proj}" -le "${LIMIT_S3}" ]; then
  run_trial S S3
else
  log "campaign: S3 skipped, it would take the session past 4 h 30 m"
fi
log "campaign: trials done at +$(since)s; tearing down"
"${HERE}/99-aws-lifecycle.sh" down 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY.txt"
log "campaign: teardown done at +$(since)s"
