# Campaign VII (v10) - shared partition under growing non-cache data: pre-registration

Written 2026-12-04, before the rig exists. Question raised in review of Access-2026-57465:
with the cache on a partition shared with other data, and a lossy index, does the
filesystem-derived pressure term charge non-cache bytes to the cache and over-evict?

System under test: kliukovkin/stargz-snapshotter, branch c2-eviction, commit
6e87e34e1d8da4ca10e44b81a1891d583a4e66d5 (the commit the paper evaluates). Rig, image and
workload as in campaigns II to VI: 2x i4i.2xlarge, 92 GB cache partition, budget 80 GB
(watermarks 0.95/0.85), 140 GB-class eStargz image (280 x 512 MiB urandom files), full read
by the mount_probe loop (150,323,855,360 bytes), kubelet eviction disabled and asserted
against the running kubelet before each trial.

## What the code says (cache/accounting/pressure.go at the commit above)

- pressure = index total + dropped updates x mean chunk size; only while the index is lossy
  (drops since the last reconciliation) it is raised to (statfs used - nonCacheBytes).
- nonCacheBytes = statfs used - index total, measured at load and after every rescan.
- a rescan is triggered only when the index is lossy, the filesystem term is above the high
  watermark by more than the hysteresis band, and 30 s have passed since the last one.

So non-cache bytes present at the last reconciliation are excluded; bytes that arrive later,
while the index is lossy, are charged to the cache until the next rescan.

## Arms (same instance pair, same session, order B then A)

B (control, separate filesystems): cache on its own partition; the filler steps are written
to /data (a different filesystem). Full read.
A (shared): the filler steps are written to the cache partition during the full read.
Steps for both arms: fallocate to 50%, 70%, 85%, 95% of the cache partition size, the first
step 120 s after the read starts, 180 s between steps. One replicate per arm (N=1); a second
replicate of A if the session budget allows.

## Sampling (every 15 s, plus per-step markers)

df and du -sb of both cache trees; metrics: stargz_cache_bytes_used, pressure/occupancy,
evictions and evicted bytes, writes skipped, blob fetch failures by errno, dropped updates,
rescan runs, rebuilding flag; registry egress bytes per blob (access log); files read OK of
280, errno counts, elapsed time; journal lines "failed to commit index updates" (index ENOSPC)
and any ENOSPC; kubelet events.

## Predictions and what falsifies them

P1 zero read errors in both arms (280/280). Any EIO in arm A falsifies the claim that sharing
   the partition costs only time.
P2 arm B: du trajectory and elapsed time within the rig's noise of a plain sweep (the filler
   on another filesystem has no effect); no rescan attributable to filler steps.
P3 arm A, after each filler step that lands while the index is lossy: du drops by roughly the
   step size or to the eviction floor within one sampling interval or two (over-eviction),
   then a rescan fires no earlier than 30 s after the previous one and du recovers into the
   remaining free space. If du does not drop after any step, the over-eviction path was not
   exercised (report whether the index was lossy at that moment) and the question stays open.
P4 the cache does not stay at zero: after the rescan the baseline excludes the filler. The
   stronger expectation written in the task brief (cache shrinks to zero and stays there) is
   recorded here as the alternative; du at or near zero for more than two consecutive rescan
   intervals confirms the alternative and falsifies P4.
P5 once free space is below the cache's demand (85% and 95% steps), writes are skipped
   (counter grows) and the read continues by pass-through; index commits may fail with
   ENOSPC (journal warning) without any read error.
P6 thrash measure: registry egress of arm A exceeds arm B. Report the ratio and evicted bytes;
   no threshold is pre-specified, the number is the result.
P7 elapsed time of A exceeds B. Report the ratio; no threshold pre-specified.

## Reporting

RUN-REPORT-v10.md in the format of RUN-REPORT-v5.md: facts tables first, then interpretation,
verdict table against P1 to P7, gaps, cost. Invalid trials preserved and flagged. Evidence
bundle collected at trial end, before teardown.
