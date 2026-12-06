# v12 campaign IX - rescan-condition fix, replication, natural lossiness and re-read cost - RUN REPORT

## First screen: what was confirmed, falsified, not exercised

- **The fix works where it was meant to.** In all three A-new trials an 8 GB non-cache event 7 to 8 s after a
  reconciliation (inside the 30 s rate limit) was rescanned 36 to 37 s after that reconciliation, du was back
  at its low watermark 60 to 61 s after the event, and the longest time more than 1 GB under low was 56 to 57 s
  (P3 confirmed). In both A-old trials the same event left the cache 8.3 to 11.0 GB under low for 557 and 584 s,
  to the end of phase 1 (P2 confirmed, VIII reproduced).
- **Falsified: P6** (part B, shipped queue, replication of VIII S1). B-old-2 dropped 214,039 updates in phase 1,
  E1 fired on its condition, five rescans ran, and the events were charged. B-old-3 reproduced S1 in phase 1
  (0 drops, E1 forced, no rescan) but dropped 44,640 updates and rescanned once in phase 2.
- **Falsified in part: P8.** Both dedicated-partition D controls show a pressure rise of 7.3 and 8.8 GB within 30 s
  of E1 (filler on /data; a drift-triggered rescan follows 19 to 23 s later). D-old-1's E2 charge was 14.66 GB for
  a 16 GB event, outside the 1 GB tolerance.
- **Not observed: P10.** Phase-2 re-read egress was 41 to 45 GB in almost every trial whether or not the cache had
  ended phase 1 under-occupied; the ordering P10 expects does not hold.
- **Not established: the cause of the writer pauses (P11).** 29 accounting-writer publish gaps longer than 10 s occurred (8 in queue-256 trials, 21 at queue 8192, all in parts A, B, D); 11 of them ended within 2 s of a rescan start. G1 (strace, iostat, pidstat) saw no gap longer than 10 s and no traced fsync, fdatasync or unlink call longer than 0.035 s, so it attributes nothing. Goroutine dumps were not possible: the manager has no debug endpoint in the shipped configuration.
- **Unexplained:** why B-old-2 became lossy at queue 8192 and 47 GB when VIII S1 and B-old-3 did not; why
  phase-2 egress in D-old-1 and D-new-2 was 28 GB against 39 to 42 GB in the other D trials.
- No read error in any trial, either phase (P1 confirmed).

---

**Systems under test.** OLD: `kliukovkin/stargz-snapshotter` `c2-eviction` @
`6e87e34e1d8da4ca10e44b81a1891d583a4e66d5`. NEW: `c2-eviction-r1` @
`db9d28127361a72259a49d208f4f77d1fe29563f` (OLD plus `needsReconcile` comparing with the low watermark; branch
pushed to the fork before the run; `go test -race ./cache/accounting/` passes on NEW, and the commit's new test
`TestReconcileIsReachableAfterEvictionAbsorbsAStaleBaseline` fails on OLD: `GO-TEST-RACE-r1.txt`). Both built once on
the node with go1.26.0 (`results/v12/*/binary-assert.txt`):

| binary | containerd-stargz-grpc sha256 | stargz-fuse-manager sha256 |
| --- | --- | --- |
| OLD | `66133ce00308e6e7b5a6f07598d91d34294d88bdedf2a06ec293faee8613bd3e` | `e9f8efdfc8e1e8e061fb6bf04b648b54c415c4d3c919c09f62571ac4aee05256` |
| NEW | `92c6b17c5717637a807fb186a802af412e895378bcc5dc747c05d8fa944cc3ed` | `e3e690f7c11894bf80e9c725cb3a67947500e5aaddbb4b2fda9e3b14896dcfc8` |

Before every trial the sha256 of `/proc/<pid>/exe` of both running daemons was compared with these; every trial
ran the intended binary (`binary-assert.txt`, no `FLAG-WRONG-BINARY`).

**Rig.** Two `i4i.2xlarge`, us-east-1b. Node instance store in three partitions: `/data` (rest, 1.59 TB),
`/cache-part` (97.8 GB by df), `/cache-part-160` (156.4 GB by df). The snapshotter root inside the kind node is a
host directory `/cache-root` bound into the node with HostToContainer propagation; each trial bind-mounts the
partition it needs there, carrying the snapshotter's own state (snapshot metadata, fusestore, non-lazy layers)
but never the cache, index or filler (`root-switch.txt`), and checks that the node sees the same filesystem.
Image rebuilt this session (140 GB-class, 280 x 512 MiB); full read 150,323,855,360 bytes; phase 2 re-reads files
201 to 280 (42,949,672,960 bytes) 30 s after phase 1. Kubelet eviction asserted disabled before and after every
trial. Snapshotter and manager at log level debug (asserted).

**Pre-registration:** `PRE-REGISTRATION-v12.md`, commit `94890a245ee9fda984dcc2c4f84380e2543f214c`, pushed
2026-12-06T00:58:39Z (`PREREG-COMMIT.txt`); session start 01:01:31Z, instances launched 01:01:39Z and 01:01:40Z.

All numbers come from `results/v12/V12-RESULT.txt` / `V12-RESULT.json` (`84-v12-analyse.py`, column headers name
the bundle files) and the tables below are rendered from that JSON by `85-v12-report-tables.py`.

## 1. Facts

### Trials

| trial | binary (sha256 asserted) | cache partition | queue | filler | phase 1 files | phase 1 s | phase 2 files | phase 2 s | dropped (end of phase 1 / end) | rescans | du min after low | du at end of phase 1 | longest du < low-1 GB after E3b (s) | E3b to next rescan (s) | flags |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| A-old-1 | OLD (ok) | 100 GB | 256 | cache | 280/280, 0 err | 1109.2 | 80/80, 0 err | 289.9 | 138767 / 218585 | 2 | 31.53 | 32.20 | 584 | - | - |
| A-new-1 | NEW (ok) | 100 GB | 256 | cache | 280/280, 0 err | 1098.4 | 80/80, 0 err | 271.0 | 209843 / 362914 | 6 | 34.42 | 46.76 | 56 | 29.0 | - |
| A-ctl-new | NEW (ok) | 100 GB | 256 | data | 280/280, 0 err | 1099.4 | 80/80, 0 err | 271.9 | 33030 / 157950 | 2 | 42.71 | 45.36 | 0 | 582.0 | - |
| A-new-2 | NEW (ok) | 100 GB | 256 | cache | 280/280, 0 err | 1094.6 | 80/80, 0 err | 277.7 | 280732 / 426680 | 7 | 34.48 | 46.25 | 56 | 29.7 | - |
| A-old-2 | OLD (ok) | 100 GB | 256 | cache | 280/280, 0 err | 1081.1 | 80/80, 0 err | 272.6 | 164024 / 252028 | 3 | 34.24 | 39.53 | 557 | 907.5 | - |
| A-new-3 | NEW (ok) | 100 GB | 256 | cache | 280/280, 0 err | 1075.3 | 80/80, 0 err | 265.0 | 305464 / 601380 | 8 | 34.35 | 46.79 | 57 | 29.4 | - |
| B-old-2 | OLD (ok) | 100 GB | 8192 | cache | 280/280, 0 err | 1082.2 | 80/80, 0 err | 274.0 | 214039 / 214039 | 5 | 34.39 | 47.20 | 57 | 49.4 | - |
| B-old-3 | OLD (ok) | 100 GB | 8192 | cache | 280/280, 0 err | 1091.3 | 80/80, 0 err | 253.6 | 0 / 44640 | 1 | 42.20 | 47.54 | 0 | 502.1 | E1-FORCED |
| D-ctl-old | OLD (ok) | 160 GB | 8192 | data | 280/280, 0 err | 1068.6 | 80/80, 0 err | 250.7 | 225623 / 265848 | 2 | 65.01 | 71.55 | 21 | 72.0 | - |
| D-new-1 | NEW (ok) | 160 GB | 8192 | cache | 280/280, 0 err | 1060.1 | 80/80, 0 err | 257.0 | 170803 / 213070 | 4 | 56.10 | 74.49 | 41 | 31.4 | - |
| D-old-1 | OLD (ok) | 160 GB | 8192 | cache | 280/280, 0 err | 1059.8 | 80/80, 0 err | 261.8 | 208967 / 337482 | 5 | 56.32 | 75.59 | 41 | 30.0 | - |
| D-ctl-new | NEW (ok) | 160 GB | 8192 | data | 280/280, 0 err | 1055.6 | 80/80, 0 err | 238.5 | 236729 / 348298 | 3 | 67.16 | 74.97 | 0 | 85.1 | - |
| D-new-2 | NEW (ok) | 160 GB | 8192 | cache | 280/280, 0 err | 1058.6 | 80/80, 0 err | 284.5 | 163832 / 307783 | 5 | 56.16 | 75.12 | 46 | 34.1 | - |
| G1 | NEW (ok) | 100 GB | 256 | data | 280/280, 0 err | 3609.8 | 80/80, 0 err | 986.1 | 74755 / 183493 | 2 | 40.85 | 45.12 | 19 | 2161.5 | E1-FORCED |

### Registry egress per phase (GB)

| trial | access log: phase 1 | between phases | phase 2 | after phase 2 | NIC: phase 1 | NIC: phase 2 | access log total | NIC total | evicted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| A-old-1 | 155.442 | 7.466 | 43.242 | 25.223 | 162.701 | 45.266 | 231.478 | 242.156 | 399.89 |
| A-new-1 | 154.709 | 7.440 | 44.498 | 24.511 | 161.914 | 46.557 | 231.570 | 241.926 | 391.03 |
| A-ctl-new | 155.034 | 8.906 | 43.472 | 21.540 | 162.258 | 45.503 | 229.713 | 239.622 | 392.00 |
| A-new-2 | 155.544 | 8.249 | 44.339 | 23.399 | 162.743 | 46.432 | 232.639 | 242.327 | 392.63 |
| A-old-2 | 155.421 | 7.262 | 44.781 | 23.031 | 162.623 | 46.923 | 231.924 | 241.235 | 394.37 |
| A-new-3 | 155.512 | 8.676 | 43.107 | 20.585 | 162.753 | 45.123 | 229.289 | 238.503 | 387.40 |
| B-old-2 | 155.290 | 7.469 | 44.713 | 22.866 | 162.516 | 46.775 | 232.089 | 241.072 | 386.81 |
| B-old-3 | 154.975 | 7.985 | 41.438 | 22.200 | 162.219 | 43.406 | 228.930 | 237.164 | 380.48 |
| D-ctl-old | 155.442 | 8.467 | 41.292 | 25.428 | 162.693 | 43.204 | 233.299 | 241.378 | 360.13 |
| D-new-1 | 155.401 | 8.381 | 41.826 | 23.901 | 162.643 | 43.785 | 232.168 | 240.207 | 357.70 |
| D-old-1 | 154.636 | 8.183 | 28.138 | 24.712 | 161.852 | 29.444 | 219.181 | 225.726 | 338.24 |
| D-ctl-new | 156.045 | 8.448 | 38.611 | 23.279 | 163.313 | 40.401 | 230.007 | 236.932 | 348.73 |
| D-new-2 | 155.481 | 8.162 | 27.203 | 25.775 | 162.736 | 28.488 | 219.617 | 226.723 | 346.26 |
| G1 | 185.662 | 2.082 | 50.773 | 35.420 | 194.340 | 53.125 | 278.353 | 286.734 | 397.60 |

### Per event, Part A

| trial | event | at (s) | lossy (by) | since recon (s) | p-du before / after | p rise 30 s | next rescan after (s) / dur | nonCache before -> after | du min (at s) | below low | back at low (s) | evicted 120 s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| A-old-1 | E1 | 153 | yes (505) | 163 | 1.95 / 2.83 | 0.07 | 179.6 / 2.2 | 5.16 -> 19.98 | 42.51 (6) | 0.00 | 0 | 34.50 |
| A-old-1 | E2 | 332 | yes (6328) | 343 | 4.50 / 4.71 | 10.07 | 0.2 / 2.2 | 5.16 -> 19.98 | 42.04 (65) | 0.46 | 82 | 28.54 |
| A-old-1 | E3a | 513 | yes (7969) | 16 | 1.15 / 12.24 | 3.54 | - / - | 20.39 -> - | 31.53 (15) | 10.97 | - | 44.81 |
| A-old-1 | E3b | 524 | yes (31989) | 27 | 12.25 / 17.52 | 3.27 | - / - | 20.39 -> - | 31.53 (4) | 10.97 | - | 48.11 |
| A-new-1 | E1 | 155 | yes (676) | 167 | -0.15 / 7.29 | 2.59 | 90.0 / 2.1 | 5.16 -> 9.96 | 42.45 (108) | 0.05 | 111 | 32.18 |
| A-new-1 | E2 | 336 | yes (24596) | 89 | 1.76 / 10.44 | 10.92 | 0.4 / 3.6 | 9.96 -> 20.97 | 42.23 (24) | 0.27 | 28 | 29.42 |
| A-new-1 | E3a | 515 | yes (65712) | 175 | 0.69 / 7.04 | 6.17 | 0.2 / 2.6 | 20.97 -> 28.31 | 34.42 (38) | 8.08 | 71 | 32.33 |
| A-new-1 | E3b | 526 | yes (7292) | 7 | 0.92 / 9.64 | 0.00 | 29.0 / 2.9 | 28.31 -> 36.67 | 34.42 (28) | 8.08 | 61 | 29.04 |
| A-ctl-new | E1 | 153 | yes (1522) | 164 | 1.40 / 1.76 | 0.28 | 952.4 / 2.7 | 5.16 -> 7.57 | 45.35 (51) | 0.00 | 0 | 32.67 |
| A-ctl-new | E2 | 333 | yes (7203) | 344 | 1.86 / 1.71 | 0.06 | 772.1 / 2.7 | 5.16 -> 7.57 | 45.44 (6) | 0.00 | 0 | 31.60 |
| A-ctl-new | E3a | 514 | yes (13280) | 525 | 1.60 / 1.77 | 0.24 | 591.7 / 2.7 | 5.16 -> 7.57 | 45.37 (9) | 0.00 | 0 | 31.18 |
| A-ctl-new | E3b | 523 | yes (13650) | 534 | 1.43 / 1.75 | 0.35 | 582.0 / 2.7 | 5.16 -> 7.57 | 45.28 (113) | 0.00 | 0 | 30.75 |
| A-new-2 | E1 | 153 | yes (848) | 164 | 1.54 / 1.54 | 0.56 | 73.7 / 2.1 | 5.16 -> 10.05 | 42.40 (91) | 0.10 | 93 | 32.85 |
| A-new-2 | E2 | 334 | yes (9683) | 28 | 1.07 / 11.30 | 4.31 | 1.7 / 3.7 | 10.82 -> 21.24 | 38.84 (4) | 3.66 | 18 | 29.35 |
| A-new-2 | E3a | 513 | yes (56762) | 174 | 0.35 / 6.93 | 6.35 | 0.1 / 2.6 | 21.24 -> 28.38 | 34.48 (39) | 8.02 | 72 | 31.53 |
| A-new-2 | E3b | 523 | yes (6761) | 8 | 1.31 / 9.52 | 0.00 | 29.7 / 3.0 | 28.38 -> 36.46 | 34.48 (29) | 8.02 | 61 | 27.63 |
| A-old-2 | E1 | 153 | yes (664) | 165 | 1.27 / 4.21 | 0.45 | 179.7 / 2.4 | 5.16 -> 19.95 | 42.38 (108) | 0.12 | 110 | 34.88 |
| A-old-2 | E2 | 332 | yes (7396) | 344 | 4.74 / 14.24 | 9.43 | 0.4 / 2.4 | 5.16 -> 19.95 | 42.03 (74) | 0.47 | 81 | 29.35 |
| A-old-2 | E3a | 513 | yes (55209) | 178 | 0.51 / 8.05 | 7.17 | 0.2 / 2.4 | 19.95 -> 27.98 | 34.24 (35) | 8.26 | - | 39.04 |
| A-old-2 | E3b | 523 | yes (6619) | 7 | 1.15 / 9.73 | 0.55 | 907.5 / 2.8 | 27.98 -> 36.32 | 34.24 (25) | 8.26 | - | 35.44 |
| A-new-3 | E1 | 153 | yes (1543) | 164 | 1.66 / 4.50 | 0.08 | 56.9 / 2.2 | 5.16 -> 10.05 | 42.31 (117) | 0.19 | 141 | 25.82 |
| A-new-3 | E2 | 335 | yes (9351) | 44 | 1.13 / 9.39 | 10.28 | 0.4 / 4.0 | 10.88 -> 21.25 | 42.41 (13) | 0.09 | 17 | 29.34 |
| A-new-3 | E3a | 513 | yes (20165) | 174 | 0.44 / 7.17 | 6.49 | 0.2 / 2.6 | 21.25 -> 28.24 | 34.35 (40) | 8.15 | 70 | 31.53 |
| A-new-3 | E3b | 524 | yes (7003) | 8 | 1.11 / 9.69 | 0.27 | 29.4 / 2.9 | 28.24 -> 36.72 | 34.35 (30) | 8.15 | 60 | 28.26 |

### Per event, Part B

| trial | event | at (s) | lossy (by) | since recon (s) | p-du before / after | p rise 30 s | next rescan after (s) / dur | nonCache before -> after | du min (at s) | below low | back at low (s) | evicted 120 s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| B-old-2 | E1 | 168 | yes (3337) | 178 | 1.79 / 4.48 | 0.48 | 0.6 / 2.4 | 5.16 -> 10.10 | 42.03 (68) | 0.47 | 75 | 32.52 |
| B-old-2 | E2 | 350 | yes (16182) | 87 | -0.16 / 9.84 | 10.23 | 0.1 / 4.0 | 10.90 -> 20.92 | 42.31 (28) | 0.19 | 29 | 31.97 |
| B-old-2 | E3a | 528 | yes (9613) | 174 | -0.14 / 7.00 | 7.22 | 0.6 / 2.6 | 20.92 -> 28.26 | 34.39 (25) | 8.11 | 73 | 32.89 |
| B-old-2 | E3b | 538 | yes (1693) | 7 | 0.74 / 12.65 | 0.00 | 49.4 / 3.2 | 28.26 -> 36.71 | 34.39 (15) | 8.11 | 63 | 32.31 |
| B-old-3 | E1 (forced) | 404 | no (0) | 414 | -0.17 / 0.04 | 0.16 | 872.4 / 2.2 | 5.16 -> 36.06 | 47.14 (50) | 0.00 | 0 | 32.31 |
| B-old-3 | E2 (forced) | 584 | no (0) | 595 | 0.11 / -0.27 | 0.05 | 691.8 / 2.2 | 5.16 -> 36.06 | 47.13 (59) | 0.00 | 0 | 31.54 |
| B-old-3 | E3a (forced) | 764 | no (0) | 774 | 0.12 / -0.34 | 0.02 | 512.2 / 2.2 | 5.16 -> 36.06 | 47.14 (83) | 0.00 | 0 | 33.55 |
| B-old-3 | E3b (forced) | 774 | no (0) | 784 | -0.34 / -0.24 | 0.17 | 502.1 / 2.2 | 5.16 -> 36.06 | 47.14 (73) | 0.00 | 0 | 32.79 |

### Per event, Part D

| trial | event | at (s) | lossy (by) | since recon (s) | p-du before / after | p rise 30 s | next rescan after (s) / dur | nonCache before -> after | du min (at s) | below low | back at low (s) | evicted 120 s |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| D-ctl-old | E1 | 299 | yes (14803) | 311 | -0.87 / -3.09 | 7.34 | 19.3 / 4.1 | 8.16 -> 11.40 | 67.84 (27) | 0.16 | 32 | 33.64 |
| D-ctl-old | E2 | 481 | yes (34093) | 158 | 0.17 / 0.59 | 0.15 | 260.4 / 15.6 | 11.40 -> 11.57 | 75.52 (12) | 0.00 | 0 | 31.33 |
| D-ctl-old | E3a | 659 | yes (63701) | 337 | 1.03 / 0.94 | 0.12 | 82.1 / 15.6 | 11.40 -> 11.57 | 65.01 (103) | 2.99 | 116 | 37.81 |
| D-ctl-old | E3b | 670 | yes (63701) | 347 | 0.45 / 0.98 | 0.31 | 72.0 / 15.6 | 11.40 -> 11.57 | 65.01 (93) | 2.99 | 106 | 35.02 |
| D-new-1 | E1 | 397 | yes (11561) | 408 | -1.45 / -2.63 | 12.96 | 4.3 / 9.2 | 8.16 -> 16.57 | 66.49 (18) | 1.51 | 26 | 40.79 |
| D-new-1 | E2 | 578 | yes (26381) | 168 | 1.28 / 0.82 | 15.88 | 0.8 / 5.8 | 16.57 -> 33.41 | 68.30 (39) | 0.00 | 0 | 31.03 |
| D-new-1 | E3a | 759 | yes (48632) | 174 | -0.38 / 10.90 | 12.70 | 0.2 / 5.7 | 33.41 -> 45.42 | 56.10 (17) | 11.90 | 61 | 35.78 |
| D-new-1 | E3b | 771 | yes (8251) | 6 | -8.72 / 13.06 | 7.22 | 31.4 / 5.9 | 45.42 -> 57.84 | 56.10 (5) | 11.90 | 49 | 28.84 |
| D-old-1 | E1 | 426 | yes (11083) | 437 | -1.29 / -2.51 | 14.88 | 4.0 / 15.7 | 8.16 -> 16.85 | 65.89 (53) | 2.11 | 62 | 42.94 |
| D-old-1 | E2 | 608 | yes (47085) | 162 | 2.49 / 15.56 | 14.66 | 0.1 / 5.6 | 16.85 -> 33.67 | 67.97 (14) | 0.03 | 16 | 29.13 |
| D-old-1 | E3a | 787 | yes (67230) | 174 | -0.46 / 10.84 | 13.01 | 0.0 / 5.9 | 33.67 -> 45.50 | 56.32 (16) | 11.68 | 57 | 36.48 |
| D-old-1 | E3b | 799 | yes (9545) | 6 | -8.79 / 12.74 | 7.26 | 30.0 / 6.2 | 45.50 -> 57.79 | 56.32 (4) | 11.68 | 45 | 29.22 |
| D-ctl-new | E1 | 316 | yes (8196) | 327 | -1.39 / -2.36 | 8.77 | 23.0 / 5.4 | 8.16 -> 11.45 | 67.16 (61) | 0.84 | 66 | 43.34 |
| D-ctl-new | E2 | 498 | yes (14967) | 153 | 1.12 / 0.74 | -0.12 | 273.0 / 3.9 | 11.45 -> 11.61 | 75.02 (101) | 0.00 | 0 | 31.74 |
| D-ctl-new | E3a | 675 | yes (50208) | 330 | 1.17 / 1.40 | 0.18 | 95.9 / 3.9 | 11.45 -> 11.61 | 67.95 (104) | 0.05 | 108 | 35.18 |
| D-ctl-new | E3b | 686 | yes (50208) | 341 | 0.97 / 0.89 | 0.31 | 85.1 / 3.9 | 11.45 -> 11.61 | 67.95 (93) | 0.05 | 98 | 40.00 |
| D-new-2 | E1 | 327 | yes (10707) | 338 | -0.76 / -2.94 | 15.01 | 5.2 / 15.2 | 8.16 -> 16.64 | 65.28 (23) | 2.72 | 37 | 42.61 |
| D-new-2 | E2 | 508 | yes (43291) | 161 | 2.43 / 2.05 | 14.65 | 0.9 / 5.3 | 16.64 -> 33.59 | 68.21 (21) | 0.00 | 0 | 30.14 |
| D-new-2 | E3a | 688 | yes (35817) | 173 | -0.62 / 10.67 | 12.77 | 0.2 / 5.6 | 33.59 -> 45.46 | 56.16 (16) | 11.84 | 62 | 33.92 |
| D-new-2 | E3b | 700 | yes (7027) | 6 | -8.08 / 12.96 | 5.31 | 34.1 / 6.1 | 45.46 -> 58.18 | 56.16 (4) | 11.84 | 50 | 26.47 |

### Rescans (fuse-manager.log: start time after read start, trigger filesystem / index, dropped)

| trial | rescans |
| --- | --- |
| A-old-1 | +332 s: 56.68 / 41.41 GB, 6632; +494 s: 48.25 / 40.42 GB, 89276 |
| A-new-1 | +245 s: 47.08 / 42.05 GB, 4214; +337 s: 57.02 / 44.37 GB, 29210; +515 s: 53.55 / 40.81 GB, 94922; +554 s: 42.54 / 26.60 GB, 180526; +1130 s: 45.89 / 40.78 GB, 246931; +1416 s: 45.33 / 40.18 GB, 316934 |
| A-ctl-new | +1105 s: 47.19 / 42.17 GB, 33224; +1415 s: 44.23 / 39.16 GB, 115022 |
| A-new-2 | +227 s: 47.22 / 42.16 GB, 4071; +302 s: 42.55 / 35.20 GB, 78807; +335 s: 48.52 / 38.22 GB, 89326; +513 s: 53.44 / 41.64 GB, 146088; +553 s: 42.54 / 26.58 GB, 231265; +1113 s: 46.00 / 40.95 GB, 295716; +1420 s: 43.01 / 38.01 GB, 387198 |
| A-old-2 | +333 s: 56.80 / 41.44 GB, 7788; +513 s: 54.13 / 41.26 GB, 62997; +1430 s: 47.63 / 22.93 GB, 243370 |
| A-new-3 | +210 s: 47.03 / 42.03 GB, 3985; +288 s: 42.54 / 30.53 GB, 126782; +335 s: 54.60 / 44.06 GB, 136570; +514 s: 53.26 / 45.23 GB, 156735; +553 s: 42.56 / 26.59 GB, 242323; +1082 s: 45.97 / 40.90 GB, 307600; +1249 s: 46.48 / 41.07 GB, 392657; +1295 s: 42.55 / 29.49 GB, 532791 |
| B-old-2 | +168 s: 50.25 / 45.01 GB, 3337; +259 s: 47.55 / 35.54 GB, 119530; +350 s: 57.42 / 46.12 GB, 135712; +528 s: 54.68 / 46.56 GB, 145325; +588 s: 47.71 / 35.71 GB, 181794 |
| B-old-3 | +1276 s: 78.96 / 47.31 GB, 1688 |
| D-ctl-old | +319 s: 82.83 / 74.01 GB, 52875; +742 s: 77.85 / 69.47 GB, 142254 |
| D-new-1 | +401 s: 86.95 / 75.53 GB, 28296; +579 s: 90.74 / 73.98 GB, 54677; +759 s: 88.02 / 71.89 GB, 103309; +802 s: 76.22 / 63.31 GB, 114692 |
| D-old-1 | +430 s: 87.12 / 75.69 GB, 28229; +608 s: 89.46 / 72.59 GB, 75314; +787 s: 87.99 / 70.37 GB, 142544; +829 s: 76.12 / 63.56 GB, 152089; +1191 s: 76.69 / 67.79 GB, 263521 |
| D-ctl-new | +339 s: 83.61 / 74.14 GB, 59174; +771 s: 78.75 / 69.03 GB, 166478; +1270 s: 74.85 / 66.77 GB, 256739 |
| D-new-2 | +332 s: 87.23 / 75.74 GB, 28922; +509 s: 89.43 / 72.76 GB, 72213; +688 s: 87.87 / 73.18 GB, 108030; +734 s: 76.17 / 63.20 GB, 119183; +1128 s: 75.14 / 64.91 GB, 253002 |
| G1 | +2936 s: 47.13 / 42.12 GB, 41279; +4651 s: 44.47 / 39.31 GB, 122800 |

### Accounting-writer publish gaps > 10 s (fast-metrics.csv)

| trial | queue | start (s) | length (s) | dropped increase | phase / event marker | next rescan start after gap end (s) |
| --- | --- | --- | --- | --- | --- | --- |
| A-old-1 | 256 | 387 | 22 | 61336 | E2 | 85.3 |
| A-new-1 | 256 | 525 | 29 | 76670 | E3a | 0.6 |
| A-new-2 | 256 | 280 | 22 | 62879 | E1 | 0.4 |
| A-new-2 | 256 | 523 | 29 | 74430 | E3a | 1.5 |
| A-old-2 | 256 | 523 | 29 | 78034 | E3b | 878.4 |
| A-new-3 | 256 | 255 | 31 | 85935 | E1 | 1.8 |
| A-new-3 | 256 | 524 | 29 | 77852 | E3b | 0.1 |
| A-new-3 | 256 | 1256 | 37 | 123347 | phase2 | 1.3 |
| B-old-2 | 8192 | 195 | 44 | 111224 | E1 | 20.7 |
| B-old-2 | 8192 | 538 | 15 | 32124 | E3a | 34.2 |
| B-old-3 | 8192 | 1327 | 11 | 28080 | phase2 | none |
| D-ctl-old | 8192 | 290 | 11 | 20576 | read | 17.7 |
| D-ctl-old | 8192 | 308 | 11 | 27638 | E1 | 0.2 |
| D-ctl-old | 8192 | 520 | 13 | 29261 | E2 | 208.7 |
| D-ctl-old | 8192 | 728 | 13 | 23427 | E3b | 0.8 |
| D-ctl-old | 8192 | 937 | 15 | 35841 | after-events | none |
| D-new-1 | 8192 | 389 | 11 | 23716 | read | 1.7 |
| D-old-1 | 8192 | 431 | 11 | 31963 | E1 | 166.3 |
| D-old-1 | 8192 | 739 | 15 | 36994 | E2 | 33.2 |
| D-old-1 | 8192 | 1004 | 15 | 43590 | after-events | 171.6 |
| D-old-1 | 8192 | 1170 | 11 | 31898 | phase2 | 9.6 |
| D-ctl-new | 8192 | 308 | 13 | 25655 | read | 18.1 |
| D-ctl-new | 8192 | 328 | 11 | 29032 | E1 | 0.5 |
| D-ctl-new | 8192 | 536 | 15 | 34380 | E2 | 219.8 |
| D-ctl-new | 8192 | 742 | 15 | 33503 | E3b | 14.2 |
| D-ctl-new | 8192 | 951 | 13 | 33517 | after-events | 306.0 |
| D-new-2 | 8192 | 319 | 13 | 28922 | read | -0.0 |
| D-new-2 | 8192 | 903 | 11 | 28461 | after-events | 214.0 |
| D-new-2 | 8192 | 1309 | 11 | 28810 | phase2 | none |

### Registry-outage check (after G1, `G1/outage.txt`; 120 s timeout per file, iptables DROP to the registry port inside the node)

| step | file | result | elapsed |
| --- | --- | --- | --- |
| blocked, last 5 | ballast-276 | no data within 120 s, killed by timeout (rc 124), no errno | 120 s |
| blocked, last 5 | ballast-277 | timeout (rc 124) | 120 s |
| blocked, last 5 | ballast-278 | timeout (rc 124) | 120 s |
| blocked, last 5 | ballast-279 | timeout (rc 124) | 120 s |
| blocked, last 5 | ballast-280 | OK, 536,870,912 bytes | 0.29 s |
| blocked, first 5 | ballast-1 | timeout (rc 124) | 120 s |
| blocked, first 5 | ballast-2 | OK, 536,870,912 bytes | 1.66 s |
| blocked, first 5 | ballast-3 | timeout (rc 124) | 120 s |
| blocked, first 5 | ballast-4 | timeout (rc 124) | 120 s |
| blocked, first 5 | ballast-5 | timeout (rc 124) | 120 s |
| unblocked | ballast-1 | OK, 536,870,912 bytes | 3.74 s |

### G1 (diagnostic; not compared with anything)

Phase 1 280/280 in 3609.8 s, phase 2 80/80 in 986.1 s, E1 forced, 2 rescans (21.0 s and 2.8 s), no writer gap longer
than 10 s. strace (4,299,363 lines; the full 176 MB trace is not published for size, its per-second summary is `g1-strace-per-second.csv`, made by `86-v12-strace-summary.py`): 3,536,165 unlinkat, 450,936 fdatasync, 8 fsync; the longest
traced call 0.035 s; none >= 0.1 s (`g1-strace-slow.txt` empty). `g1-iostat.txt` and `g1-pidstat.txt.gz` cover the read.


### Reading the tables

- "dropped" at end of phase 1 is from `metrics-after-phase1.txt`; the end value from `metrics-after.txt`.
- "longest du < low-1 GB after E3b" runs from E3b to the end of phase 1 (A: low 42.5 GB, D: low 68 GB).
- Writer gap: the 2 s sample of pressure, index bytes and eviction count is unchanged for more than 10 s while a
  read or the event schedule is in progress; "next rescan start after gap end" is the time from the end of the
  gap to the next rescan-start line (negative = the rescan line falls within the last sample interval).
- `df_cache_used` maximum for P9: D-ctl-old 85.46 GB, D-ctl-new 84.85 GB, against budget + non-cache at load
  + 5 GB = 80 + 8.16 + 5 = 93.16 GB.

## 2. Verdict against P1 to P11

| # | prediction | outcome |
| --- | --- | --- |
| P1 | zero read errors in every trial, both phases | **CONFIRMED** - every trial 280/280 in phase 1 and 80/80 in phase 2, errno none; G1 (diagnostic) also 280/280 and 80/80. The registry-outage check is not a read in this sense and is reported in §1 |
| P2 | A-old: an event inside the rate limit takes du > 5 GB below low, and in at least one trial du stays > 1 GB below low for > 120 s | **CONFIRMED in both trials.** A-old-1: a drift rescan at +494 s put E3a (16 s) and E3b (27 s) inside the rate limit; du min 31.53 GB (10.97 under low); 584 s more than 1 GB under low, to the end of phase 1; no rescan until the end of the read. A-old-2: E3b 7 s after a reconciliation; du min 34.24 GB (8.26 under); 557 s under, to the end of phase 1; next rescan 907.5 s after E3b, in phase 2. |
| P3 | A-new: after E3b a rescan starts <= 45 s after the previous reconciliation; du back at low within 120 s; no interval > 120 s more than 1 GB below low | **CONFIRMED in all three.** Rescan start 36.3, 37.3, 37.0 s after the previous reconciliation; du back at low 61.0, 61.5, 59.6 s after E3b; longest interval under low-1 GB 56.4, 56.3, 57.3 s. |
| P4 | A-new: initial drop after E3b not changed, du min > 5 GB below low | **CONFIRMED.** du min in the 120 s after E3b 34.42, 34.48, 34.35 GB (8.08, 8.02, 8.15 under low), against A-old 31.53 and 34.24. |
| P5 | A-ctl-new: no read error; rescans reported against VIII CQ1 (0); NEW rescans at least once; elapsed within 5% of the A mean | **CONFIRMED.** 280/280 and 80/80; 2 rescans (+1105 s, at the end of phase 1, and +1415 s, in phase 2), both drift-triggered (filesystem - index 5.02 and 5.07 GB above a 5 GB band), against 0 in VIII CQ1; 157,950 drops (CQ1: 90,545). Elapsed 1099.4 s against the A-old/A-new mean 1091.7 s (+0.7%). |
| P6 | part B: no drop, E1 forced, pressure - du < 1 GB at every event, no rescan, in both trials | **FALSIFIED.** B-old-2: 214,039 drops in phase 1 starting at +164 s (when the cache first reached the budget, `fast-metrics.csv`), E1 on its condition at 168 s, 5 rescans in phase 1, pressure rise 10.23 GB at E2 and 7.22 GB at E3a, and the OLD defect was absent (rescan 49 s after E3b, du back at low 63 s). B-old-3: phase 1 as VIII S1 (0 drops, E1 forced at 404 s, pressure - du within 0.34 GB, no rescan); phase 2 dropped 44,640 updates and one rescan ran at +1276 s (nonCacheBytes 5.16 -> 36.06 GB, the 29 GB filler plus 1.9). Reported as a deviation from VIII S1, not explained. |
| P7 | part D: the index drops at queue 8192 once the cache holds more than about 60 GB; if no D trial is lossy when E1 is due, falsified | **CONFIRMED for part D; the threshold form is not supported.** All five D trials were lossy when E1 fired on its condition (du >= 68 GB, drops 8,196 to 14,803 since the last reconciliation); none was forced. But B-old-2 dropped from 47 GB, so "more than about 60 GB" is not a threshold. |
| P8 | part D, lossy: D-old-1 shows the charge (E2 pressure rise ~16 GB within 1 GB), and after E3b either a rescan corrects it or du stays > 1 GB below low; D-new back at low within 120 s of E3b; D-ctl no pressure change > 1 GB at any event | **PARTLY FALSIFIED.** D-new-1, D-new-2: back at low 49.2 and 50.2 s after E3b (confirmed). D-old-1: E2 rise 14.66 GB (1.34 GB outside the tolerance); after E3b a rescan started 30.0 s later (filesystem 76.12 GB, just above high 76.0) and du was back at low in 45.3 s, i.e. the defect did not occur at this geometry (branch "a rescan corrects it"). D-ctl-old and D-ctl-new: pressure rose 7.34 and 8.77 GB within 30 s of E1 (filler on /data; drift rescans 19.3 and 23.0 s after E1 with trigger gaps 8.82 and 9.47 GB); all later events <= 0.31 GB. The D-ctl clause is falsified at E1. |
| P9 | D-ctl: df of the cache partition never above budget + non-cache at load + 5 GB; zero errors; rescans reported for OLD and NEW | **CONFIRMED.** df maximum 85.46 (OLD) and 84.85 GB (NEW) <= 93.16 GB; no errors; rescans OLD 2, NEW 3. |
| P10 | phase-2 egress higher in trials that ended phase 1 more than 1 GB below low than in same-part trials that did not | **NOT OBSERVED.** Part A: A-old-1 (ended 32.20 GB) 43.24 GB and A-old-2 (39.53 GB) 44.78 GB, against 43.11 to 44.50 GB for the four A trials that ended at or above low-1 GB. Parts B and D: no trial ended phase 1 under low-1 GB. |
| P11 | writer pauses reported for every queue-256 trial; G1 attributes each pause > 10 s to a system call or device state, or the cause is still not established | **NOT ESTABLISHED.** Gaps per queue-256 trial (`fast-metrics.csv`): A-old-1 1 (22 s), A-new-1 1 (29 s), A-new-2 2 (22, 29 s), A-old-2 1 (29 s), A-new-3 3 (31, 29, 37 s), A-ctl-new 0, G1 0; at queue 8192 there were 21 more, 11 to 44 s, in B-old-2, B-old-3 and every D trial. Each gap carries a drop-counter increase of 20,576 to 123,347. 11 of the 29 gaps end within 2 s of a rescan start (A-new-1/2/3 at +553 to +554 s, D-ctl-old twice, D-ctl-new, D-new-1, D-new-2 once each, A-new-2 once more and A-new-3 twice more), the other 18 do not. G1 ran the A-ctl-new configuration, which had no gap in its own trial, and had none either; strace recorded 3,536,165 unlinkat, 450,936 fdatasync and 8 fsync calls, the longest 0.035 s (`g1-strace-per-second.csv`, `g1-strace-slow.txt` empty at the 0.1 s threshold). No trace shows the cause; no hypothesis is promoted. |

## 3. Interpretation

**The fix.** On the shared partition with a lossy index, OLD left the cache under its low watermark for the rest of
the read in both A-old trials (557 and 584 s, du at the end of phase 1 39.53 and 32.20 GB), and NEW brought it back in
60 to 61 s in all three A-new trials. NEW's recovery rescan started 36 to 37 s after the previous reconciliation, which is
the 30 s rate limit plus the time to the next eviction cycle. The depth of the first drop is unchanged (8.0 to 8.2 GB
under low in A-new, 8.3 and 11.0 GB in A-old): the change shortens the time, not the depth. This is what the code
change predicts and the unit test in the commit encodes.

**What the fix costs.** NEW rescans more: 6 to 8 rescans per A-new trial against 2 to 3 per A-old trial, 2 in
A-ctl-new (dedicated partition, lossy; VIII CQ1 on OLD had 0), 3 in D-ctl-new against 2 in D-ctl-old. Each rescan
took 2.1 to 4.0 s at 50 GB and 3.6 to 15.7 s at 80 GB (`fuse-manager.log`). No elapsed cost is visible: A-new mean
1089.4 s against A-old mean 1095.2 s, A-ctl-new 1099.4 s (+0.7% against the A mean), D-ctl-new 1055.6 s against
D-ctl-old 1068.6 s. No read error anywhere.

**At the paper's budget the defect did not show for OLD either.** In part D the index became lossy by itself at queue
8192 (all five trials), the charge appeared (E2 pressure rises 14.65 to 15.88 GB for 16 GB), and after E3b both D-new
trials and D-old-1 were back at low in 45 to 50 s. In D-old-1 the filesystem reading at the rate-limit expiry was
76.12 GB, just above high (76.0), so OLD's condition still held; with two 12 GB events 10 s apart, eviction could not
work the charge off inside 30 s. Whether OLD's defect appears at 80 GB depends on how much charge is left at the end
of the rate-limit window; this campaign shows one D-old trial where it did not.

**Re-read cost could not be measured as planned.** Phase 2 re-read 43 GB and the registry served 41 to 45 GB for it in
almost every trial, whatever the cache held at the end of phase 1. Between the phases, with no read running, the cache
still evicted 17.8 to 19.5 GB and the registry served 7.3 to 8.9 GB in 30 s (A-new-1, A-old-1, B-old-3: `fast-metrics.csv`,
access log), and during phase 2 the cache evicted 79.6 to 85.8 GB for a 43 GB read. Hypothesis, not shown by a log line that
names it: the snapshotter keeps fetching whole layers in the background after the read, and that traffic displaces the
re-read set; the smoke reads show the same pattern (5.4 GB read, 35 to 38 GB served). Under that churn the phase-2
egress does not depend on phase-1 under-occupancy (P10 not observed). D-old-1 and D-new-2 served only 27 to 28 GB in
phase 2; why is not determined.

**Part B did not replicate.** VIII S1 and B-old-3's phase 1 show no drop at queue 8192 and 50 GB; B-old-2, same binary,
same configuration, same session, dropped from the moment the cache first reached its budget (+164 s) and behaved like
a lossy trial. In B-old-2 OLD also corrected E3b in 49 s, because a drift rescan had just run. The trigger for
lossiness at queue 8192 is therefore not the cache size alone (P7's 60 GB threshold is contradicted by B-old-2 at 47 GB);
it is not determined.

**Outage.** With the registry blocked from the node, a read of a file whose chunks were all cached returned at once
(ballast-280 0.29 s, ballast-2 1.66 s); every other file read did not fail with an I/O error within 120 s but hung until
the 120 s timeout killed it (8 of 10 files, rc 124, no errno). After the block was removed, ballast-1 read in 3.7 s.
The code expectation was an I/O error; what was observed is a stall of at least 120 s per file.

## 4. Live fixes and deviations

| id | class | what |
| --- | --- | --- |
| D1 | order | None. All 14 trials and the outage check ran in the pre-registered order; the cap did not cut anything. |
| D2 | smoke | Two short reads (10 files): OLD on /cache-part and NEW on /cache-part-160, so the smoke also exercised the cache-root switch with the image present. Before the image existed, two rig checks (`rig-check-100`, `rig-check-160`: preamble only, no read) tested the switch in both directions and the binary assertion. Not trials. |
| D3 | G1 | `strace --seccomp-bpf` was requested to limit perturbation; strace reports it is not available when attaching with `-p`, so G1 ran under full ptrace (phase 1 3609.8 s, about 3.3x a normal trial). Traced calls are exactly the pre-registered set. G1's E1 was forced at 400 s (no drop by then under strace): `FLAG-E1-FORCED.txt`. G1 included phase 2 (configuration of A-ctl-new). |
| D4 | G1 | Goroutine dumps: not available. The grpc process has a `debug_address` option, not set in the shipped configuration; the accounting writer runs in the fuse manager, which has no debug endpoint. Recorded in `g1-meta.txt`. |
| D5 | outage | Run inside G1's node script after its bundle was collected and before teardown (pod present, no read running), with `iptables` in the kind node's OUTPUT chain. |
| D6 | procedure | The trial, analysis and driver scripts were finished and checked (bash -n, shellcheck clean) while the image was being built, after the instances were launched; the pre-registration and the fork branch were pushed before launch. |
| L1 | harness | `hard_reset` got a hook between stop and start (binary install, cache-root switch). The cache root inside the node is a host directory bound with HostToContainer propagation, switched by bind mount; the snapshotter's own state is copied, never the cache, index or filler (`root-switch.txt`). |
| L2 | harness | A-old-2's `log-counts.txt` reads 3 rescans started / 2 completed: it was taken during the third rescan (04:42:25Z, in the tail after phase 2). The bundle's `fuse-manager.log` has all three completions; the analysis reads that file. |
| L3 | method | Phase egress windows (access log by time): phase 1 = trial window start (includes pod deploy) to phase-1 end + 10 s; "between phases"; phase 2 = phase-2 start to end + 10 s; "after phase 2" to the end of the window. NIC bytes per phase from a 1 s registry NIC sampler (`nic.csv`). |

## 5. Gaps

- **Cause of the writer pauses** not established (P11); G1 did not reproduce a pause.
- **Re-read cost of over-eviction** not measurable with this phase 2: background churn dominates (§3).
- **Why B-old-2 became lossy** at queue 8192 and 50 GB while B-old-3 (phase 1) and VIII S1 did not.
- **Part D for OLD** has one shared trial; the absence of the defect there rests on N = 1.
- **The outage behaviour** (stall rather than I/O error) was observed once, on NEW, with one cache state.
- **Phase-2 egress of 27 to 28 GB** in D-old-1 and D-new-2 against 39 to 42 GB in the other D trials is not explained.
- `du` is apparent size (`du -sb`), as in every earlier campaign.

## 6. Cost, time, teardown

| item | |
| --- | --- |
| instances | 2 x `i4i.2xlarge` on-demand @ $0.686/h, launched 01:01:39Z / 01:01:40Z, terminate issued 09:42:02Z, terminated by 09:42:49Z: 8 h 41 m each, 17.37 instance-hours, **$11.92** |
| EBS | two 30 GB gp3 roots for 8.7 h, about $0.06; no data volume, no snapshot |
| data transfer | private, one AZ, not billed |
| **total** | **about $11.98** |

| phase | wall clock (from TIMELINE.txt) |
| --- | --- |
| launch, host setup, node bootstrap with both builds | 0 h 05 m |
| rig checks of the cache-root switch (parallel to the image build) | 0 h 12 m |
| 140g image build and eStargz conversion | 1 h 26 m |
| smoke (two short reads) | 0 h 05 m |
| 13 trials of parts A, B, D | 5 h 30 m (24 to 26 m each) |
| G1 + outage check | 1 h 37 m |
| teardown and verify | 0 h 01 m |
| **session** | **8 h 41 m** from first instance launch (cap 9 h 30 m; nothing cut) |

**Teardown, verified** (`TEARDOWN-VERIFY.txt`, from `99-aws-lifecycle.sh down`):

```
non-terminated instance count = 0
volume count = 0
snapshot count = 0
fast snapshot restores: none
image count = 0
```
