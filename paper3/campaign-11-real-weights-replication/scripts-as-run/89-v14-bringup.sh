#!/usr/bin/env bash
# Campaign XI (v14) bring-up (from the v13 bring-up), run from the WORKSTATION.
#   09-v10-bringup.sh
#
# up -> push harness -> registry: base setup + model download, verify and image build; build record copied off
#                    -> node1:    base setup + cluster + SUT build + stargz
# The two hosts are set up in parallel. Every long remote step is launched
# detached (setsid nohup, ssh -n, fire-and-forget) and detected by a marker
# file, so nothing depends on an ssh session staying open (v4 s9 finding 5).
#
# The v7 artifact snapshot that v8/v9 restored no longer exists, so the image
# is rebuilt from scratch on the registry's instance store (v5 did the same).
# Only the 140g image is built: no v10 trial reads anything else.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TL="${HERE}/../TIMELINE.txt"
log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${TL}" >&2; }

if [ "${SKIP_UP:-0}" = 1 ]; then
  log "bring-up: SKIP_UP=1, instances already launched (hosts.env kept)"
else
  log "bring-up: 99-aws-lifecycle.sh up"
  "${HERE}/99-aws-lifecycle.sh" up
  log "instances running"
fi

for h in reg node1; do
  for _ in $(seq 1 60); do
    "${HERE}/rsh.sh" "$h" true >/dev/null 2>&1 && break
    sleep 10
  done
  "${HERE}/rsh.sh" "$h" 'cloud-init status --wait >/dev/null 2>&1 || true; uname -r'
  "${HERE}/push.sh" "$h"
done
log "ssh up on both hosts, harness pushed"

detach() { # detach <host> <marker> <command>
  local h="$1" m="$2" c="$3"
  ( "${HERE}/rsh.sh" -n "$h" "cd ~/bench && rm -f ~/bench/${m}.ok ~/bench/${m}.fail; setsid nohup bash -c '${c} && touch ~/bench/${m}.ok || touch ~/bench/${m}.fail' > ~/bench/${m}.log 2>&1 < /dev/null & disown; exit 0" >/dev/null 2>&1 || true ) &
}
wait_marker() { # wait_marker <host> <marker> <timeout_s>
  local h="$1" m="$2" t="$3"
  for _ in $(seq 1 $(( t / 20 ))); do
    if "${HERE}/rsh.sh" "$h" "test -f ~/bench/${m}.ok" >/dev/null 2>&1; then log "${h}: ${m} OK"; return 0; fi
    if "${HERE}/rsh.sh" "$h" "test -f ~/bench/${m}.fail" >/dev/null 2>&1; then
      log "${h}: ${m} FAILED"; "${HERE}/rsh.sh" "$h" "tail -40 ~/bench/${m}.log" >&2 || true; return 1
    fi
    sleep 20
  done
  log "${h}: ${m} timed out after ${t}s"; return 1
}

log "registry: 00-registry-host-setup.sh; node1: 00-node-host-setup.sh"
detach reg  reg-setup  'bash ./00-registry-host-setup.sh'
detach node1 node-setup 'bash ./00-node-host-setup.sh'
wait_marker reg reg-setup 1800
log "registry: 10-v14-registry-build.sh (download, verify, model and loader images)"
detach reg reg-build 'sg docker -c "bash ./10-v14-registry-build.sh"'
wait_marker node1 node-setup 1800
log "node1: 06-node-bootstrap.sh (cluster, SUT @ 6e87e34e, idxdump, stargz)"
detach node1 node-boot 'sg docker -c "bash ./06-node-bootstrap.sh"'
wait_marker node1 node-boot 3600
wait_marker reg reg-build 9000
"${HERE}/rsh.sh" reg 'cat /data/v14/build-record/IMAGES.txt' | tee -a "${TL}" | tee "${HERE}/../IMAGES.txt"
grep -q 'model_image_digest=sha256:' "${HERE}/../IMAGES.txt" || { log "registry build did not record the model image"; exit 1; }
# v14: the build record leaves the registry host BEFORE any trial (campaign X lost it
# at teardown). Copied as a tarball, unpacked, and checked for the verification list.
mkdir -p "${HERE}/../BUILD-RECORD"
"${HERE}/rsh.sh" reg 'tar -C /data/v14 -czf - build-record' | tar -C "${HERE}/../BUILD-RECORD" -xzf -
ls -la "${HERE}/../BUILD-RECORD/build-record" | tee -a "${TL}"
nok=$(grep -c '^OK' "${HERE}/../BUILD-RECORD/build-record/verify.txt" 2>/dev/null || echo 0)
log "build record copied: verify.txt has ${nok} OK lines (23 expected)"
[ "${nok}" = 23 ] || { log "build record incomplete"; exit 1; }
log "bring-up complete"
