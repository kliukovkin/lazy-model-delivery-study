# v13 campaign X - published model weights read by the safetensors loader - RUN REPORT

## First screen: confirmed, falsified, not exercised

- **Falsified: P1.** On upstream v0.18.2 with an empty 97.8 GB cache partition (X-up-free), 13 of 17 shards loaded and
  shards 14 to 17 did not: the loader pass died with SIGBUS (an I/O error on an mmapped page) and the digest pass got
  `OSError errno=5 EIO`. The partition had no space left from +884 s; the first failing shard started at +914 s; upstream's
  cache held 93.95 GB at its peak (httpcache 41.40 GB + fscache 52.56 GB) for 65.5 GB of weights, and the manager logged 12
  "no space left" lines. The pre-registration's premise for P1 (upstream loads the weights "when the disk has room") does
  not hold on this partition, and **by its own rule nothing below P1 is interpreted**. The results of P2 to P8 are reported
  as observations under that caveat.
- **Observed (P2):** upstream at 90% pre-fill loaded 1 of 17 shards; 32 read errors (EIO in both passes, SIGBUS in four
  loader passes).
- **Observed (P3, P4, P5, P7, P8):** OLD at 90% pre-fill and budget 80 GB, OLD twice and NEW once at budget 50 GB below the
  65.5 GB of weights: 17 of 17 shards loaded in all four trials, no read error, every sha256 equal to the Hub's, tensors and
  bytes equal to the header totals in every loaded shard; the cache stayed within 0.32 GB above its high watermark and df
  within its limit in the budgeted trials; the full partition was hit in X-old-full (202 writes skipped, 230 ENOSPC
  reclaims).
- **Not exercised:** the P5 case "chunks evicted and fetched again between the loader pass and the digest pass" was not
  shown to occur: the digest pass took 3.7 s per shard on average, consistent with reading from cache, and no log line
  identifies a refetch between the passes. No B50 trial became lossy (0 drops, 0 rescans), so P7 compares OLD and NEW on a
  path where their difference (the rescan condition) is never reached.
- **Not preserved:** the registry's build record (`BUILD-RECORD-GAP.txt`).

---

**Model.** Qwen/Qwen2.5-32B-Instruct @ `5ede1c97bbab6ce5cda5812749b4c0bdf79b18dd` (Apache-2.0, not gated, anonymous): 17
safetensors shards, 65,527,841,856 bytes; 6 json files, 9,879,936 bytes (`PRE-REGISTRATION-v13.md`, "Files").
**Image.** eStargz, 4 layers (file-name order, at most 20 GB per layer), built with the synthetic image's tool and options;
`qwen2.5-32b-instruct:estargz-5ede1c97bbab` = `sha256:9938a4f8d925cd34896e4feb52dae54edfdc878f0329bf8d2fb56ee7ced739b5`
(`IMAGES.txt`). **Loader image** `v13-loader:1` = `sha256:8a8b597ec25dd27fb83cd2994a1a330dbc937857047edac95a8801f842eb56d8`:
python 3.12.16, torch 2.5.1+cpu, safetensors 0.4.5, numpy 2.1.3 (every trial's `loader.jsonl`, kind `versions`).
**Systems under test** (sha256 of both running daemons asserted before every trial, `binary-assert.txt`):

| binary | source | containerd-stargz-grpc sha256 | stargz-fuse-manager sha256 |
| --- | --- | --- | --- |
| UP | release v0.18.2 tarball (`515a3c3a...e50a9`) | `c04029ae5be9c9fad84e5312848d8df876247989d0a93e6a21e9d463945912e2` | `d6ae9229363f069403d98a06cea700ca03ebc34030973bb8db4b07603e5ba7dd` |
| OLD | c2-eviction @ 6e87e34e | `66133ce00308e6e7b5a6f07598d91d34294d88bdedf2a06ec293faee8613bd3e` | `e9f8efdfc8e1e8e061fb6bf04b648b54c415c4d3c919c09f62571ac4aee05256` |
| NEW | c2-eviction-r1 @ db9d2812 | `92c6b17c5717637a807fb186a802af412e895378bcc5dc747c05d8fa944cc3ed` | `e3e690f7c11894bf80e9c725cb3a67947500e5aaddbb4b2fda9e3b14896dcfc8` |

(UP and OLD/NEW hashes from `binary-assert.txt`; the OLD/NEW builds are byte-identical to campaign IX's.)

**Rig.** As campaign IX: 2x i4i.2xlarge, cache partition `/cache-part` 97.8 GB (df), kubelet eviction asserted disabled
before and after every trial, cache wiped and daemons restarted before every trial. UP ran campaign II's vanilla
configuration (no `[cache_accounting]` stanza, `config.toml` per trial); OLD/NEW the shipped configuration with
queue_size 8192 and the trial's budget. Background fetch at its default (enabled) everywhere.
**Pre-registration:** `8db77a72e0a5cf143f413dfb196ff1218e97f984` (2026-12-06T16:41:05Z); **amendment 1** (loader on
`framework="pt"`): `ec23fd95a13cfb6660652ff9f840b4ab235fcad3` (2026-12-06T17:22:13Z); first instance launched
17:25:51Z (`PREREG-COMMIT.txt`, `SESSION-START.txt`).

All numbers come from `results/v13/V13-RESULT.txt` / `V13-RESULT.json` (`93-v13-analyse.py`); the tables are rendered from
that JSON by `94-v13-report-tables.py`.

## 1. Facts

### Trials

| trial | binary (sha256 asserted) | pre-fill | budget | shards loaded | read errors | digest matches | tensors and bytes = header (loaded shards) | load s | du max GB | du above high, max GB | df max GB | df limit GB | evictions | evicted GB | writes skipped | ENOSPC reclaims | dropped | rescans | fetch errors | egress access log GB | egress NIC GB | flags |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| X-up-free | UP (ok) | 0% | none (upstream) | 13/17 | 8 | 13/17 | yes | 937.1 | 93.95 | - | 97.81 | - | - | - | - | 0 | - | 0 | -  | 45.686 | 47.746 | - |
| X-up-full | UP (ok) | 90% | none (upstream) | 1/17 | 32 | 1/17 | yes | 138.1 | 15.07 | - | 97.81 | - | - | - | - | 0 | - | 0 | -  | 7.209 | 7.453 | - |
| X-old-full | OLD (ok) | 90% | 80 GB | 17/17 | 0 | 17/17 | yes | 1251.3 | 15.09 | - | 97.81 | 91.09 | 942025 | 105.37 | 202 | 230 | 0 | 0 | 2 {"none": 2.0} | 57.091 | 59.756 | - |
| X-old-b50-1 | OLD (ok) | 0% | 50 GB | 17/17 | 0 | 17/17 | yes | 1190.8 | 47.78 | 0.28 | 50.82 | 61.09 | 879581 | 83.99 | - | 0 | 0 | 0 | 4 {"none": 4.0} | 67.332 | 70.471 | - |
| X-old-b50-2 | OLD (ok) | 0% | 50 GB | 17/17 | 0 | 17/17 | yes | 1185.2 | 47.80 | 0.30 | 50.76 | 61.09 | 767902 | 84.30 | - | 0 | 0 | 0 | 4 {"none": 4.0} | 69.492 | 72.473 | - |
| X-new-b50 | NEW (ok) | 0% | 50 GB | 17/17 | 0 | 17/17 | yes | 1194.6 | 47.82 | 0.32 | 50.55 | 61.09 | 859911 | 84.59 | - | 0 | 0 | 0 | 2 {"none": 2.0} | 88.364 | 92.175 | - |

### Read errors (loader.jsonl)

| trial | shard | pass | error |
| --- | --- | --- | --- |
| X-up-free | model-00014-of-00017.safetensors | loader | exit -7 SIGBUS |
| X-up-free | model-00014-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-free | model-00015-of-00017.safetensors | loader | exit -7 SIGBUS |
| X-up-free | model-00015-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-free | model-00016-of-00017.safetensors | loader | exit -7 SIGBUS |
| X-up-free | model-00016-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-free | model-00017-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-free | model-00017-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00002-of-00017.safetensors | loader | exit -7 SIGBUS |
| X-up-full | model-00002-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00003-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00003-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00004-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00004-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00005-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00005-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00006-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00006-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00007-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00007-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00008-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00008-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00009-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00009-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00010-of-00017.safetensors | loader | exit -7 SIGBUS |
| X-up-full | model-00010-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00011-of-00017.safetensors | loader | exit -7 SIGBUS |
| X-up-full | model-00011-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00012-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00012-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00013-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00013-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00014-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00014-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00015-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00015-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00016-of-00017.safetensors | loader | exit -7 SIGBUS |
| X-up-full | model-00016-of-00017.safetensors | digest | OSError errno=5 EIO |
| X-up-full | model-00017-of-00017.safetensors | header | OSError errno=5 EIO |
| X-up-full | model-00017-of-00017.safetensors | digest | OSError errno=5 EIO |

### Per shard (loader.jsonl): tensors read / in header, loader pass s, digest pass s, loaded

| shard | X-up-free | X-up-full | X-old-full | X-old-b50-1 | X-old-b50-2 | X-new-b50 |
| --- | --- | --- | --- | --- | --- | --- |
| 00001-of-00017 | 35/35, 61 s, 4 s, loaded | 35/35, 62 s, 4 s, loaded | 35/35, 67 s, 4 s, loaded | 35/35, 61 s, 4 s, loaded | 35/35, 67 s, 4 s, loaded | 35/35, 61 s, 4 s, loaded |
| 00002-of-00017 | 48/48, 68 s, 4 s, loaded | 32/48, 62 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 48/48, 70 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00003-of-00017 | 48/48, 66 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 69 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00004-of-00017 | 48/48, 67 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 60 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00005-of-00017 | 48/48, 67 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00006-of-00017 | 48/48, 67 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 56 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00007-of-00017 | 48/48, 60 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 64 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00008-of-00017 | 48/48, 67 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 69 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00009-of-00017 | 48/48, 68 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 69 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00010-of-00017 | 48/48, 68 s, 4 s, loaded | 1/48, 2 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00011-of-00017 | 48/48, 67 s, 4 s, loaded | 1/48, 2 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 65 s, 4 s, loaded | 48/48, 64 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00012-of-00017 | 48/48, 68 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00013-of-00017 | 48/48, 69 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00014-of-00017 | 3/48, 17 s, EIO, **not loaded** | 0/None, 0 s, EIO, **not loaded** | 48/48, 72 s, 4 s, loaded | 48/48, 69 s, 4 s, loaded | 48/48, 69 s, 4 s, loaded | 48/48, 69 s, 4 s, loaded |
| 00015-of-00017 | 1/48, 2 s, EIO, **not loaded** | 0/None, 0 s, EIO, **not loaded** | 48/48, 72 s, 4 s, loaded | 48/48, 69 s, 4 s, loaded | 48/48, 69 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00016-of-00017 | 1/48, 2 s, EIO, **not loaded** | 1/48, 2 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00017-of-00017 | 0/None, 0 s, EIO, **not loaded** | 0/None, 0 s, EIO, **not loaded** | 16/16, 57 s, 3 s, loaded | 16/16, 54 s, 3 s, loaded | 16/16, 54 s, 3 s, loaded | 16/16, 54 s, 3 s, loaded |


### Notes on the tables

- "writes skipped" `-`: the counter series was never exported in that trial (a Prometheus CounterVec is absent until first
  incremented), i.e. 0. UP exports no accounting series at all.
- "du above high" is the largest excess of du (httpcache + fscache, `du -sb`) over the high watermark in any 15 s sample after
  du first reached it; budgeted trials only. "df limit" = budget + non-cache at load (first reconciliation line) + 5 GB.
- X-new-b50's registry window was cut by hand 3.6 min after the trial ended (§4, D4); clipped at the normal cut time
  (20:25:06Z) its egress is 70.990 GB by access log and 73.838 GB by NIC; the 17.4 GB served afterwards, with no read
  running, are in the full-window figure above.
- Pre-fill before the pod (`meta.txt`, `df_cache_before_pod`): X-up-full 84,153,303,040 B used of 92,811,624,448
  (used + avail) = 90.67%; X-old-full 84,230,180,864 of 92,811,624,448 = 90.75%.
- X-up-free in detail: df avail first 0 at +884 s (`sampler.csv`); shard 14 started at +914 s and read 3 of 48 tensors
  before SIGBUS; shards 15, 16 read 1 tensor each; shard 17's header read returned EIO. 12 "no space left" lines in
  `fuse-manager.log`.
- Elapsed (P6): load time X-up-free 937.1 s (13 shards loaded, 4 failed fast); X-old-b50-1 1190.8 s, X-old-b50-2 1185.2 s,
  X-new-b50 1194.6 s: ratios to X-up-free 1.271, 1.265, 1.275. Over shards 1 to 13 only (loaded in every one of these
  trials; loader + digest time): X-up-free 912.1 s, X-old-b50-1 913.2 s (1.001), X-old-b50-2 907.8 s (0.995), X-new-b50
  918.1 s (1.007); X-old-full 963.2 s (1.056).
- Digest pass: 62 to 63 s for all 17 shards in X-old-full and the three b50 trials (3.7 s per shard on average); loader pass 1120 to 1186 s.

## 2. Verdict against P1 to P8

| # | prediction | outcome |
| --- | --- | --- |
| P1 | X-up-free: every shard loads; if not, nothing below is interpreted | **FALSIFIED.** 13/17 loaded; shards 14 to 17 failed (SIGBUS in the loader pass, EIO errno 5 in the digest pass) after the cache partition filled (df avail 0 from +884 s; du peak 93.95 GB). By the pre-registration's rule, P2 to P8 are not interpreted; their observations follow. |
| P2 | X-up-full: at least one shard does not load (errno recorded) | **OBSERVED as predicted (not interpreted, P1).** 1/17 loaded; 32 read errors: EIO errno 5 in 16 digest passes and 12 header reads, SIGBUS in 4 loader passes. |
| P3 | X-old-full: every shard loads, no read error, writes skipped > 0 or ENOSPC reclaims > 0 | **OBSERVED as predicted (not interpreted, P1).** 17/17, 0 read errors, 17/17 digests; writes skipped 202, ENOSPC reclaims 230, df at 97.81 GB (full). |
| P4 | b50 trials: every shard loads, no read error; du never > high + 1 GB after first reaching it; df <= budget + non-cache + 5 GB; evictions > 0 | **OBSERVED as predicted in all three (not interpreted, P1).** 17/17, 0 errors; du above high at most 0.28, 0.30, 0.32 GB; df max 50.82, 50.76, 50.55 GB against 61.09 GB; evictions 879,581, 767,902, 859,911. |
| P5 | every sha256 through the snapshotter equals the Hub's, including shards refetched between the passes | **OBSERVED: no mismatch** in any digest computed (17/17 in four trials, 13/17 and 1/17 where the others failed with EIO). **The refetch-between-passes case was not shown to occur** (digest pass about 3.7 s per shard). |
| P6 | b50 completion time against X-up-free as a ratio | **REPORTED, not interpreted (P1).** 1.271 and 1.265 on total load time (X-up-free's total excludes the work of its 4 failed shards); 1.001 and 0.995 over shards 1 to 13. |
| P7 | X-new-b50 as X-old-b50 on P4, P5; rescans reported | **OBSERVED the same (not interpreted, P1).** 17/17, 0 errors, du above high 0.32 GB, df 50.55 GB; rescans 0 in all three b50 trials, drops 0: the index was never lossy, so the condition that differs between OLD and NEW was never evaluated true. |
| P8 | tensors and bytes equal the header totals for every shard that loads | **OBSERVED: yes** for every loaded shard in every trial (`p8_ok`). |

## 3. Interpretation

Under the pre-registration's own rule the campaign answers P1 and nothing else: **upstream did not load these weights on
this partition even without pre-fill.** The cause is in the logs: with background fetch enabled, upstream kept 93.95 GB in
its two cache tiers (httpcache 41.40 GB, fscache 52.56 GB at the peak) for 65.5 GB of weights, the 97.8 GB partition ran out
at +884 s, and from then on reads failed with EIO (digest pass) or killed the reader with SIGBUS (loader pass through mmap).
That is the failure class campaign II documented, reached here without any pre-fill, because the unbounded cache held 93.95 GB
when 51 GB of shards had been read in full, and this image is two thirds of the partition. The pre-registration assumed the opposite and
used X-up-free as the precondition for everything else; that assumption was wrong, and the design, not the image or the
loader, is what P1 falsifies: 13 shards loaded with digests equal to the Hub's before the partition filled.

Reported as observations, without the interpretation the pre-registration withholds: the same image, with the same
loader, loaded completely with OLD on a 90% full partition and with OLD and NEW under a 50 GB budget, with zero read
errors, every digest equal to the Hub's, and the cache bounded within 0.32 GB of its high watermark. Over the 13 shards that
upstream did load, the bounded cache took 0.995 to 1.007 of upstream's time. The b50 trials were never lossy, so they do not
distinguish OLD from NEW.

Unexplained from the logs: why X-new-b50 served 17.4 GB from the registry in the 3.6 min after its read ended (background
fetch is the hypothesis, not shown); why upstream's fscache tier held 52.56 GB when 51 GB of shards had been requested.

## 4. Deviations and live fixes

| id | class | what |
| --- | --- | --- |
| D1 | **amendment** | Amendment 1 (`PRE-REGISTRATION-v13-AMENDMENT-1.md`, `ec23fd9`, published before launch): the loader opens shards with `framework="pt", device="cpu"` instead of `"numpy"`, because numpy cannot represent BF16 and every tensor of the revision is BF16 (`LOADER-BLOCKER.txt`). The loader was tested locally with the pinned versions on BF16 and F32 tensors before the rig (`loader/local-test/`). |
| D2 | implementation | The loader runs steps 1 and 2 of each shard in a child process, so that an I/O error on an mmapped page (SIGBUS) ends that shard, not the loader; the signal is recorded per shard. Step 3 runs in the loader with read(). Tested locally (`loader-local-sigbus-test.jsonl`). |
| D3 | pre-fill | The filler was sized for df Use% = 90.0%; Use% before the pod was 90.67% (X-up-full) and 90.75% (X-old-full). |
| D4 | procedure | X-new-b50's node side finished normally (20:24:51Z, bundle collected on the node); the workstation then lost its network briefly (EC2 API read timeout), so the registry window cut, the access-log slice and the bundle fetch were done by hand at 20:28:42Z (`TIMELINE.txt`). Its egress is reported for the full window and clipped at the normal cut time. |
| D5 | teardown | The driver's teardown at 20:25:16Z failed on the same EC2 API timeout (`TEARDOWN-VERIFY-FAILED-ATTEMPT.txt`), and the cap watcher had been stopped with the tmux session at 20:28:17Z. Teardown was run by hand at 20:28:58Z and verified (`TEARDOWN-VERIFY.txt`). The instances ran about 4 minutes longer than they would have. |
| D6 | record | The registry's build record was not copied off before teardown (`BUILD-RECORD-GAP.txt`). |
| D7 | scope | "the json files" was read as all six `*.json` files of the revision; merges.txt, LICENSE and README.md are not in the image. |
| D8 | analysis | Trials ran in the pre-registered order, none was cut, none flagged. |

## 5. Gaps

- The precondition (P1) failed, so the pre-registered interpretation of P2 to P8 is unavailable; a rerun that keeps the
  premise needs upstream on a partition large enough for its unbounded cache, which needs a new pre-registration.
- The refetch-between-passes case of P5 was not exercised.
- No trial was lossy; OLD against NEW on real weights is untested where they differ.
- The build record (download log, per-file verification, Dockerfile, layer list, manifest) is lost (D6); content
  integrity rests on the loader's digests.

## 6. Cost, time, teardown

| item | |
| --- | --- |
| instances | 2 x `i4i.2xlarge` on-demand @ $0.686/h, launched 17:25:51Z / 17:25:53Z, terminated 20:28:58Z to 20:29:45Z: 3 h 04 m each, 6.13 instance-hours, **$4.21** |
| EBS | two 30 GB gp3 roots for 3.1 h, about $0.02 |
| data transfer | Hub download inbound (not billed); registry to node private, one AZ |
| **total** | **about $4.23** |

| phase | wall clock (`TIMELINE.txt`) |
| --- | --- |
| launch, host setup, node bootstrap | 0 h 04 m |
| download (about 1 min), verification, image build and eStargz conversion, loader image | 1 h 07 m |
| smoke (one shard, OLD) | 0 h 03 m |
| six trials | 1 h 47 m |
| recovery and teardown | 0 h 05 m |
| **session** | **3 h 04 m** (cap 5 h) |

**Teardown, verified** (`TEARDOWN-VERIFY.txt`, from `99-aws-lifecycle.sh down`, second attempt):

```
non-terminated instance count = 0
volume count = 0
snapshot count = 0
fast snapshot restores: none
image count = 0
```
