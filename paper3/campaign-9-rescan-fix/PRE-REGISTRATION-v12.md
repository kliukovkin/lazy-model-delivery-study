# Campaign IX (v12) - rescan-condition fix, replication, natural lossiness and re-read cost on a shared cache partition: pre-registration

Written 2026-12-05 after campaign VIII (v11) and before the v12 rig exists.

Campaign VIII measured a defect in the evaluated commit: non-cache data written to the cache
partition inside the 30 s rescan rate limit, with a lossy index, took the cache 8.3 GB below its
low watermark, and in two of three trials the cache stayed about 8 GB short for the remaining
480 s of the read. It also left four gaps, which this campaign closes or reports as still open:
(1) the fix was named but not built or measured; (2) the lossy index was produced by reducing the
queue to 256, and the not-lossy shared result rested on one trial; (3) a single-pass read cannot
show what over-eviction costs a reader that comes back; (4) the accounting writer paused for 20 to
26 s in every lossy trial and no cause was established.

## Systems under test

- OLD: kliukovkin/stargz-snapshotter, branch c2-eviction, commit
  6e87e34e1d8da4ca10e44b81a1891d583a4e66d5 (the commit evaluated in campaigns I to VIII).
- NEW: branch c2-eviction-r1, commit db9d28127361a72259a49d208f4f77d1fe29563f = OLD plus one
  change in cache/accounting/pressure.go: needsReconcile compares the filesystem reading with the
  low watermark instead of the high watermark. The rate limit (30 s), the lossy precondition and
  the band threshold are unchanged. A unit test that fails on OLD and passes on NEW is part of the
  commit.

Both binaries are built once at bring-up from these commits and their sha256 recorded. Each trial
states which binary ran. No other code change; configuration only (budget, queue_size, cache root).

## What the change is expected to do, from the code

needsReconcile is evaluated after an eviction cycle. A cycle frees at most 4096 chunks, which
routinely leaves the filesystem reading F just under the high watermark. OLD requires F > high, so
once eviction has absorbed a charge the rescan is never considered again. NEW requires F > low.
Eviction never takes F below low, so while the cache is paying for a stale baseline (lossy,
F - index total > band) a rescan is due as soon as the rate limit allows.
Side effect to be measured, not assumed away: on a dedicated partition with a lossy index, NEW also
rescans when index drift alone exceeds the band, which OLD did only when one cycle could not bring
F under high. Each rescan blocks the accounting writer for its duration (2.2 to 3.3 s in VIII).

## Rig, image, workload

As campaigns VII and VIII: 2x i4i.2xlarge, 140 GB-class eStargz image (280 x 512 MiB urandom
files), mount_probe full read (150,323,855,360 bytes), kubelet eviction disabled and asserted
before and after each trial, cache wiped and snapshotter restarted before each trial.
One change to the node disk layout, made at bring-up for every trial: the instance store gets
three partitions instead of two: /data (rest), /cache-part (100 GB, as before; 97.8 GB by df) and
/cache-part-160 (160 GB). Parts A, B and G use /cache-part exactly as VIII; part D uses
/cache-part-160.

Phase 2 (new in this campaign), in every trial of parts A, B and D: 30 s after the full read
completes, the last 80 files of the read order (40 GB) are read again in the same order. Registry
egress, NIC bytes, elapsed and errors are recorded separately for phase 1 and phase 2. No filler
event is issued in phase 2.

## Part A - the fix, shared partition, lossy by queue (as VIII)

Budget 50 GB (high 47.5, low 42.5, band 5), queue_size 256, events and E1 condition exactly as
pre-registered for VIII (E1 +3 GB, E2 +10 GB 180 s later, E3a +8 GB 180 s later, E3b +8 GB 10 s
after E3a; cumulative 3, 13, 21, 29 GB).
- A-old-1, A-old-2: OLD, filler on the cache partition.
- A-new-1, A-new-2, A-new-3: NEW, filler on the cache partition.
- A-ctl-new: NEW, filler on /data (dedicated-partition control for NEW with a lossy index, and the
  phase-2 baseline).
Reference from VIII (not same session): SQ1 to SQ3 (OLD, shared), CQ1 (OLD, control).

## Part B - shared partition, shipped queue, replication of the not-lossy result

Budget 50 GB, queue_size 8192, OLD, filler on the cache partition, events as part A.
- B-old-2, B-old-3 (replicates of VIII S1; E1 is expected to be forced because no drop occurs).

## Part D - natural lossiness at the paper's main budget

Cache on /cache-part-160, budget 80 GB (high 76, low 68, band 8), queue_size 8192 (shipped). Events
scaled to the band: E1 +5 GB, E2 +16 GB 180 s later, E3a +12 GB 180 s later, E3b +12 GB 10 s after
E3a (cumulative 5, 21, 33, 45 GB). E1 condition as in VIII (du >= low and the dropped counter moved
within the last 15 s, not before 150 s), forced at 600 s with a flag. Worst case on the partition:
76 + 45 + non-cache at load, below 157 GB.
- D-ctl-old, D-ctl-new: filler on /data.
- D-old-1: OLD, filler on the cache partition.
- D-new-1, D-new-2: NEW, filler on the cache partition.

## Part G - diagnostic for the accounting-writer pauses (not part of any comparison)

- G1: NEW, configuration of A-ctl-new, with additional observation that does not change the
  binary: iostat -x 1 on the instance-store device, pidstat -dtu 1 for the fuse-manager, a
  goroutine dump every 2 s if the binary exposes a debug or pprof endpoint in its shipped
  configuration, and strace -f -T -e trace=fsync,fdatasync,unlink,unlinkat on the fuse-manager.
  strace changes timing, so G1 is labelled diagnostic and its elapsed, egress and drop counts are
  not compared with anything.

## Registry-outage check (after the last trial, not part of any comparison)

With the last trial's cache in place and no read running: block the registry from the node
(iptables DROP on the registry port), then read with a 120 s timeout each (a) the last 5 files of
the read order and (b) the first 5 files of the read order; record per file OK or errno and
elapsed; remove the block and read one file from (b) again. Reported as observed. Expectation from
the code: files whose chunks are all cached are served; a file with an evicted chunk fails with an
I/O error and is served again once the registry is back.

## Trial order (fixed; no reordering clause)

A-old-1, A-new-1, A-ctl-new, A-new-2, A-old-2, A-new-3, B-old-2, B-old-3, D-ctl-old, D-new-1,
D-old-1, D-ctl-new, D-new-2, G1, outage check.
Hard cap 9 h 30 m wall clock from first instance launch. If the cap forces a cut, trials are
dropped from the end of this list, in order, and the report says which. A flagged trial (E1
forced, fallocate failed, wrong binary) is kept and labelled; it is not rerun and not replaced.

## Sampling and derived quantities

As VIII (15 s sampler, 2 s sampler around events, every reconciliation line and rescan start and
completion with timestamps, registry egress per blob, NIC counter, files OK of 280, errno counts,
elapsed), plus: phase marker; phase-2 egress, elapsed, errors; rescans per trial with the trigger
line; accounting-writer publish gaps longer than 10 s (start, length, drop-counter increase).
Per event, derived as in VIII. Per trial, additionally:
- persistent under-occupancy: after E3b, the longest interval in which du stays more than 1 GB
  below low, and du at the end of phase 1;
- time from E3b to the next rescan start.

## Predictions and what falsifies them

P1 Zero read errors in every trial, both phases. Any read error is reported with its errno and
   falsifies the claim that this path costs only refetching.
P2 A-old: an event inside the rate limit takes du more than 5 GB below low, and in at least one of
   the two trials du stays more than 1 GB below low for more than 120 s (VIII: 2 of 3 trials for
   480 s). If neither trial shows it, the VIII observation is not reproduced and is reported so.
P3 A-new: after E3b a rescan starts no later than 45 s after the previous reconciliation, and du
   is back at or above low within 120 s of E3b, in all three trials. An interval longer than 120 s
   with du more than 1 GB below low in any A-new trial falsifies the fix.
P4 A-new: the depth of the initial drop after E3b is not expected to change (the rate limit is
   unchanged): du minimum more than 5 GB below low. Reported; nothing depends on it.
P5 A-ctl-new (dedicated, lossy): no read error; the number of rescans is reported against VIII CQ1
   (0 rescans, 90,545 drops). Expectation: NEW rescans at least once, because drift alone exceeds
   the band. Elapsed within 5% of the A-old and A-new mean. If elapsed is more than 5% higher, the
   fix has a cost on a dedicated partition and the report says so.
P6 Part B: no drop, E1 forced, pressure minus du changes by less than 1 GB at every event, no
   rescan, in both trials (replicating VIII S1). A drop at queue 8192 in this geometry is reported
   as a deviation from VIII, not hidden.
P7 Part D, lossiness: the index drops updates at queue 8192 once the cache holds more than about
   60 GB (hypothesis from VII B1 against VIII P1, C1, S1). If no D trial is lossy when E1 is due,
   the hypothesis is falsified, E1 is forced, and part D then shows the not-charged path at the
   80 GB budget; this outcome is reported as such and is not repaired by changing the queue.
P8 Part D, if lossy: D-old-1 shows the charge (pressure rises by about the event size within 1 GB
   at E2), and after E3b either a rescan corrects it or du stays more than 1 GB below low; D-new-1
   and D-new-2 are back at or above low within 120 s of E3b. The D-ctl trials show no pressure
   change above 1 GB at any event.
P9 Budget on the dedicated partition at 80 GB (D-ctl-old, D-ctl-new): df of the cache partition
   never exceeds budget plus non-cache at load plus 5 GB; zero errors; rescans per trial reported
   for OLD and NEW.
P10 Phase 2: registry egress in phase 2 is higher in trials that ended phase 1 with du more than
   1 GB below low than in same-part trials that did not. The numbers are the result; if the
   ordering does not hold it is reported as not observed. No size is predicted.
P11 Writer pauses: reported for every queue-256 trial. G1 either attributes each pause longer than
   10 s to a system call or device state visible in its traces, or the report says the cause is
   still not established. No hypothesis is promoted to a finding without a trace that shows it.

## Reporting

RUN-REPORT-v12.md in the format of RUN-REPORT-v11.md: facts tables first (trials with binary,
per event, reconciliations, phase 2, writer gaps), verdict table against P1 to P11,
interpretation, live fixes and deviations, gaps, cost and teardown. Each number carries the file
it came from. Everything falsified or not exercised is stated in the first screen of the report.
