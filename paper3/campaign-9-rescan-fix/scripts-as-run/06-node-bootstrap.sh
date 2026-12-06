#!/usr/bin/env bash
# v9 node-host bootstrap phase 2: cluster -> binaries -> idxdump.
#
# Phase 1 (00-node-host-setup.sh) is run separately and BEFORE this, because it
# adds ubuntu to the docker group and a process cannot see a group it was not
# started with. v6 got past this only by accident.
#
# v9 drops v8's second fork build: v8's E1 settled the 9829d7cf-vs-6e87e34e
# question (0.2% same-session, suspicion withdrawn) and no v9 campaign has a
# negative-control arm, so building 9829d7cf here would cost ~5 min per node to
# produce binaries nothing runs.
set -euo pipefail
cd "$(dirname "$0")"
set -a; . ./hosts.env; . ./env.sh; set +a
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
docker info >/dev/null 2>&1 || { log "FATAL: cannot reach the docker API (run under 'sg docker')"; exit 1; }

# v5 F8: production-like evictionHard kills the pod at 90% pre-fill before any
# read happens. Scripted here and asserted again inside every pre-filled trial.
log "=== 01-cluster-up (EVICTION_MODE=kind-default) ==="; EVICTION_MODE=kind-default bash ./01-cluster-up.sh
log "=== 04-fetch-binaries (vanilla v0.18.2) ==="; bash ./04-fetch-binaries.sh
# v12: two systems under test, each built once from its pinned commit.
log "=== 04b: OLD @ ${OLD_SHA} ==="; OUR_BRANCH=c2-eviction OUR_SHA="${OLD_SHA}" OURBIN="${BIN_OLD_DIR}" bash ./04b-build-our-fork.sh
log "=== 04b: NEW @ ${NEW_SHA} ==="; OUR_BRANCH=c2-eviction OUR_SHA="${NEW_SHA}" OURBIN="${BIN_NEW_DIR}" bash ./04b-build-our-fork.sh
grep -q "^sha=${OLD_SHA}\$" "${BIN_OLD_DIR}/PROVENANCE.txt" || { log "FATAL: OLD provenance"; exit 1; }
grep -q "^sha=${NEW_SHA}\$" "${BIN_NEW_DIR}/PROVENANCE.txt" || { log "FATAL: NEW provenance"; exit 1; }
cmp -s "${BIN_OLD_DIR}/stargz-fuse-manager" "${BIN_NEW_DIR}/stargz-fuse-manager" && { log "FATAL: OLD and NEW fuse managers are byte-identical"; exit 1; }
# compatibility: earlier scripts read /data/stargz-bin-ours/PROVENANCE.txt
ln -sfn "${BIN_OLD_DIR}" /data/stargz-bin-ours
log "=== idxdump ==="; export PATH=$PATH:/usr/local/go/bin; (cd idxdump && go build -o /data/idxdump .)
# v12: /cache-root was a plain directory when the node was created; bind the
# 100 GB cache partition on it now and check that the node sees the mount.
sudo mountpoint -q /cache-root || sudo mount --bind "${CACHE_PART_100}" /cache-root
NODE="${CLUSTER_NAME}-control-plane"
dev_host=$(stat -c %d /cache-root); dev_part=$(stat -c %d "${CACHE_PART_100}")
[ "${dev_host}" = "${dev_part}" ] || { log "FATAL: /cache-root is not on ${CACHE_PART_100}"; exit 1; }
docker exec "${NODE}" sh -c "mountpoint -q ${STARGZ_ROOT_IN_NODE}" || { log "FATAL: the node does not see the /cache-root mount (propagation)"; exit 1; }
sudo touch /cache-root/.propagation-probe
docker exec "${NODE}" test -f "${STARGZ_ROOT_IN_NODE}/.propagation-probe" || { log "FATAL: node path is not the host /cache-root"; exit 1; }
sudo rm -f /cache-root/.propagation-probe
log "/cache-root -> ${CACHE_PART_100}, visible in the node at ${STARGZ_ROOT_IN_NODE}"
log "=== 05-setup-stargz (arm=old) ==="; BINSRC="${BIN_OLD_DIR}" ARM_LABEL=ours bash ./05-setup-stargz.sh
log "NODE BOOTSTRAP COMPLETE"
