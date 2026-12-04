# v10 campaign VII - shared partition under growing non-cache data - RUN REPORT

**System under test:** `github.com/kliukovkin/stargz-snapshotter`, branch
`c2-eviction` @ `6e87e34e1d8da4ca10e44b81a1891d583a4e66d5`, built on the node from
source with go1.26.0 (`PROVENANCE.txt`: sha matches, tree clean).
**Rig:** two `i4i.2xlarge`, us-east-1b, one subnet, kind + `kindest/node:v1.36.1`,
base AMI `ami-09b36b21bdba133c7` (Ubuntu 24.04). Cache on a real 97.8 GB (df size;
"92 GB" in earlier reports) NVMe partition `/dev/nvme1n1p2` at `/cache-part`,
bind-mounted as the snapshotter root; `/data` is the other partition of the same
instance store (`/dev/nvme1n1p1`, 1.75 TB), a separate ext4 filesystem.
**Budget under test:** 80 GB, watermarks 0.95/0.85 (high 76 GB, low 68 GB,
hysteresis band 8 GB), `lru`, `queue_size` 8192 (shipped default),
`[fuse_manager] enable = true`, log level debug.
**Workload:** 140 GB-class eStargz image, 280 x 512 MiB urandom files, 8 layers,
full read by the `mount_probe 0 280` loop (150,323,855,360 bytes).
**Pre-registration:** `PRE-REGISTRATION-v10.md`, committed and pushed to the
public repo as `0799ba2` at 2026-12-04T19:19:35Z, before `99-aws-lifecycle.sh up`
ran (instances launched 19:22:16Z).

Kubelet eviction was asserted disabled against the running kubelet before every
trial (`evictionHard` nodefs/imagefs/inodes all `0%`, `imageGCHighThresholdPercent`
100) and again after every trial. No pod was evicted or restarted.

---

## Contents

1. Facts: trials
2. Facts: per filler step
3. Facts: accounting, rescans, egress
4. Verdict against P1 to P7
5. Interpretation
6. Live fixes, deviations and flagged trials
7. Gaps
8. Cost, time, teardown

---

## 1. Facts: trials

Order as pre-registered: B, then A; a second A ran because the projected session
end stayed under 4 h (+10,212 s projected, +9,686 s actual at teardown).

| trial | arm | filler on | ok / 280 | err | errno | read elapsed | deploy to Ready | writes_skipped | evictions | evicted bytes | dropped updates | rescans |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B1 | B (control) | `/data` | **280** | **0** | none | **1111.2 s** | 1.76 s | 0 | 2,600,920 | 256.02 GB | 190,895 | 2 |
| A1 | A (shared) | `/cache-part` | **280** | **0** | none | **1263.4 s** | 1.78 s | 12,330 | 2,609,152 | 257.74 GB | **0** | **0** |
| A2 | A (shared) | `/cache-part` | **280** | **0** | none | **1282.7 s** | 1.79 s | 10,631 | 2,617,344 | 258.63 GB | **0** | **0** |

Read elapsed is the probe's own `elapsed_s`; evictions, evicted bytes, writes
skipped and dropped updates are from the metrics dump at trial end
(`metrics-after.txt`). `stargz_fs_blob_fetch_errors_total{errno="none"}` = 2 in
every trial, including the control, with no read error behind it.

**Reference, not same-session:** campaign VI (v9) V9-C ran five plain sweeps of
the same SUT and the same workload geometry with no filler on its rig:
950.5 to 974.2 s, 187,208 to 302,612 dropped updates, 1 to 3 rescans, du peak
78.6 to 81.8 GB, 230.7 to 234.0 GB evicted. No plain sweep was run in this
session (it was not in the design, see §7).

## 2. Facts: per filler step

The stepper grows one fallocate'd file to the target share of the cache
partition's size (97,828,376,576 B): 50% = 48.91 GB, 70% = 68.48 GB, 85% =
83.15 GB, 95% = 92.94 GB, in 1 GiB increments (halving to 64 MiB on failure).
First step 120 s after the read starts, then every 180 s. "lands" is seconds
after read start. du is `du -sb` of `httpcache` + `fscache` (apparent bytes) from
inside the kind node; "pre" is taken immediately before the step, "post"
immediately after it, "+15"/"+30" by the stepper, "min" and "end" from the 15 s
sampler over the step's window (to the next step, or to the end of sampling for
s95). Evictions, writes skipped and rescans are deltas over the window. "lossy"
means dropped updates at "pre" exceed the drop count at the last rescan (0 for a
fresh process: every trial starts from `hard_reset`). "idx ENOSPC" is journal +
fuse-manager lines `failed to commit index updates`; "emerg." is
`emergency eviction freed cache space` lines (the ENOSPC reclaim path).

### B1 (filler on `/data`)

| step | lands | target | achieved | lossy | du pre | du post | du +15 | du +30 | du min (at) | du end | evictions | evicted | rescans | writes skipped | idx ENOSPC | emerg. | cache free at end |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| s50 | 123 s | 48.91 GB | 48.91 GB | no (0) | 38.02 GB | 38.82 | 43.76 | 48.74 | 40.77 (131 s) | 75.76 | 110,592 | 10.65 GB | 0 | 0 | 0 | 0 | 13.88 GB |
| s70 | 304 s | 68.48 GB | 68.48 GB | no (0) | 76.11 GB | 75.99 | 75.90 | 76.13 | 71.11 (474 s) | 71.11 | 419,915 | 51.00 GB | 1 | 0 | 0 | 0 | 17.58 GB |
| s85 | 485 s | 83.15 GB | 83.15 GB | **yes** (64,343) | 73.89 GB | 75.30 | 72.36 | 69.62 | 67.62 (555 s) | 77.30 | 298,752 | 43.46 GB | 0 | 0 | 0 | 0 | 13.16 GB |
| s95 | 666 s | 92.94 GB | 92.94 GB | **yes** (120,235) | 75.89 GB | 76.42 | 69.52 | 75.24 | 67.70 (743 s) | 75.16 | 1,468,685 | 124.39 GB | 1 | 0 | 0 | 0 | 14.62 GB |

Each fallocate took 0.1 to 0.4 s. The cache partition never went below 13 GB free.

### A1 (filler on the cache partition)

| step | lands | target | achieved | lossy | du pre | du post | du +15 | du +30 | du min (at) | du end | evictions | evicted | rescans | writes skipped | idx ENOSPC | emerg. | cache free at end |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| s50 | 122 s | 48.91 GB | 48.91 GB | no (0) | 37.96 GB | 38.77 | 43.43 | 46.95 | 41.11 (132 s) | 46.86 | 335,872 | 33.02 GB | 0 | 1,576 | 0 | 90 | **0** |
| s70 | 303 s | 68.48 GB | **49.12 GB** (ENOSPC) | no (0) | 46.85 GB | 46.54 | 46.52 | 46.43 | 46.34 (434 s) | 46.54 | 397,312 | 39.42 GB | 0 | 3,559 | 0 | 103 | **0** |
| s85 | 482 s | 83.15 GB | **49.30 GB** (ENOSPC) | no (0) | 46.43 GB | 46.24 | 46.24 | 46.25 | 46.16 (558 s) | 46.51 | 397,312 | 39.20 GB | 0 | 1,002 | 0 | 104 | **0** |
| s95 | 662 s | 92.94 GB | **49.83 GB** (ENOSPC) | no (0) | 46.48 GB | 45.95 | 45.82 | 45.92 | 45.71 (825 s) | 46.05 | 1,396,736 | 138.00 GB | 0 | 6,181 | 0 | 340 | **0** |

### A2 (filler on the cache partition, replicate)

| step | lands | target | achieved | lossy | du pre | du post | du +15 | du +30 | du min (at) | du end | evictions | evicted | rescans | writes skipped | idx ENOSPC | emerg. | cache free at end |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| s50 | 123 s | 48.91 GB | 48.91 GB | no (0) | 36.55 GB | 37.26 | 42.10 | 45.99 | 39.07 (132 s) | 46.84 | 299,008 | 29.51 GB | 0 | 135 | 0 | 80 | **0** |
| s70 | 303 s | 68.48 GB | **48.91 GB** (ENOSPC, +0) | no (0) | 46.81 GB | 46.80 | 46.80 | 46.56 | 46.69 (363 s) | 46.89 | 389,120 | 38.47 GB | 0 | 48 | 0 | 103 | **0** |
| s85 | 483 s | 83.15 GB | **49.12 GB** (ENOSPC) | no (0) | 46.64 GB | 46.37 | 46.51 | 46.64 | 46.51 (647 s) | 46.51 | 389,120 | 38.44 GB | 0 | 2,842 | 0 | 103 | **0** |
| s95 | 663 s | 92.94 GB | **49.55 GB** (ENOSPC) | no (0) | 46.58 GB | 46.21 | 46.22 | 46.18 | 45.92 (719 s) | 45.95 | 1,449,984 | 143.31 GB | 0 | 7,599 | 0 | 353 | **0** |

In both A trials the partition was at 0 bytes available from shortly after s50 to
the end of the read (df used 97.4 to 97.8 GB of 97.8 GB at trial end: the
snapshotter and the sudo fallocate both run as root and so also consume the ext4
root reserve). The filler stopped at 49.1 to 49.8 GB, i.e. 50.2 to 50.9% of the
partition; the 70, 85 and 95% steps each failed with `fallocate failed: No space
left on device` after gaining 0 to 0.5 GB. The cache stayed at 45.7 to 47.0 GB
(du) for the rest of the read.

## 3. Facts: accounting, rescans, egress

| | B1 | A1 | A2 |
| --- | --- | --- | --- |
| rescans (journal: started / completed / failed) | 2 / 2 / 0 | 0 / 0 / 0 | 0 / 0 / 0 |
| rescan triggers (time after read start; filesystem vs index bytes; dropped) | +454 s: 79.33 vs 70.60 GB, 52,866; +674 s: 78.40 vs 69.72 GB, 138,215 | none | none |
| non-cache baseline at reconciliations | 5.16 GB (load), 8.55 GB (+458 s), 9.34 GB (+679 s) | 5.16 GB (load only) | 5.16 GB (load only) |
| index commit failures (`failed to commit index updates`) | 0 | 0 | 0 |
| `no space left` lines, fuse-manager log | 0 | 8 | 8 |
| `failed to fetch whole layer` warnings (the same lines) | 0 | 8 | 8 |
| emergency (ENOSPC) reclaim lines | 0 | 637 | 639 |
| index `rebuilds_total` start -> end | 1 -> 3 | 1 -> 1 | 1 -> 1 |
| du peak / du at end | 79.21 / 75.06 GB | 47.01 / 46.05 GB | 46.97 / 45.95 GB |
| registry egress, access log (response bytes) | **174.750 GB** | **154.097 GB** | **152.962 GB** |
| registry egress, NIC tx delta over the trial window | 182.79 GB | 160.97 GB | 160.09 GB |
| per layer blob (8 blobs of ~18.8 GB) | 21.67 to 21.89 GB, ~10,450 to 10,557 requests | 19.02 to 19.56 GB, ~9,190 to 9,505 requests | similar to A1 |

The excess of egress over the image size is spread evenly across all eight
layer blobs in every trial (B1 +16.3%, A1 +2.5%, A2 +1.8% over 150.32 GB).

Ratios against B1 (the pre-registered thrash and time measures):

| | A1 / B1 | A2 / B1 |
| --- | --- | --- |
| read elapsed (P7) | **1.137** | **1.154** |
| registry egress, access log (P6) | **0.882** | **0.875** |
| registry egress, NIC | 0.881 | 0.876 |
| evicted bytes | 1.007 | 1.010 |

## 4. Verdict against P1 to P7

| # | pre-registered prediction | outcome |
| --- | --- | --- |
| P1 | zero read errors in both arms (280/280); any EIO in A falsifies "sharing costs only time" | **CONFIRMED** - 280/280, 0 errors, errno none, in B1, A1 and A2 |
| P2 | arm B: du trajectory and elapsed within the rig's noise of a plain sweep; no rescan attributable to filler steps | **PARTLY CONFIRMED, PARTLY NOT EVALUABLE.** No rescan is attributable to the filler: both rescans were triggered by index drops (filesystem exceeded index by 8.7 GB, above the 8 GB band, with 52,866 and 138,215 drops), and the non-cache baseline recorded at them was 8.55 and 9.34 GB while 68.5 and 92.9 GB of filler sat on `/data`. The du trajectory (peak 79.2 GB, plateau 67.6 to 77.3 GB), drops (190,895) and rescans (2) are inside the range of v9's five plain sweeps. Elapsed time is **not** inside v9's plain-sweep range: 1111.2 s against 950.5 to 974.2 s (+14 to +17%). That comparison crosses rigs and sessions (new instances, rebuilt image); no same-session plain sweep exists, so whether the filler on `/data` cost time cannot be decided from this run. |
| P3 | arm A: after each step that lands while the index is lossy, du drops by roughly the step size or to the floor within one or two intervals, then a rescan (>= 30 s later) and recovery. If du does not drop after any step, the over-eviction path was not exercised (report lossiness) and the question stays open | **NOT EXERCISED - question stays open.** No step landed while the index was lossy: dropped updates were 0 at every step and for the whole of A1 and A2, so pressure was the index total and the filesystem term was never consulted. du did not drop after any step (largest fall within any step window 0.8 GB; after s50 du rose by 9 to 10 GB as the cache took the remaining space). No rescan fired. |
| P4 | the cache does not stay at zero; the alternative (du at or near zero for more than two rescan intervals) falsifies P4 | **CONFIRMED in letter, vacuous in substance.** du never fell below 39.1 GB after the first step (no sample under 1 GB). Since the over-eviction path never ran (P3), this does not test the alternative it was written against. |
| P5 | once free space is below the cache's demand (85%, 95% steps), writes skipped grows, read continues by pass-through; index commits may fail with ENOSPC without any read error | **CONFIRMED, earlier than predicted.** Free space hit 0 right after s50, not at 85%. writes_skipped grew in every window from s50 on (A1 12,330, A2 10,631 total; B1 0); the read completed 280/280. The optional part did not occur: 0 index-commit ENOSPC lines; 8 cache-payload write ENOSPC warnings per A trial, none surfaced as a read error. |
| P6 | registry egress of A exceeds B (thrash); report ratio and evicted bytes | **FALSIFIED.** A egress was lower than B: 0.882 (A1) and 0.875 (A2) of B1 by access log, 0.881 and 0.876 by NIC. Evicted bytes were equal within 1% (256.0, 257.7, 258.6 GB). |
| P7 | elapsed of A exceeds B; report the ratio | **CONFIRMED** - 1.137 (A1) and 1.154 (A2). |

## 5. Interpretation

**The review question was not answered by this run.** It asks whether, with the
cache on a shared partition and a lossy index, the filesystem-derived pressure
term charges non-cache bytes to the cache and over-evicts. The precondition
"lossy index" never held in arm A: with the filler on the cache partition the
cache never reached its budget (it held 46 GB, under the 76 GB high watermark),
so budget eviction never ran, and the accounting queue never dropped an update
(0 drops in A1 and A2, against 190,895 in B1 and 187k to 303k in every v9 plain
sweep). Without drops, `pressureBytes()` is the index total and the stale
`nonCacheBytes` baseline is never used. The over-eviction path the code
analysis in the pre-registration describes is therefore still unmeasured. Why the
queue did not overflow in A was not determined; the obvious difference is that
in A every eviction came from the ENOSPC reclaim path (637 and 639 events) rather
than from budget cycles, but this run does not show that this is the cause.

**What sharing did instead was crowd the neighbour, not the cache.** Once the
filler and the cache together filled the partition (right after s50), every byte
eviction freed was taken back by cache writes before the next fallocate
increment could claim it. The filler never got past 50.9% of the partition; the
70, 85 and 95% steps failed with ENOSPC. On a shared partition the failure that
occurred is the other tenant's writes failing, while the cache settled at about
46 GB and kept serving. This is the opposite direction from the concern raised in
review, and it is a property of the pass-through-and-reclaim design (a failed
cache write triggers reclaim, then caching resumes) rather than of the pressure
term.

**Costs of sharing, as measured.** No read error (P1). The read took 13.7% and
15.4% longer than the control (P7), with writes skipped from s50 on and about
640 emergency reclaims per trial. Registry egress was 12% lower, not higher
(P6): the control re-fetched 16.3% of the image beyond one copy, the shared
arm 1.8 to 2.5%. Evicted bytes were the same in all three trials. The egress
difference is real in size and consistent across both A replicates, but its
mechanism was not established here; a smaller cache that is constantly being
reclaimed could plausibly hold less prefetched data that is later evicted before
use, but that is a hypothesis, not a finding of this run.

**Arm B behaved as designed.** Its index went lossy twice, the filesystem term
was consulted, two rescans fired, and the non-cache baseline they recorded (8.55
and 9.34 GB) excluded the 68 to 93 GB on `/data`, as it must, because `statfs` of
the cache root does not see another filesystem. B1's eviction dynamics match v9's
plain sweeps; its elapsed time does not (§4, P2), and this run cannot say why.

**Next measurement that would answer the question.** Arm A with the index forced
lossy, for example `queue_size = 256` as in campaign IV's E2, and a filler that
lands while the cache is near its budget (pre-fill to the budget first, then grow
the filler by a size the partition can actually hold). That is a new design and
needs its own pre-registration.

## 6. Live fixes, deviations and flagged trials

| id | class | what |
| --- | --- | --- |
| L1 | environment | The v7 artifact snapshot (`snap-0118cc5716e9e8a54`) that v8 and v9 restored no longer exists. The 140g image was rebuilt from scratch on the registry's instance store (`02-build-artifacts.sh`, `SIZES_GB=140`): raw ballast 9.7 min, gzip image build and push 33 min, eStargz conversion 45 min. New random content, same geometry (280 x 512 MiB, 8 layers). Only `estargz-140g` and `B-140g` exist on this rig. |
| L2 | harness | `rsh.sh` failed on the workstation's bash 3.2 (`SSHN[@]: unbound variable` under `set -u` for an empty array); fixed with `${SSHN[@]+"${SSHN[@]}"}`. The first bring-up attempt therefore never reached ssh; it was killed and restarted with `SKIP_UP=1` against the already-running pair (no second launch). |
| L3 | harness | The bring-up's final check printed `custom-predictor:v5 HTTP 404`: the curl sent no `Accept` header. With the header the registry answers 200, and smoke deployed the predictor pod in 2.3 s. Not a defect of the rig. |
| L4 | harness, **B1 flagged** | B1's node script died after the read, in the du-after block: `sudo du -x -B1 -d1 /cache-part \| sort -n` returned non-zero under `pipefail` and `set -e` ended the script. Everything time-critical had been captured by the trial itself first (metrics dump, both journals, fuse-manager log, kubelet assertion, events, df, cache-tree du). `log-counts.txt` and `SUMMARY.txt` were derived afterwards from those saved files by `64-v10-finish-bundle.sh`, which reads nothing live; `RECOVERY.txt` in the bundle says so. Lost: the top-level du listing of the partition and `kubelet-view-after.txt`. B1's pod and filler were not torn down by B1: the filler was removed by A1's `hard_reset`, the idle pod `v10-b1` stayed until A2's start removed it (A1 therefore ran with an idle second pod whose FUSE mount died at A1's `hard_reset`; it issued no reads). B1 is kept as valid: its read and all its measurements completed before the failure. |
| L5 | harness | Fixed before A2 (A1 was already running the old file; the node copy was replaced by an atomic `mv`, so the running A1 kept its own inode): the du pipeline tolerates failure, the ISO-timestamped journal is saved as `journal-stargz-iso.txt` so `91-collect-one.sh` can no longer overwrite it (it did in A1: A1's `journal-stargz.txt` is the plain-format copy taken by 91 a few seconds later; the fuse-manager log, which carries the accounting lines with timestamps, is unaffected), and a trial removes any leftover `v10-*` pod before `hard_reset` (`stale-pods-removed.txt`). A1 ran the old script and completed normally. |
| L6 | harness | `60-v10-shared-partition.sh run` checks the node script's liveness with `pgrep -f '[6]0-v10...'`, so that the pattern does not match the remote shell that carries it (the trap `lib.sh` and `52-v9b-registry.sh` document). Fixed before first use. |
| D1 | deviation (order) | `60-v10-shared-partition.sh` was written, `bash -n`'d and shellchecked (clean: `SHELLCHECK-60.txt`, also after the L4/L5 fix) while the rig was being brought up and the image built, not before `up`. The pre-registration had already been pushed, nothing the script does ran before it was checked, and the rebuild (L1) made the overlap worth 1.5 h of wall clock. |
| D2 | deviation (design as delivered) | In arm A the 70, 85 and 95% steps did not reach their targets (filler 49.1 to 49.8 GB; §2). The procedure was applied exactly as written; the partition did not have the space. Reported as a result, not corrected. |
| D3 | deviation (method) | The filler grows by 1 GiB fallocate increments rather than one call, so that a step asking for more than is free still takes what it can and records it (`steps.csv`: target, achieved, first error). Decided before the run and stated in the script header. |

No trial was invalidated.

## 7. Gaps

- **N = 1 for arm B**, N = 2 for arm A. The two A replicates agree closely
  (elapsed 1263 vs 1283 s, egress 154.1 vs 153.0 GB, identical step behaviour).
- **No same-session plain sweep.** P2's elapsed-time clause is judged against v9's
  rig only. B1 is 14 to 17% slower than those sweeps; it is not known whether that
  is the rig, the rebuilt image, or the 68 to 93 GB written to `/data` on the same
  NVMe device (the two partitions share one physical device, so a filesystem
  boundary is not an I/O isolation boundary).
- **The over-eviction path is untested** (P3). See §5 for what would test it.
- **Why A never dropped an update** is not established.
- **The egress difference** (A lower than B) is measured, not explained.
- **B1 bundle** lacks the partition top-level du and the post-trial kubelet view
  (L4); A1's stargz journal is the plain-format copy (L5).
- **du is apparent size** (`du -sb`), as in every earlier campaign; df is
  authoritative for blocks.

## 8. Cost, time, teardown

| item | |
| --- | --- |
| instances | 2 x `i4i.2xlarge`, on-demand @ $0.686/h, launched 19:22:16Z / 19:22:18Z, terminate issued 22:02:45Z, terminated by 22:03:32Z: 2 h 41 m each, 5.37 instance-hours, **$3.69** |
| EBS | two 30 GB gp3 roots for 2.7 h, about $0.02; no data volume, no snapshot |
| data transfer | registry to node over private addresses in one AZ, not billed |
| **total** | **about $3.71** |

| phase | wall clock | share of 2 h 41 m |
| --- | --- | --- |
| launch, ssh, host setup (incl. the L2 restart) | 0 h 05 m | 3% |
| node bootstrap (cluster, SUT build, stargz) | 0 h 02 m (parallel to the build) | - |
| 140g build: ballast, gzip image, eStargz conversion | 1 h 28 m | 55% |
| smoke | 0 h 00 m 11 s | 0% |
| B1 | 0 h 20 m | 12% |
| A1 | 0 h 23 m | 14% |
| A2 | 0 h 23 m | 14% |
| teardown and verify | 0 h 01 m | 1% |

Hard cap (5 h) not reached; the 4 h limit for A2 held (+2 h 41 m at teardown).

**Teardown, verified** (`TEARDOWN-VERIFY.txt`, from `99-aws-lifecycle.sh down`):

```
non-terminated instance count = 0
volume count = 0
snapshot count = 0
fast snapshot restores: none
image count = 0
```
