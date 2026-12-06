#!/usr/bin/env bash
# Campaign VII (v10): finish the evidence bundle of a trial whose node script
# died after its read (B1 and A1 of this campaign: the `du | sort` pipeline in
# the du-after block returned non-zero under `set -o pipefail` and `set -e` ended
# the script). Run ON THE NODE.
#   64-v10-finish-bundle.sh <label>
#
# Everything time-sensitive had already been captured by the dead script before
# the failing line: metrics-after, both journals, fuse-manager.log, kubelet
# assertion, events, df-after and the cache-tree part of du-after. This script
# only DERIVES log-counts.txt and SUMMARY.txt from those saved files, writes
# RECOVERY.txt saying so, and packs the bundle. It reads nothing live, so the
# bundle is not contaminated by whatever trial is running now.
set -euo pipefail
. "$(dirname "$0")/env.sh"
. "$(dirname "$0")/lib.sh"
LABEL="${1:?label}"
OUT="${RESULTS_DIR}/v10/${LABEL}"
[ -d "${OUT}" ] || die "no ${OUT}"
J="${OUT}/journal-stargz.txt"
{ echo "journal_no_space=$(grep -ci 'no space left' "${J}" || true)"
  echo "fuse_manager_no_space=$(grep -ci 'no space left' "${OUT}/fuse-manager.log" || true)"
  echo "index_commit_failed_journal=$(grep -c 'failed to commit index updates' "${J}" || true)"
  echo "index_commit_failed_fm=$(grep -c 'failed to commit index updates' "${OUT}/fuse-manager.log" || true)"
  echo "rescan_started_fm=$(grep -c 'rescanning the cache tree to regain an accurate index' "${OUT}/fuse-manager.log" || true)"
  echo "rescan_complete_fm=$(grep -c 'reconciliation rescan complete' "${OUT}/fuse-manager.log" || true)"
  echo "rescan_failed_fm=$(grep -c 'reconciliation rescan failed' "${OUT}/fuse-manager.log" || true)"
  echo "emergency_eviction_fm=$(grep -c 'emergency eviction freed cache space' "${OUT}/fuse-manager.log" || true)"
} > "${OUT}/log-counts.txt"
M="$(cat "${OUT}/metrics-after.txt")"
REB0=$(awk -F= '/^rebuilds_at_start=/{print $2}' "${OUT}/meta.txt")
{ grep -E '^(READ|ERRNOS|DIRSTAT|LISTDIR|BADFILE)' "${OUT}/full-read.txt" || true
  echo "--- read_s --- $(awk -F= '/^read_s=/{print $2}' "${OUT}/meta.txt")"
  echo "--- steps ---"; cat "${OUT}/steps.csv"
  echo "--- log counts ---"; cat "${OUT}/log-counts.txt"
  echo "--- evictions --- $(metric_sum "${M}" stargz_fs_cache_evictions_total)"
  echo "--- evicted_bytes --- $(metric_sum "${M}" stargz_fs_cache_evicted_bytes_total)"
  echo "--- writes_skipped --- $(metric_sum "${M}" stargz_fs_cache_writes_skipped_total)"
  echo "--- fetch_errors --- $(metric_sum "${M}" stargz_fs_blob_fetch_errors_total)"
  echo "--- dropped --- $(metric_one "${M}" stargz_cache_index_dropped_events_total)"
  echo "--- rebuilds (start -> end) --- ${REB0} -> $(metric_one "${M}" stargz_cache_index_rebuilds_total)"
  echo "--- pod --- $(awk -F= '/^pod_phase_at_end=/{print $2}' "${OUT}/meta.txt") restarts=$(awk -F= '/^pod_restarts_at_end=/{print $2}' "${OUT}/meta.txt")"
} > "${OUT}/SUMMARY.txt"
cat > "${OUT}/RECOVERY.txt" <<EOF
The node script of this trial died after the read, in the du-after block
(\`sudo du -x -B1 -d1 <cache mount> | sort -n\` returned non-zero under
set -o pipefail; set -e then ended the script). Captured BEFORE the failure, by
the trial itself, at trial end: metrics-after.txt, journal-stargz.txt (ISO
timestamps), journal-kubelet.txt, fuse-manager.log, kubelet-after.txt,
pod-events.txt, k8s-events-all.txt, pod-at-end.txt, df-after.txt and the cache
tree + filler lines of du-after.txt. NOT captured: the partition top-level du
listing, kubelet-view-after.txt. log-counts.txt and SUMMARY.txt were derived
afterwards from the saved files by 64-v10-finish-bundle.sh at $(date -u +%FT%TZ);
nothing live was read. The trial's pod and filler were not torn down by the
trial; they were left in place until a later trial's script or the rig
teardown removed them (see RUN-REPORT-v10, live fixes).
EOF
rm -f "${OUT}/.read-done"
TAR="/data/v9-v10-${LABEL}.tar.gz"
tar -czf "${TAR}" -C "$(dirname "${OUT}")" "$(basename "${OUT}")"
ls -lh "${TAR}"
cat "${OUT}/SUMMARY.txt"
