#!/usr/bin/env bash
# Campaign XI (v14) hard-cap watch, WORKSTATION side. Runs in its OWN tmux session
# (campaign X lost its cap watcher when the campaign session was closed). At
# SESSION-START + CAP_S it tears the rig down with `99-aws-lifecycle.sh
# down-verified` (retries on EC2 API timeouts), whatever state the campaign is in.
# It also exits early once the campaign's own teardown has been verified.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
S0=$(awk -F'epoch=' '/epoch=/{print $2}' "${HERE}/../SESSION-START.txt")
CAP=$(( S0 + ${CAP_S:-18000} ))
printf '[%s] capwatch: cap at %s (epoch %s)\n' "$(date -u +%FT%TZ)" "$(date -u -r "${CAP}" +%FT%TZ 2>/dev/null || echo "${CAP}")" "${CAP}"
while [ "$(date +%s)" -lt "${CAP}" ]; do
  if [ -f "${HERE}/../TEARDOWN-VERIFY.txt" ] && grep -q '=== teardown verified' "${HERE}/../TEARDOWN-VERIFY.txt"; then
    printf '[%s] capwatch: campaign teardown verified; exiting\n' "$(date -u +%FT%TZ)"; exit 0
  fi
  sleep 30
done
printf '[%s] CAP REACHED: tearing down\n' "$(date -u +%FT%TZ)" | tee -a "${HERE}/../TIMELINE.txt"
"${HERE}/99-aws-lifecycle.sh" down-verified 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY-CAP.txt"
