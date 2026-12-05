# v11 campaign VIII - filesystem-derived pressure on a shared partition with a lossy index - RUN REPORT

**System under test:** `github.com/kliukovkin/stargz-snapshotter`, branch
`c2-eviction` @ `6e87e34e1d8da4ca10e44b81a1891d583a4e66d5`, built on the node from
source with go1.26.0 (`PROVENANCE.txt`). No code change; only config (budget,
`queue_size`) differed between arms.
**Rig:** two `i4i.2xlarge`, us-east-1b, kind + `kindest/node:v1.36.1`, base AMI as
campaign VII. Cache partition `/dev/nvme1n1p2` at `/cache-part`, 97.8 GB (df);
`/data` is the other partition of the same NVMe device, a separate ext4.
**Budget:** 50 GB, watermarks 0.95/0.85: high 47.5 GB, low 42.5 GB, band 5 GB,
`lru`, log level debug (asserted per trial from the unit and the manager's argv,
`unit-execstart.txt`, `daemons.txt`); running budget asserted from
`stargz_fs_cache_budget_bytes` = 5e+10 in every trial (`meta.txt`: `budget_running`).
**Workload:** the 140 GB eStargz image rebuilt for this session (no snapshot
exists, as in VII), full read `mount_probe 0 280` (150,323,855,360 bytes).
**Pre-registration:** `PRE-REGISTRATION-v11.md`, committed and pushed as
`cc0bf4e86a3938e2f5b487283efd50659fdf7791` at 2026-12-05T00:52:04Z; the session
started at 00:55:53Z (`SESSION-START.txt`) and instances launched at 00:55:57Z.

Kubelet eviction was asserted disabled against the running kubelet before and
after every trial (`kubelet.txt`, `kubelet-after.txt`). No pod restarted.

Unless stated otherwise, every number below comes from `results/v11/V11-RESULT.txt`
(produced by `scripts-as-run/71-v11-analyse.py` from the bundle files it names in
its column headers) or `V11-RESULT.json` (same numbers, unrounded).

---

## Contents

1. Facts: trials
2. Facts: per event
3. Facts: reconciliations and rescans
4. Verdict against P1 to P10
5. Interpretation
6. Pre-registration against the code
7. Why v10 B1 dropped 190,895 updates and P1/C1 dropped none
8. Live fixes, deviations and flagged trials
9. Gaps
10. Cost, time, teardown

---

## 1. Facts: trials

Run order as executed (see §8 for the deviation from the pre-registered order):
P1, C1, S1, SQ1, SQ2, CQ1, SQ3. S2 was not run; CQ1 is an arm the
pre-registration does not contain.

| trial | arm | queue_size | filler on | ok / 280 | err | elapsed (s) | egress, access log (GB) | egress, NIC (GB) | evicted (GB) | evictions | dropped | rescans started / completed | writes skipped | flags |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| P1 | P | 8192 | none | **280** | 0 | 1030.1 | 178.620 | 186.921 | 284.03 | 2,895,744 | **0** | 0 / 0 | 0 | E1 forced |
| C1 | C | 8192 | `/data` | **280** | 0 | 1045.0 | 182.658 | 190.871 | 285.44 | 2,895,872 | **0** | 0 / 0 | 0 | E1 forced |
| S1 | S | 8192 | cache partition | **280** | 0 | 1060.4 | 176.919 | 184.652 | 283.79 | 2,883,584 | **0** | 0 / 0 | 0 | E1 forced |
| SQ1 | SQ | 256 | cache partition | **280** | 0 | 1043.3 | 181.084 | 188.715 | 291.39 | 2,954,045 | 207,468 | 2 / 2 | 0 | - |
| SQ2 | SQ | 256 | cache partition | **280** | 0 | 1039.3 | 177.199 | 184.239 | 291.56 | 2,962,122 | 210,290 | 2 / 2 | 0 | - |
| CQ1 | CQ | 256 | `/data` | **280** | 0 | 1049.1 | 182.398 | 189.245 | 285.60 | 2,895,827 | 90,545 | 0 / 0 | 0 | - |
| SQ3 | SQ | 256 | cache partition | **280** | 0 | 1044.0 | 181.396 | 188.507 | 284.65 | 2,889,880 | 273,215 | 3 / 3 | 0 | - |

Sources: `full-read.txt` (ok, err, elapsed = the probe's `elapsed_s`),
`metrics-after.txt` (evicted, evictions, dropped, writes skipped),
`log-counts.txt` (rescans), `<label>-registry/registry-blobs.txt` and `egress.txt`
(egress), `FLAG-*.txt` (flags). Errnos: none in every trial. Index-commit ENOSPC
lines: 0 in every trial. Emergency (ENOSPC) reclaim lines: 0 in every trial. Each
of the eight layer blobs was served 21.95 to 22.86 GB per trial (one copy is
~18.8 GB); within a trial the eight blobs differ by at most 0.33 GB.

Lowest du (httpcache + fscache, `du -sb`) after du first reached low, per trial
(`fast-du.csv` + `sampler.csv`): P1 46.12, C1 44.70, S1 44.55, SQ1 34.23, SQ2 34.25,
CQ1 43.75, SQ3 34.48 GB. No trial spent any time below 10 GB after reaching low.

## 2. Facts: per event

Events: E1 +3 GB, E2 +10 GB, E3a +8 GB, E3b +8 GB (cumulative 3, 13, 21, 29 GB),
one `fallocate` call each; every call succeeded in every arm that writes
(`events.csv`: `rc` 0). "at" is seconds after read start.

Columns: **lossy (by)** = dropped at the event minus the drop count carried by the
last rescan start before it (`fast-metrics.csv`, `fuse-manager.log`); **since recon**
= seconds since the last "reconciled against the filesystem" line; **p-du before /
after** = pressure minus du at the last sample before and the first after the
event (`fast-metrics.csv`, `fast-du.csv`); **p rise** = maximum pressure in the 30 s
after the event minus pressure before; **rescan after / dur** = time from the event
to the next rescan start, and that rescan's duration; **nc before / after** =
nonCacheBytes at the last reconciliation before the event and at the one after
that rescan; **du min (at)** = lowest du in the 120 s after the event and when;
**over** = how far that is below low (0 if not); **back** = seconds from the event
until du is again >= low (NA: not within the trial); **evicted** = evicted bytes in
the 120 s after the event. All sizes GB.

### C1 (control, queue 8192, filler on /data; E1 forced)

| event | at | lossy (by) | since recon | p-du before / after | p rise | rescan after / dur | nc before / after | du min (at) | du max | over | back | evicted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E1 | 403 | no (0) | 415 | -0.55 / -0.07 | 0.28 | none | 5.16 / - | 47.29 (+13) | 47.77 | 0 | 0 | 33.20 |
| E2 | 584 | no (0) | 596 | -0.34 / -0.45 | 0.38 | none | 5.16 / - | 47.28 (+55) | 47.80 | 0 | 0 | 31.88 |
| E3a | 764 | no (0) | 775 | -0.50 / -0.48 | 0.36 | none | 5.16 / - | 47.16 (+102) | 47.83 | 0 | 0 | 32.78 |
| E3b | 773 | no (0) | 785 | 0.07 / -0.50 | 0.03 | none | 5.16 / - | 47.16 (+92) | 47.83 | 0 | 0 | 32.83 |

### S1 (shared, queue 8192; E1 forced; no event landed lossy)

| event | at | lossy (by) | since recon | p-du before / after | p rise | rescan after / dur | nc before / after | du min (at) | du max | over | back | evicted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E1 | 404 | **no (0)** | 414 | -0.48 / -0.02 | 0.19 | none | 5.16 / - | 47.24 (+47) | 47.84 | 0 | 0 | 31.97 |
| E2 | 583 | **no (0)** | 593 | -0.07 / -0.11 | 0.12 | none | 5.16 / - | 47.20 (+51) | 47.81 | 0 | 0 | 31.98 |
| E3a | 763 | **no (0)** | 773 | -0.37 / -0.52 | 0.37 | none | 5.16 / - | 47.10 (+5) | 47.80 | 0 | 0 | 32.04 |
| E3b | 773 | **no (0)** | 783 | -0.39 / -0.35 | 0.25 | none | 5.16 / - | 47.23 (+31) | 47.81 | 0 | 0 | 31.51 |

With the index not lossy, 29 GB of foreign data on the cache partition moved
pressure minus du by at most 0.52 GB at any event, and du stayed at 47.1 to 47.8 GB,
the same band as P1 and C1.

### S2

Not run (§8, D1).

### SQ1 (shared, queue 256)

| event | at | lossy (by) | since recon | p-du before / after | p rise | rescan after / dur | nc before / after | du min (at) | du max | over | back | evicted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E1 | 153 | yes (1,199) | 163 | 1.79 / 3.40 | 1.68 | 180.5 / 2.3 | 5.16 / 20.04 | 42.47 (+51) | 45.72 | 0.03 | 54 | 36.03 |
| E2 | 333 | yes (8,794) | 343 | 4.34 / 14.60 | **10.14** | **0.2 / 2.3** | 5.16 / 20.04 | 42.03 (+71) | 47.17 | 0.47 | 75 | 29.18 |
| E3a | 513 | yes (50,555) | 177 | 0.84 / 0.57 | 7.67 | **0.4 / 2.6** | 20.04 / 28.04 | 34.23 (+34) | 46.61 | 8.27 | NA | 41.36 |
| E3b | 523 | yes (7,971) | **7** | 1.25 / 9.86 | 0.61 | **none to end of read** | 28.04 / - | 34.23 (+24) | 39.71 | **8.27** | **NA** | 36.79 |

### SQ2 (shared, queue 256, replicate)

| event | at | lossy (by) | since recon | p-du before / after | p rise | rescan after / dur | nc before / after | du min (at) | du max | over | back | evicted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E1 | 153 | yes (1,447) | 164 | 1.55 / 3.78 | 2.33 | 180.7 / 2.4 | 5.16 / 20.02 | 42.51 (+44) | 45.69 | 0 | 0 | 36.66 |
| E2 | 333 | yes (9,287) | 345 | 4.40 / 14.74 | **10.24** | **0.2 / 2.4** | 5.16 / 20.02 | 42.02 (+71) | 47.12 | 0.48 | 77 | 28.95 |
| E3a | 513 | yes (53,847) | 177 | 0.37 / 7.95 | 7.45 | **0.2 / 2.6** | 20.02 / 28.07 | 34.25 (+38) | 46.86 | 8.25 | NA | 40.04 |
| E3b | 523 | yes (7,579) | **7** | 0.63 / 2.01 | 0.57 | **none to end of read** | 28.07 / - | 34.25 (+28) | 42.36 | **8.25** | **NA** | 36.28 |

### SQ3 (shared, queue 256, second replicate)

| event | at | lossy (by) | since recon | p-du before / after | p rise | rescan after / dur | nc before / after | du min (at) | du max | over | back | evicted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E1 | 153 | yes (1,004) | 164 | 1.70 / 3.17 | 1.39 | 179.6 / 2.2 | 5.16 / 20.02 | 42.48 (+101) | 45.67 | 0.02 | 102 | 36.20 |
| E2 | 332 | yes (8,664) | 344 | 4.25 / 14.65 | **9.95** | **0.2 / 2.2** | 5.16 / 20.02 | 42.04 (+70) | 47.16 | 0.46 | 76 | 29.40 |
| E3a | 514 | yes (71,445) | **23** | 7.05 / 12.88 | 2.28 | **9.4 / 3.3** | 20.44 / 36.88 | 34.48 (+3) | 47.51 | **8.02** | **36** | 41.33 |
| E3b | 523 | yes (87,731) | 32 | 8.51 / 16.01 | 8.77 | 0.3 / 3.3 | 20.44 / 36.88 | 35.32 (+0) | 47.51 | 7.18 | 27 | 20.94 |

In SQ3 a drift-triggered rescan started at +487 s, 27 s before E3a, so E3a (not
E3b) landed inside the 30 s rate limit. The next rescan started at +523 s, 36 s
after the previous start and 0.3 s after E3b, and accounted both events at once
(nonCacheBytes +16.45 GB for 16 GB written).

### CQ1 (control, queue 256, filler on /data)

| event | at | lossy (by) | since recon | p-du before / after | p rise | rescan after / dur | nc before / after | du min (at) | du max | over | back | evicted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E1 | 153 | yes (1,035) | 163 | 1.60 / 1.98 | 0.17 | none | 5.16 / - | 45.30 (+111) | 45.81 | 0 | 0 | 34.41 |
| E2 | 332 | yes (9,269) | 342 | 1.68 / 1.91 | 0.21 | none | 5.16 / - | 45.32 (+13) | 45.79 | 0 | 0 | 32.86 |
| E3a | 513 | yes (15,971) | 523 | 1.75 / 1.77 | 0.10 | none | 5.16 / - | 45.38 (+11) | 45.76 | 0 | 0 | 33.27 |
| E3b | 523 | yes (15,972) | 532 | 1.85 / 1.69 | 0.03 | none | 5.16 / - | 45.38 (+2) | 45.76 | 0 | 0 | 32.42 |

### du immediately before and after each lossy event on the cache partition (P3)

From `fast-du.csv` (last du before, first du after the `fallocate`):

| | E1 | E2 | E3a | E3b |
| --- | --- | --- | --- | --- |
| SQ1 | 45.64 -> 45.72 | 42.73 -> 42.62 | 46.65 -> 46.61 | 42.55 -> 34.54 |
| SQ2 | 45.60 -> 45.69 | 42.67 -> 42.56 | 46.63 -> 46.50 | 43.17 -> 42.36 |
| SQ3 | 45.76 -> 45.67 | 42.89 -> 42.45 | 42.58 -> 34.48 | 34.64 -> 35.32 |

### The 8 GB that SQ1 and SQ2 never got back

After E3b in SQ1 and SQ2, du fell to 34.2 GB within about 3 s, recovered to
39.5 to 39.9 GB, and stayed there until the read ended about 480 s later
(`sampler.csv`, rows from 03:31:18Z on in SQ1), with pressure at 47.1 to 47.5 GB
throughout. No further rescan started in either trial
(`reconcile-lines.jsonl`: the last reconciliation is at +516 s). nonCacheBytes
stayed at 28.04 / 28.07 GB while 29 GB of filler plus the ~5.2 GB load-time
baseline were on the partition.

## 3. Facts: reconciliations and rescans

From `fuse-manager.log` (`reconcile-lines.jsonl`); times after read start;
"trigger" is the rescan-start warning's `filesystem_bytes` and `index_bytes`.

| trial | reconciliations: time, nonCacheBytes (index total, partition used) | rescan starts: time, trigger fs / index, dropped |
| --- | --- | --- |
| P1, C1, S1, CQ1 | load only: -10 to -12 s, 5.16 (0.00, 5.16) | none |
| SQ1 | load 5.16; +336 s 20.04 (42.72, 62.76); +516 s 28.04 (47.33, 75.36) | +333 s 56.92 / 41.47, 8,794; +513 s 54.57 / 42.06, 59,922 |
| SQ2 | load 5.16; +336 s 20.02 (42.91, 62.93); +516 s 28.07 (46.84, 74.91) | +333 s 56.97 / 41.46, 9,287; +513 s 54.17 / 41.60, 63,134 |
| SQ3 | load 5.16; +335 s 20.02 (42.58, 62.60); +491 s 20.44 (48.76, 69.19); +526 s 36.88 (35.84, 72.72) | +333 s 56.80 / 41.35, 8,664; +487 s 48.18 / 40.37, 91,926; +523 s 51.33 / 27.46, 179,925 |

Every rescan took 2.2 to 3.3 s. Every rescan but one (SQ3 +487 s) started within
0.4 s of a filler event. SQ3's +487 s rescan was triggered by drift alone
(filesystem 48.18 vs index 40.37 GB, a 7.8 GB gap above the 5 GB band) and raised
nonCacheBytes by 0.42 GB.

**Writer stalls (unexplained).** In every SQ trial there are 20 to 26 s windows
in which the published pressure is constant to the byte while the dropped
counter climbs by 56,000 to 75,000 (`fast-metrics.csv`): SQ1 +524 to +550 s and
SQ2 +523 to +550 s (both right after E3b), SQ3 +384 to +404 s and +493 to +513 s
(no event in either window). `fuse-manager.log` has no line at all inside these
windows. The windows are where du dropped to 34 GB in SQ1/SQ2. What the writer was
doing is not visible in any collected log.

## 4. Verdict against P1 to P10

| # | prediction | outcome |
| --- | --- | --- |
| P1 | zero read errors in every trial (280/280) | **CONFIRMED** - 280/280, 0 errors, in all seven trials |
| P2 | every event in S1, S2, SQ1 lands lossy; the question counts as answered only if E1 and one above-band event landed lossy in each S trial | **FALSIFIED for S1, CONFIRMED for SQ1 to SQ3.** With queue_size 8192 the index dropped nothing in P1, C1 or S1, all three E1s had to be forced, and 0 of S1's 4 events landed lossy. S2 was not run. With queue_size 256, 12 of 12 events in SQ1, SQ2 and SQ3 landed lossy and E1 fired on its condition at 153 s in each. The question is answered for SQ1 to SQ3 and not for the 8192 configuration, where the path is never entered. |
| P3 | after each S-arm event, pressure exceeds its pre-event value by about the event size (within 1 GB) while du does not rise | **PARTLY CONFIRMED.** du never rose by more than 0.68 GB after any event. Pressure rise within 1 GB of the event size: E2 3/3 (10.14, 10.24, 9.95); E3a 2/3 (7.67, 7.45; SQ3 2.28, inside the rate limit); E1 1/3 (1.68, 2.33, 1.39 against 3); E3b 1/3 (0.61, 0.57; SQ3 8.77). The misses are E1 events and events that coincide with a writer stall (§3) or an in-progress eviction; see §6 for why the published gauge cannot always show the raw charge. |
| P4 | E1 (below band): no rescan within 30 s; du range lower than C1 at the same phase by at most the band; the next rescan raises nonCacheBytes by about 3 GB | **CONFIRMED, last clause not separable.** No rescan within 30 s of E1 (next one 179.6 to 180.7 s later, i.e. E2's). du in the 120 s after E1: SQ1 42.47 to 45.72, SQ2 42.51 to 45.69, SQ3 42.48 to 45.67, against C1 at the same phase (153 to 273 s) 47.23 to 47.78 (lower by at most 4.76) and against CQ1 (same queue_size) 45.30 to 45.81 (lower by at most 2.83): within the band. The next rescan is E2's and raised nonCacheBytes by 14.86 to 14.88 GB for 13 GB written by E1 + E2; the E1 share cannot be separated from E2 and from ~1.9 GB of other non-cache growth. |
| P5 | E2, E3a (above band, > 30 s since reconciliation): rescan within 30 s; nonCacheBytes rises by about the event size (within 2 GB); over-eviction <= 5 GB and du back at low within 120 s | **E2: CONFIRMED except the nonCacheBytes clause read per event; E3a: rescan and nonCacheBytes CONFIRMED, recovery NOT attributable.** E2: rescan 0.2 s after the event in 3/3; over-eviction 0.46 to 0.48 GB; du back at low 75 to 77 s; nonCacheBytes +14.86 to +14.88 GB, which is 10 + E1's 3 + ~1.9 (within 2 GB of 13, not of 10). E3a in SQ1/SQ2 (177 s since reconciliation): rescan 0.2 to 0.4 s after, nonCacheBytes +8.00 / +8.05. The 8.25 to 8.27 GB fall below low in E3a's window happened 10 to 13 s after E3a, i.e. after E3b, and is E3b's (du at +2.4 s after E3a was 46.61). SQ3's E3a was 23 s after a reconciliation and falls under P6, not P5. |
| P6 | E3b (inside the rate limit): the rescan that accounts for it starts no earlier than 30 s after the previous one; over-eviction larger than E2's and at most event size + band | **FALSIFIED in SQ1 and SQ2, CONFIRMED in SQ3** (where the rate-limited event was E3a). SQ1/SQ2: over-eviction 8.27 / 8.25 GB (larger than E2's 0.47, within 8 + 5), but **no rescan ever accounted for E3b**: none started in the remaining ~480 s of the read, and du stayed 2.6 to 3 GB under low and ~8 GB under its usual band to the end. SQ3: the rate-limited E3a was accounted by a rescan 36 s after the previous start (nonCacheBytes +16.45 for E3a + E3b), over-eviction 8.02 GB, back at low in 36 s. |
| P7 | the cache is never emptied: after reaching low, du never below 25 GB; the alternative (du < 10 GB for > 60 s) confirmed if seen | **CONFIRMED.** Lowest du after reaching low: 34.23, 34.25, 34.48 GB in SQ1 to SQ3; 44.55 in S1. No sample below 10 GB after low in any trial. The alternative did not occur. |
| P8 | C1: no event changes pressure minus du by more than 1 GB; no rescan within 30 s of an event except by drift | **CONFIRMED** for C1 (largest change 0.57 GB, no rescan at all) and for CQ1, the lossy control added in this run (largest change 0.38 GB, no rescan at all, although the index was lossy at every event). |
| P9 | cost: elapsed and egress of S1, S2 against C1 and P1 as ratios; expected egress higher by roughly the over-evicted bytes, elapsed within 5% of C1 | **Elapsed CONFIRMED; egress expectation FALSIFIED.** S1/C1 elapsed 1.015, S1/P1 1.029; egress (access log) S1/C1 0.969, S1/P1 0.990. For the arms that did over-evict, against CQ1 (same queue_size): elapsed SQ1 0.994, SQ2 0.991, SQ3 0.995; egress 0.993, 0.971, 0.994; against C1: egress 0.991, 0.970, 0.993. Egress was not higher in any over-evicting trial. Evicted bytes against CQ1: +5.79, +5.96, -0.95 GB. |
| P10 | SQ1 shows the same pattern as S1 and S2 for P3 to P7 | **NOT EVALUABLE as written.** S1 never entered the path and S2 was not run, so there is no S pattern to compare with. SQ1, SQ2 and SQ3 agree with each other to within 0.5 GB on every E1 and E2 quantity; SQ3 differs from SQ1/SQ2 at E3a/E3b only because a drift rescan moved the rate-limit window (§2). |

## 5. Interpretation

**Without drops, foreign bytes are not charged.** With queue_size 8192 and a 50 GB
budget the index dropped no update in P1, C1 or S1, so it was never lossy, the
filesystem term was never consulted, and 29 GB written next to the cache moved
nothing: pressure minus du stayed within 0.52 GB of zero at every S1 event and du
stayed in the same 47.1 to 47.8 GB band as the plain sweep. This is the guard the
code documents (no drops means any excess the filesystem reports is not cache),
observed working.

**With drops, foreign bytes are charged, and above the band they are corrected
within seconds.** With queue_size 256 every event landed lossy. A 10 GB event (E2)
raised published pressure by 9.95 to 10.24 GB, triggered a rescan 0.2 s later in all
three trials, the rescan re-measured nonCacheBytes, and the cost was 0.46 to 0.48 GB
of over-eviction and 75 to 77 s until du was back at low. A 3 GB event (E1, under
the band) did not trigger a rescan; the cache ran up to ~2.8 GB lower than the
lossy control in the 120 s measured after it, and the 3 GB stayed uncorrected until
E2's rescan 180 s later.

**Charge that eviction can absorb inside the rate limit is not corrected at all.**
In SQ1 and SQ2, E3b landed 7 s after E3a's rescan, while the index was again lossy.
Eviction then removed ~8 GB of cache, which brought the filesystem term back under
the high watermark. From then on the rescan condition (filesystem above high after
an eviction cycle, gap above the band) was never true again, so no rescan ran for
the remaining ~480 s and the cache stayed ~8 GB under where it otherwise sat. In
SQ3 the same rate-limited situation arose for E3a, but E3b added another 8 GB 9 s
later, eviction could not absorb both before the rate limit expired, and a rescan
36 s after the previous one corrected both. The difference between "corrected in
36 s" and "never corrected" in these runs is whether the uncorrected charge was
still above high when the 30 s window closed. This matches the code
(`evictIfNeeded` only checks `needsReconcile` after it has evicted, and
`needsReconcile` requires the filesystem term above high), and it is the main
finding of this campaign: the size of a persistent under-occupancy on a shared
partition is bounded by what eviction can remove within one rate-limit window,
not by the band.

**What it cost here.** No read error anywhere. Elapsed time of the over-evicting
trials was within 1% of the lossy control and egress was not higher (0.971 to
0.994 of CQ1). Hypothesis, not tested: the workload reads every file once, so
chunks removed by over-eviction are never requested again, and a single-pass read
cannot show refetch cost; a workload that re-reads would.

**Unexplained.** The 20 to 26 s windows in which the writer published nothing while
drops climbed (§3) occurred in all three SQ trials, twice without any filler event,
and left no log line. Why E1's published pressure rise was 1.4 to 2.3 GB rather than
3 GB is not determined (§6 gives a code reason that would produce an undershoot,
not a measurement of it). The ~1.9 GB of non-cache growth beyond the filler at the
first rescan is not attributed to anything specific.

## 6. Pre-registration against the code

The pre-registration was published unchanged. Reading the SUT before the run, and
the run itself, show three places where its predictions and the code differ:

1. **P3 (pressure jumps by the event size).** The pressure gauge is published from
   the writer after `evictIfNeeded` has run in the same `apply` cycle, and at most
   once a second (`publish`, `publishInterval` = 1 s). When a rescan follows in the
   same cycle (E2, E3a), the jump is visible only if a publish happens between the
   charge and the rescan; when eviction is already running (E1 lands with du at
   low), part of the charge is evicted before the first publish. The observed
   undershoot for E1 is consistent with this; it was not measured directly.
2. **E3b is lossy only if drops resume after E3a's rescan.** The rescan forgives the
   drop count it started from. E3b was lossy in all three trials because the
   writer, blocked by the 2.2 to 3.3 s rescan, let the 256-slot queue overflow
   again (7,579 to 87,731 new drops by E3b); with a larger queue it need not be.
3. **"The next rescan, which index drift triggers anyway".** A rescan is only
   considered after an eviction cycle has run and left the filesystem term above
   high. Uncorrected charge that eviction can work off does not satisfy that, so
   drift does not necessarily trigger a rescan, and in SQ1/SQ2 none came (§5). P4's
   and P6's wording assumed it would.

## 7. Why v10 B1 dropped 190,895 updates and P1/C1 dropped none

Not determined from the logs. What the bundles show:

| trial | budget | cache held (du) | chunks in the index at end | dropped |
| --- | --- | --- | --- | --- |
| v10 B1 | 80 GB | 67 to 79 GB | 699,001 | 190,895 |
| v10 A1 | 80 GB | ~46 GB (partition full) | 460,188 | 0 |
| v10 A2 | 80 GB | ~46 GB | 466,270 | 0 |
| v11 P1 | 50 GB | 47 to 48 GB | 459,623 | 0 |
| v11 C1 | 50 GB | 47 to 48 GB | 476,232 | 0 |
| v11 S1 | 50 GB | 47 to 48 GB | 470,511 | 0 |
| v9 V9-C plain sweeps | 80 GB | 79 to 82 GB peak | - | 187,208 to 302,612 |

(`stargz_cache_chunk_count` in `metrics-after.txt`; v10 and v9 from their published
bundles.) Drops track how much the cache holds, not the budget as configured: v10
A1 had an 80 GB budget but held ~46 GB and dropped nothing, like every 50 GB trial
here. Drops are counted when the writer has not drained the 8192-slot queue
(`send` in `accounting.go`). Hypothesis, not shown by any log: per-cycle writer
work grows with the size of the index (the victim list is built by walking it,
`refill`; bolt transactions get deeper), and at ~700k chunks the writer falls
behind the read's update rate while at ~460k it does not. The logs carry no
per-cycle timing that could confirm or refute this. In B1 eviction-batch lines
were also about 2.4x as frequent (median gap 0.63 s against 1.50 to 1.83 s in the
others), which says the writer was doing more eviction work, not why.

## 8. Live fixes, deviations and flagged trials

| id | class | what |
| --- | --- | --- |
| D1 | **deviation (order)** | Pre-registered order: P1, C1, S1, S2, SQ1, (S3). Executed: P1, C1, S1, SQ1, SQ2, CQ1, SQ3. After S1 the driver followed TASK step 5 (no S1 event lossy, so SQ1 next). During SQ1 the operator corrected the order: S2 not run (with queue 8192 the index does not become lossy, so S2 would repeat S1), then SQ1, SQ2 (replicate), CQ1 (new: lossy control, queue 256, filler on /data), and SQ3 if time allowed (it did). S3 was not run. A further contingency (queue 16 if 256 did not drop by 400 s) was armed and not needed: SQ1 had 1,199 drops at E1 (153 s). |
| D2 | deviation (arm) | CQ1 is not in the pre-registration. It is used as the matched control for P4 and P8 alongside C1, because C1's E1 had to be forced at 403 s and so does not share the SQ trials' phase or queue size. |
| D3 | flagged trials | P1, C1 and S1: `FLAG-E1-FORCED.txt` (condition never met by 400 s: dropped counter 0). Kept and reported; for P1 the events are markers only. No `fallocate` failed in any trial. |
| D4 | procedure | The first driver (`72-v11-campaign.sh`) was stopped by hand 18 s after it launched SQ1, which also ended SQ1's workstation-side wrapper. SQ1's node side was unaffected (detached). `73-v11-campaign-after-s1.sh` took it over with `70-v11-trial.sh adopt`, which waits for the node and cuts the registry window from SQ1's own baseline (taken at 03:20:59Z by the original wrapper), so SQ1's egress window is complete. The node copy of `70-v11-trial.sh` was replaced by an atomic `mv` while SQ1 ran (adds arms CQ/SQ16/CQ16 and adopt mode; the running SQ1 kept its inode). |
| L1 | harness defect | Arm P's marker text in `events.csv` ("arm P: marker only, nothing written") contains a comma and splits the error field; `71-v11-analyse.py` rejoins such rows (P1 only). |
| L2 | analysis fix | The "longest time below 10 GB" measure first counted the ramp at the start of the read; it now counts only after du first reaches low (as P7 is worded). Fixed after P1, before any S trial was analysed. |
| L3 | environment | The 140g image was rebuilt (ballast 9.5 min, gzip build and push 31 min, eStargz conversion 44 min), as in VII. |

## 9. Gaps

- **S2 not run**, so the 8192 configuration has N = 1 shared trial; P10 is not
  evaluable.
- **The writer stalls** (§3) are unexplained and coincide with the E3b drops in
  SQ1/SQ2; an E3b response without a stall was not observed.
- **E1's own nonCacheBytes increment** is not separable (P4, P5).
- **Refetch cost** of over-eviction is not observable with a single-pass read (§5).
- **No per-cycle writer timing** exists in the logs, so §7 stays a correlation.
- `du` is apparent size (`du -sb`), as in every earlier campaign.
- The 2 s metrics sampler ran at 2.2 s and the back-to-back du sampler at 2.4 to
  3.0 s per row (each row records its own times).

## 10. Cost, time, teardown

| item | |
| --- | --- |
| instances | 2 x `i4i.2xlarge`, on-demand @ $0.686/h, launched 00:55:57Z / 00:55:59Z, terminate issued 04:39:01Z, terminated by 04:39:48Z: 3 h 44 m each, 7.46 instance-hours, **$5.12** |
| EBS | two 30 GB gp3 roots for 3.7 h, about $0.03; no data volume, no snapshot |
| data transfer | private, one AZ, not billed |
| **total** | **about $5.15** |

| phase | wall clock |
| --- | --- |
| launch, ssh, host setup | 0 h 02 m |
| node bootstrap (parallel to the build) | 0 h 02 m |
| 140g image build and conversion | 1 h 25 m |
| smoke | 0 h 00 m 11 s |
| P1 / C1 / S1 / SQ1 / SQ2 / CQ1 / SQ3 | 19 m / 20 m / 20 m / 19 m / 19 m / 20 m / 20 m |
| teardown and verify | 0 h 01 m |
| **session** | **3 h 44 m** (cap 5 h 30 m; S3/SQ3 limit 4 h 30 m held) |

**Teardown, verified** (`TEARDOWN-VERIFY.txt`, from `99-aws-lifecycle.sh down`):

```
non-terminated instance count = 0
volume count = 0
snapshot count = 0
fast snapshot restores: none
image count = 0
```
