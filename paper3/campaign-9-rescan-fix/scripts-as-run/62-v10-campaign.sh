#!/usr/bin/env bash
# Campaign VII (v10) driver, WORKSTATION side. Runs after 09-v10-bringup.sh.
#   smoke -> arm B (B1) -> arm A (A1) -> second A (A2) only if the session's
#   wall clock will stay under 4 h -> 99-aws-lifecycle.sh down + verify.
# The order B then A is pre-registered. The 5 h hard cap is enforced
# separately by 63-v10-capwatch.sh, which tears the rig down unconditionally.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TL="${HERE}/../TIMELINE.txt"
log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${TL}" >&2; }
S0=$(awk -F'epoch=' '/epoch=/{print $2}' "${HERE}/../SESSION-START.txt")
since() { echo $(( $(date +%s) - S0 )); }

log "campaign: re-pushing the harness as it stands now"
"${HERE}/push.sh" reg 2>/dev/null; "${HERE}/push.sh" node1 2>/dev/null
log "campaign: smoke (18-smoke.sh) at +$(since)s"
"${HERE}/rsh.sh" node1 "cd ~/bench && sg docker -c 'bash ./18-smoke.sh'" 2>&1 | tee "${HERE}/../results-smoke.txt"
grep -q SMOKE_OK "${HERE}/../results-smoke.txt" || { log "smoke FAILED; not running any arm"; exit 1; }

log "campaign: arm B (B1) at +$(since)s"
"${HERE}/60-v10-shared-partition.sh" run B B1 || log "B1 returned non-zero"
log "campaign: arm A (A1) at +$(since)s"
a0=$(date +%s)
"${HERE}/60-v10-shared-partition.sh" run A A1 || log "A1 returned non-zero"
adur=$(( $(date +%s) - a0 ))
proj=$(( $(since) + adur + 600 ))
log "campaign: A1 took ${adur}s; projected session end with A2 = +${proj}s (limit 14400)"
if [ "${proj}" -le 14400 ]; then
  log "campaign: second A (A2) at +$(since)s"
  "${HERE}/60-v10-shared-partition.sh" run A A2 || log "A2 returned non-zero"
else
  log "campaign: A2 skipped, it would take the session past 4 h"
fi
log "campaign: trials done at +$(since)s; tearing down"
"${HERE}/99-aws-lifecycle.sh" down 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY.txt"
log "campaign: teardown done at +$(since)s"
