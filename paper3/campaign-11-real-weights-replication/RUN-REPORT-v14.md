# v14 campaign XI - published model weights, replication with a corrected precondition - RUN REPORT

The predictions of this campaign were written after campaign X's results were known (PRE-REGISTRATION-v14.md says so);
this is a replication, not an independent test of a prediction made in ignorance of the outcome.

## First screen: what replicated, what did not, what was falsified

- **Replicated, every campaign X observation.** Upstream on the 97.8 GB partition without pre-fill again loaded 13 of 17
  shards; the same shards (14 to 17) failed after the partition filled, at +865 s (X: +884 s), with the same peak cache size
  (93.95 GB). Upstream at 90% pre-fill again loaded 1 of 17 (32 read errors, X: 32). OLD at 90% pre-fill again loaded 17 of 17
  with writes skipped and ENOSPC reclaims (213 / 231, X: 202 / 230). OLD under a 50 GB budget again loaded 17 of 17 with the
  cache within 0.45 GB of its high watermark (X: 0.28 and 0.30).
- **Confirmed, the corrected precondition (Q1).** On the 156.4 GB partition upstream loaded 17 of 17 with no read error; the
  partition never filled (at least 26.70 GB free); upstream's cache trees peaked at 117.09 GB for 65.5 GB of weights.
- **Confirmed, Q0 to Q5.** All 66 shards that loaded in any trial have the Hub's sha256 and header-consistent tensor totals.
- **Reported, Q6:** R-old-b50 / R-up-160 load time 1.104.
- **Falsified: nothing.** **Not replicated: nothing.** Not exercised: as in campaign X, no trial was lossy (0 drops, 0
  rescans), and no evidence shows chunks refetched between the loader pass and the digest pass.

---

**Model.** Qwen/Qwen2.5-32B-Instruct @ `5ede1c97bbab6ce5cda5812749b4c0bdf79b18dd`, 17 shards, 65,527,841,856 bytes (file table
in `../campaign-10-real-weights/PRE-REGISTRATION-v13.md`). Downloaded anonymously this session; all 23 files' sizes and the 17
shard sha256 values equal to the Hub's (`BUILD-RECORD/build-record/verify.txt`, 23 OK lines).
**Image** (rebuilt with campaign X's recipe; `BUILD-RECORD/build-record/Dockerfile.model`, `layers.txt`: 7, 5, 5 and 6 files):
`qwen2.5-32b-instruct:estargz-5ede1c97bbab` = `sha256:af4b72ef1a1ca6d49e865326421ef8cb87531c71a1279958084a96cdd9eec640`
(campaign X: `sha256:9938a4f8...`; a rebuild changes the layer tar metadata, the files are the same).
**Loader** unchanged from campaign X (byte-identical `loader/`); image `v14-loader:1` =
`sha256:94595c8186de81c446d2164f8e3d0743712871cf0017a990432fab9e837c6816`, base
`python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016`, python 3.12.16, torch 2.5.1+cpu,
safetensors 0.4.5, numpy 2.1.3 (`BUILD-RECORD/build-record/loader-versions.txt`, every trial's `loader.jsonl`).
**Systems:** UP = upstream v0.18.2 (grpc `c04029ae5be9c9fad84e5312848d8df876247989d0a93e6a21e9d463945912e2`, manager
`d6ae9229363f069403d98a06cea700ca03ebc34030973bb8db4b07603e5ba7dd`); OLD = c2-eviction @ 6e87e34e (grpc
`66133ce00308e6e7b5a6f07598d91d34294d88bdedf2a06ec293faee8613bd3e`, manager
`e9f8efdfc8e1e8e061fb6bf04b648b54c415c4d3c919c09f62571ac4aee05256`), sha256 of both daemons (`binary-assert.txt`) asserted on the running daemons before every trial.
**Rig** as campaign X; the cache root is switched between `/cache-part` (97.8 GB) and `/cache-part-160` (156.4 GB) by campaign
IX's procedure (`root-switch.txt`).
**Pre-registration:** `1b974bad82259da17188d849c959390e6651060c`, pushed 2026-12-06T21:44:46Z; first instance launched
21:45:56Z (`PREREG-COMMIT.txt`, `SESSION-START.txt`).

Numbers: `results/v14/V14-RESULT.txt` / `V14-RESULT.json` (`97-v14-analyse.py`, which also reads campaign X's
`V13-RESULT.json`); tables rendered by `94-v14-report-tables.py`.

## 1. Facts

### Trials

| trial | binary (sha256 asserted) | cache partition | pre-fill | budget | shards loaded | read errors | digest matches | tensors and bytes = header (loaded shards) | load s | du max GB | du above high, max GB | df max GB | df limit GB | evictions | evicted GB | writes skipped | ENOSPC reclaims | dropped | rescans | fetch errors | egress access log GB | egress NIC GB | flags |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R-up-160 | UP (ok) | 160 GB | 0% | none (upstream) | 17/17 | 0 | 17/17 | yes | 1057.5 | 117.09 | - | 121.63 | - | - | - | - | 0 | - | 0 | -  | 55.718 | 58.289 | - |
| R-up-100 | UP (ok) | 100 GB | 0% | none (upstream) | 13/17 | 8 | 13/17 | yes | 905.6 | 93.95 | - | 97.81 | - | - | - | - | 0 | - | 0 | -  | 44.447 | 46.496 | - |
| R-up-full | UP (ok) | 100 GB | 90% | none (upstream) | 1/17 | 32 | 1/17 | yes | 126.2 | 15.11 | - | 97.81 | - | - | - | - | 0 | - | 0 | -  | 7.200 | 7.448 | - |
| R-old-full | OLD (ok) | 100 GB | 90% | 80 GB | 17/17 | 0 | 17/17 | yes | 1234.3 | 15.12 | - | 97.81 | 91.09 | 946176 | 105.77 | 213 | 231 | 0 | 0 | 2 {"none": 2.0} | 56.803 | 59.454 | - |
| R-old-b50 | OLD (ok) | 100 GB | 0% | 50 GB | 17/17 | 0 | 17/17 | yes | 1168.0 | 47.95 | 0.45 | 50.55 | 61.09 | 851889 | 84.58 | - | 0 | 0 | 0 | -  | 69.622 | 72.867 | - |

### Read errors (loader.jsonl)

| trial | shard | pass | error |
| --- | --- | --- | --- |
| R-up-100 | model-00014-of-00017.safetensors | loader | exit -7 SIGBUS |
| R-up-100 | model-00014-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-100 | model-00015-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-100 | model-00015-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-100 | model-00016-of-00017.safetensors | loader | exit -7 SIGBUS |
| R-up-100 | model-00016-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-100 | model-00017-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-100 | model-00017-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00002-of-00017.safetensors | loader | exit -7 SIGBUS |
| R-up-full | model-00002-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00003-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00003-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00004-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00004-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00005-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00005-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00006-of-00017.safetensors | loader | exit -7 SIGBUS |
| R-up-full | model-00006-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00007-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00007-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00008-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00008-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00009-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00009-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00010-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00010-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00011-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00011-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00012-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00012-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00013-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00013-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00014-of-00017.safetensors | loader | exit -7 SIGBUS |
| R-up-full | model-00014-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00015-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00015-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00016-of-00017.safetensors | loader | exit -7 SIGBUS |
| R-up-full | model-00016-of-00017.safetensors | digest | OSError errno=5 EIO |
| R-up-full | model-00017-of-00017.safetensors | header | OSError errno=5 EIO |
| R-up-full | model-00017-of-00017.safetensors | digest | OSError errno=5 EIO |

### Per shard (loader.jsonl): tensors read / in header, loader pass s, digest pass s, loaded

| shard | R-up-160 | R-up-100 | R-up-full | R-old-full | R-old-b50 |
| --- | --- | --- | --- | --- | --- |
| 00001-of-00017 | 35/35, 60 s, 4 s, loaded | 35/35, 60 s, 4 s, loaded | 35/35, 66 s, 4 s, loaded | 35/35, 65 s, 4 s, loaded | 35/35, 65 s, 4 s, loaded |
| 00002-of-00017 | 48/48, 68 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 28/48, 46 s, EIO, **not loaded** | 48/48, 69 s, 4 s, loaded | 48/48, 60 s, 4 s, loaded |
| 00003-of-00017 | 48/48, 66 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 69 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded |
| 00004-of-00017 | 48/48, 66 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 69 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded |
| 00005-of-00017 | 48/48, 66 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 69 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded |
| 00006-of-00017 | 48/48, 66 s, 4 s, loaded | 48/48, 59 s, 4 s, loaded | 1/48, 2 s, EIO, **not loaded** | 48/48, 69 s, 4 s, loaded | 48/48, 57 s, 4 s, loaded |
| 00007-of-00017 | 48/48, 67 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00008-of-00017 | 48/48, 66 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00009-of-00017 | 48/48, 67 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00010-of-00017 | 48/48, 59 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded |
| 00011-of-00017 | 48/48, 51 s, 4 s, loaded | 48/48, 52 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded |
| 00012-of-00017 | 48/48, 67 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 66 s, 4 s, loaded |
| 00013-of-00017 | 48/48, 67 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00014-of-00017 | 48/48, 68 s, 4 s, loaded | 3/48, 13 s, EIO, **not loaded** | 1/48, 2 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00015-of-00017 | 48/48, 68 s, 4 s, loaded | 0/None, 0 s, EIO, **not loaded** | 0/None, 0 s, EIO, **not loaded** | 48/48, 71 s, 4 s, loaded | 48/48, 68 s, 4 s, loaded |
| 00016-of-00017 | 48/48, 15 s, 5 s, loaded | 5/48, 3 s, EIO, **not loaded** | 1/48, 2 s, EIO, **not loaded** | 48/48, 70 s, 4 s, loaded | 48/48, 67 s, 4 s, loaded |
| 00017-of-00017 | 16/16, 5 s, 3 s, loaded | 0/None, 0 s, EIO, **not loaded** | 0/None, 0 s, EIO, **not loaded** | 16/16, 56 s, 3 s, loaded | 16/16, 54 s, 3 s, loaded |


### Campaign XI next to campaign X

| trial | quantity | campaign XI | campaign X |
| --- | --- | --- | --- |
| R-up-100 | shards loaded | 13/17 | X-up-free 13/17 |
| R-up-100 | read errors | 8 | X-up-free 8 |
| R-up-100 | digest matches | 13/17 | X-up-free 13/17 |
| R-up-100 | load s | 905.6 | X-up-free 937.1 |
| R-up-100 | du max GB | 93.95 | X-up-free 93.95 |
| R-up-100 | du above high GB | - | X-up-free - |
| R-up-100 | df max GB | 97.81 | X-up-free 97.81 |
| R-up-100 | evictions | - | X-up-free - |
| R-up-100 | evicted GB | - | X-up-free - |
| R-up-100 | writes skipped | - | X-up-free - |
| R-up-100 | ENOSPC reclaims | 0 | X-up-free 0 |
| R-up-100 | egress log GB | 44.447 | X-up-free 45.686 |
| R-up-full | shards loaded | 1/17 | X-up-full 1/17 |
| R-up-full | read errors | 32 | X-up-full 32 |
| R-up-full | digest matches | 1/17 | X-up-full 1/17 |
| R-up-full | load s | 126.2 | X-up-full 138.1 |
| R-up-full | du max GB | 15.11 | X-up-full 15.07 |
| R-up-full | du above high GB | - | X-up-full - |
| R-up-full | df max GB | 97.81 | X-up-full 97.81 |
| R-up-full | evictions | - | X-up-full - |
| R-up-full | evicted GB | - | X-up-full - |
| R-up-full | writes skipped | - | X-up-full - |
| R-up-full | ENOSPC reclaims | 0 | X-up-full 0 |
| R-up-full | egress log GB | 7.200 | X-up-full 7.209 |
| R-old-full | shards loaded | 17/17 | X-old-full 17/17 |
| R-old-full | read errors | 0 | X-old-full 0 |
| R-old-full | digest matches | 17/17 | X-old-full 17/17 |
| R-old-full | load s | 1234.3 | X-old-full 1251.3 |
| R-old-full | du max GB | 15.12 | X-old-full 15.09 |
| R-old-full | du above high GB | - | X-old-full - |
| R-old-full | df max GB | 97.81 | X-old-full 97.81 |
| R-old-full | evictions | 946176 | X-old-full 942025 |
| R-old-full | evicted GB | 105.77 | X-old-full 105.37 |
| R-old-full | writes skipped | 213 | X-old-full 202 |
| R-old-full | ENOSPC reclaims | 231 | X-old-full 230 |
| R-old-full | egress log GB | 56.803 | X-old-full 57.091 |
| R-old-b50 | shards loaded | 17/17 | X-old-b50-1 17/17 ; X-old-b50-2 17/17 |
| R-old-b50 | read errors | 0 | X-old-b50-1 0 ; X-old-b50-2 0 |
| R-old-b50 | digest matches | 17/17 | X-old-b50-1 17/17 ; X-old-b50-2 17/17 |
| R-old-b50 | load s | 1168.0 | X-old-b50-1 1190.8 ; X-old-b50-2 1185.2 |
| R-old-b50 | du max GB | 47.95 | X-old-b50-1 47.78 ; X-old-b50-2 47.80 |
| R-old-b50 | du above high GB | 0.45 | X-old-b50-1 0.28 ; X-old-b50-2 0.30 |
| R-old-b50 | df max GB | 50.55 | X-old-b50-1 50.82 ; X-old-b50-2 50.76 |
| R-old-b50 | evictions | 851889 | X-old-b50-1 879581 ; X-old-b50-2 767902 |
| R-old-b50 | evicted GB | 84.58 | X-old-b50-1 83.99 ; X-old-b50-2 84.30 |
| R-old-b50 | writes skipped | - | X-old-b50-1 - ; X-old-b50-2 - |
| R-old-b50 | ENOSPC reclaims | 0 | X-old-b50-1 0 ; X-old-b50-2 0 |
| R-old-b50 | egress log GB | 69.622 | X-old-b50-1 67.332 ; X-old-b50-2 69.492 |

### Notes

- R-up-100's failures: shard 14 SIGBUS (loader) and EIO (digest); shard 15 EIO on the header read and in the digest pass;
  shard 16 SIGBUS and EIO; shard 17 EIO on the header and in the digest pass (X: the same four shards; shard 15 then failed
  by SIGBUS in the loader pass instead of on the header).
- Free space reached 0 at +865 s in R-up-100 (X: +884 s), at +77 s in R-up-full and +78 s in R-old-full (`sampler.csv`).
- Upstream's cache split at the peak (`sampler.csv`): R-up-160 httpcache 51.55 GB + fscache 65.54 GB = 117.09 GB; R-up-100
  41.39 + 52.57 = 93.95 GB (X: 41.40 + 52.56).
- "writes skipped" `-` = the counter series was never exported (0); UP exports no accounting series.
- No accounting-writer publish gap longer than 10 s in any trial (`fast-metrics.csv`).

## 2. Verdict against Q0 to Q6

| # | prediction | outcome | campaign X |
| --- | --- | --- | --- |
| Q0 | every shard that loads has the Hub's sha256 and header-consistent tensor totals | **CONFIRMED.** 66 shards loaded across the five trials (17 + 13 + 1 + 17 + 17, plus 1 in smoke); 0 sha256 mismatches, 0 header-inconsistent. | 83 loaded shards in X (seven runs, NEW included), 0 mismatches |
| Q1 | R-up-160: 17/17, no read error; peak cache reported, expected > 65.5 GB | **CONFIRMED.** 17/17, 0 errors, free space never below 26.70 GB; peak cache 117.09 GB (1.79 x the weights). | not run in X |
| Q2 | R-up-100: partition fills and at least one shard does not load | **CONFIRMED, replicated.** Free space 0 from +865 s; 13/17 loaded, 8 read errors. | 13/17, avail 0 at +884 s |
| Q3 | R-up-full: at least one shard does not load | **CONFIRMED, replicated.** 1/17, 32 read errors. | 1/17, 32 |
| Q4 | R-old-full: 17/17, no read error, writes skipped > 0 or ENOSPC reclaims > 0 | **CONFIRMED, replicated.** 17/17, 0 errors; writes skipped 213, ENOSPC reclaims 231. | 17/17; 202 / 230 |
| Q5 | R-old-b50: 17/17, no read error; du never > high + 1 GB after first reaching it; df <= budget + non-cache + 5 GB; evictions > 0 | **CONFIRMED, replicated.** 17/17, 0 errors; du above high at most 0.45 GB; df max 50.55 GB against 61.09 GB; evictions 851,889. | 17/17 twice; 0.28 / 0.30 GB; 50.82 / 50.76 GB |
| Q6 | load time R-old-b50 / R-up-160, as a ratio | **REPORTED: 1.104** (1168.0 / 1057.5 s; both loaded all 17 shards; loader + digest time per shard gives the same 1.104). | X had no complete upstream run; its 13-shard ratio was 0.995 to 1.007 |

## 3. Interpretation

With the precondition stated correctly, every observation of campaign X replicated, to within a few percent on every
quantity and exactly on the outcomes (shards loaded, read errors, digests). The corrected precondition holds: given room,
upstream loads these weights completely and correctly, and it needs that room, because its two cache tiers grew to 117.09 GB
for 65.5 GB of weights. On the 97.8 GB partition that growth exhausts the disk at about +870 s, and from then on reads fail
with EIO or kill the reader with SIGBUS; with 90% pre-filled the failure starts within the first shard. The bounded snapshotter
loaded every shard with a digest equal to the Hub's in all three conditions where upstream failed or was not run, held the cache
within 0.45 GB of its high watermark under a budget below the image size, and took 1.104 times upstream's time on the large
partition. The trials were not lossy, so nothing here concerns the rescan condition studied in campaigns VIII and IX.

## 4. Deviations and procedure

| id | class | what |
| --- | --- | --- |
| D1 | procedure (fixed) | Campaign X's two procedure gaps are closed: the cap watcher ran in its own tmux session (`98-v14-capwatch.sh`, exited on its own after the campaign's teardown was verified), and teardown ran as `99-aws-lifecycle.sh down-verified` (CLI retries, outer loop until verify shows 0 instances and 0 volumes); it verified on attempt 1. |
| D2 | procedure (fixed) | The registry build record was copied off before the first trial (`BUILD-RECORD/`, 14 files) and is published. |
| D3 | observation | The cap watcher's log shows four of its `sleep 30` children ended by SIGTERM from outside the script; the watcher's loop itself kept running (`capwatch.log`). The sender is not identified; nothing depended on it in this run. |
| D4 | none | No trial was cut, flagged or repeated; the order was the pre-registered one. |

## 5. Gaps

- One replicate per trial (campaign X had two of the b50 condition).
- No trial was lossy; the refetch-between-passes case of the digest is still not exercised.
- Image digests differ from campaign X's (rebuild); content identity rests on the per-file verification and on the loader's
  digests, both equal to the Hub's.

## 6. Cost, time, teardown

| item | |
| --- | --- |
| instances | 2 x `i4i.2xlarge` on-demand @ $0.686/h, launched 21:45:56Z / 21:45:59Z, terminate issued 00:19:27Z, terminated by 00:20:13Z: 2 h 34 m each, 5.14 instance-hours, **$3.53** |
| EBS | two 30 GB gp3 roots for 2.6 h, about $0.02 |
| data transfer | Hub download inbound (not billed); registry to node private, one AZ |
| **total** | **about $3.55** |

| phase | wall clock (`TIMELINE.txt`) |
| --- | --- |
| launch, host setup, node bootstrap | 0 h 04 m |
| download, verification, image and loader builds, build-record copy | 1 h 06 m |
| smoke (one shard, OLD) | 0 h 03 m |
| five trials | 1 h 22 m |
| teardown and verify | 0 h 01 m |
| **session** | **2 h 34 m** (cap 5 h) |

**Teardown, verified** (`TEARDOWN-VERIFY.txt`):

```
=== teardown attempt 1 at 2026-12-07T00:19:25Z ===
non-terminated instance count = 0
volume count = 0
snapshot count = 0
image count = 0
=== teardown verified on attempt 1 ===
```
