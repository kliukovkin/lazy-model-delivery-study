# Campaign VIII (v11) - filesystem-derived pressure on a shared partition with a lossy index: pre-registration

Written 2026-12-04 after campaign VII (v10) and before the v11 rig exists. Campaign VII did not
exercise the path it was designed for: with an 80 GB budget and a filler that took half of a
97.8 GB partition, the cache never reached its budget, the index never dropped an update, and the
filesystem term of the pressure rule was never consulted. This campaign changes the geometry so
that the budget binds on the shared partition, and asks the same question again:

when non-cache data grows on the cache partition while the index is lossy, how much cache does the
filesystem-derived pressure term evict beyond need, for how long, and at what cost to reads?

System under test: kliukovkin/stargz-snapshotter, branch c2-eviction, commit
6e87e34e1d8da4ca10e44b81a1891d583a4e66d5. No code change. Rig, image and workload as in campaign
VII: 2x i4i.2xlarge, cache partition 97.8 GB (df), 140 GB-class eStargz image (280 x 512 MiB
urandom files), full read by the mount_probe loop (150,323,855,360 bytes), kubelet eviction
disabled and asserted before and after each trial.

## What the code says (cache/accounting/pressure.go, evict.go at the commit above)

- pressure = index total + drops x mean chunk size; while the index is lossy (drops since the last
  reconciliation) it is raised to F = statfs used - nonCacheBytes.
- nonCacheBytes is measured (statfs used - index total) at load and after every rescan.
- evictIfNeeded: if pressure > high, evict toward low, at most 4096 chunks per cycle; then, if the
  index is lossy, at least 30 s have passed since the last reconciliation, F > high, and
  F - index total > (high - low), rescan the tree, which re-measures nonCacheBytes.

Consequences to be tested, for non-cache growth X that arrives after a reconciliation while the
index is lossy:
- X is charged to the cache (F rises by X).
- If X > band (band = high - low): a rescan is due in the first eviction cycle after the step, or
  as soon as the 30 s rate limit allows; over-eviction is what the cycles evict before that.
- If X <= band: no rescan is triggered by X alone; the cache is held up to X lower than it would
  be, until the next rescan (which index drift triggers anyway).
- The cache is never emptied by this path.

## Geometry

Budget 50 GB, watermarks 0.95/0.85: high 47.5 GB, low 42.5 GB, band 5 GB. Shipped queue_size 8192
unless stated. The lower budget (campaigns II to VII used 80 GB) is what leaves room on the
partition for the filler while the budget, not free space, limits the cache.

Filler events, same for every arm that has a filler (cumulative size in parentheses):
- E1: +3 GB (3 GB), below the band.
- E2: +10 GB (13 GB), above the band.
- E3a: +8 GB (21 GB), above the band.
- E3b: +8 GB (29 GB), 10 s after E3a, so that it lands inside the 30 s rate limit of the rescan
  that E3a is expected to trigger.
E1 is issued at the first moment, at or after 150 s into the read, at which du >= low and the
dropped-update counter has increased within the last 15 s (the index is lossy and the budget is
binding); if that does not happen by 400 s the trial is flagged and E1 is issued anyway. E2 is
180 s after E1, E3a 180 s after E2. Each event is one fallocate call; if it fails the trial is
flagged. Worst-case partition use: 47.5 + 29 + about 5.2 (non-cache at load) + block overhead,
below 97.8 GB.

## Trials (one instance pair, one session, in this order)

1. P1: plain sweep, no filler.
2. C1: control, filler events on /data (another filesystem).
3. S1: shared, filler events on the cache partition.
4. S2: shared, replicate.
5. SQ1: shared, queue_size 256 (index forced lossy, as campaign IV E2), to show the result does
   not depend on how the index became lossy.
A sixth trial (S3) only if projected session end stays under 4 h 30 m. Hard cap 5 h 30 m.

## Sampling

15 s sampler as in v10 plus a 2 s sampler from 20 s before to 120 s after each event. Columns as in
v10 (du of both tiers, df of both filesystems, index bytes, pressure, evictions, evicted bytes,
writes skipped, fetch errors by errno, dropped, rebuilds, rescans, rebuilding flag, filler size,
event marker). From the fuse-manager debug log, with timestamps: every "reconciled against the
filesystem" line (partition_used, index_total, non_cache) and every rescan start and completion.
Registry egress per blob from the access log and the NIC counter, per trial. Files read OK of 280,
errno counts, elapsed.

Per event, derived: lossy at the event (dropped minus dropped at the last reconciliation),
seconds since the last reconciliation, pressure minus du immediately before and after, time to the
next rescan start and its duration, nonCacheBytes before and after that rescan, du minimum in the
120 s after the event and its distance below the low watermark (over-eviction, 0 if not below),
evicted bytes in that window, time until du is back at or above low.

## Predictions and what falsifies them

P1 Zero read errors in every trial (280/280). Any read error falsifies the claim that this path
   costs only refetching.
P2 Every event in S1, S2 and SQ1 lands while the index is lossy. An event that lands not lossy
   did not exercise the path and is reported as such; the question counts as answered only if E1
   and at least one above-band event landed lossy in each S trial.
P3 Immediately after each event in the S arms, pressure exceeds its pre-event value by about the
   event size (within 1 GB), while du does not rise. This is the direct evidence that non-cache
   bytes are charged. If pressure does not move, the analysis above is wrong.
P4 E1 (3 GB, below the band): no rescan starts within 30 s of it; over the following window the
   cache's du range sits lower than in C1 at the same phase by at most the band (5 GB); the next
   rescan raises nonCacheBytes by about 3 GB.
P5 E2 and E3a (above the band, more than 30 s after the last reconciliation): a rescan starts
   within 30 s; nonCacheBytes rises by about the event size (within 2 GB); over-eviction (du
   minimum below low) is at most 5 GB and du is back at or above low within 120 s.
P6 E3b (inside the rate limit): the rescan that accounts for it starts no earlier than 30 s after
   the previous one; over-eviction is larger than for E2 and at most the event size (8 GB) plus
   the band.
P7 The cache is never emptied: after du first reaches low, it never falls below 25 GB in any
   trial. The alternative recorded in the campaign VII brief (the cache shrinks toward zero and
   stays there) is confirmed if du stays below 10 GB for more than 60 s in an S trial.
P8 C1: no event changes pressure minus du by more than 1 GB and no rescan starts within 30 s of an
   event except by coincidence with drift (reported with its trigger line).
P9 Cost: elapsed and registry egress of S1, S2 against C1 and P1 are reported as ratios; the
   expectation is egress higher by roughly the over-evicted bytes and elapsed within 5% of C1. No
   threshold decides anything; the numbers are the result.
P10 SQ1 shows the same pattern as S1 and S2 for P3 to P7.

## Reporting

RUN-REPORT-v11.md in the format of RUN-REPORT-v10.md: facts tables first (trials, per event,
reconciliations), verdict table against P1 to P10, interpretation, live fixes and deviations, gaps,
cost and teardown. Each number in the tables carries the file it came from. Invalid or flagged
trials are kept and labelled.
