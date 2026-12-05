#!/usr/bin/env bash
# Campaign VII (v10) hard-cap watch, WORKSTATION side. At SESSION-START + 5 h it
# runs 99-aws-lifecycle.sh down whatever state the campaign is in. Bundles
# already fetched survive; a trial still running at the cap is lost, which is
# the price of the cap and is reported as such.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
S0=$(awk -F'epoch=' '/epoch=/{print $2}' "${HERE}/../SESSION-START.txt")
CAP=$(( S0 + ${CAP_S:-18000} ))
while [ "$(date +%s)" -lt "${CAP}" ]; do
  [ -f "${HERE}/../TEARDOWN-VERIFY.txt" ] && grep -q 'non-terminated instance count = 0' "${HERE}/../TEARDOWN-VERIFY.txt" && { echo "campaign already torn down"; exit 0; }
  sleep 30
done
printf '[%s] CAP REACHED: tearing down\n' "$(date -u +%FT%TZ)" | tee -a "${HERE}/../TIMELINE.txt"
"${HERE}/99-aws-lifecycle.sh" down 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY-CAP.txt"
