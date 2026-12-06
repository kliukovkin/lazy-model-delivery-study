# Campaign X (v13) - published model weights read by the safetensors loader: pre-registration

Written 2026-12-06 after campaign IX (v12) and before the v13 rig exists.

Campaigns I to IX used one synthetic image: 280 files of 512 MiB of random data, read by cat and
by random range reads. That choice isolates the cache mechanism, and it leaves one question open
that this campaign answers: do the two central results (reads survive a full partition; the cache
stays under its budget when the image is larger than the budget) hold for published model weights
in their distribution format, read by the library that model runtimes use to load them?

What this campaign is not: it does not run inference, it has no GPU, and it measures one model
family on one rig. It replaces the bytes and the read pattern, nothing else.

## Model and image

- Weights: Qwen/Qwen2.5-32B-Instruct from the Hugging Face Hub (Apache-2.0, not gated), the
  safetensors shards and the json files of one revision. Before this file is published, the Hub
  API is queried (no rig needed) and the table "Files" below is filled in with the revision sha,
  every file name, its size and, for each safetensors shard, the sha256 the Hub lists for it. If
  the repository is gated, not Apache-2.0, or its shards total less than 55 GB, the campaign does
  not start and that is reported; no substitute model is chosen without a new pre-registration.
- Image: the files under /models/qwen2.5-32b-instruct/ in an eStargz image built with the same
  tool and options as the synthetic image, shards distributed over layers in file-name order with
  at most 20 GB per layer. Built once on the registry host; digest recorded.

## Files

Queried anonymously from `https://huggingface.co/api/models/Qwen/Qwen2.5-32B-Instruct?blobs=true` at 2026-12-06T16:41:00Z.
License `apache-2.0` (card and tag), gated `False`, private `False`. Stop conditions: none met.

Revision: `5ede1c97bbab6ce5cda5812749b4c0bdf79b18dd`

17 safetensors shards, 65,527,841,856 bytes (65.53 GB); 6 json files, 9,879,936 bytes; image content 65,537,721,792 bytes.

| file | bytes | sha256 (Hub LFS) |
| --- | --- | --- |
| model-00001-of-00017.safetensors | 3916539832 | `fa006a0382517a4e9a8781d8e7d3405cd6bdd1b9100fb344d73f925b7da9341c` |
| model-00002-of-00017.safetensors | 3900847496 | `0d7f28a4ba7135c2c8365016170cfa25723f65ec41e32ec9a3c81746e4395615` |
| model-00003-of-00017.safetensors | 3900847480 | `8f4b7b811a7ecf117c179ac9413b7a746f2fc0707a41ae4b2efd0282e73bed85` |
| model-00004-of-00017.safetensors | 3900847544 | `de8ab9cb81e6798031d2cf9ef6d15a0034b77fceeba3d4e011647943c8b99afb` |
| model-00005-of-00017.safetensors | 3900847544 | `fa86494f0074cc36c610aa54e7bde03edefc57a9be7636216277bd5ed8b8bfda` |
| model-00006-of-00017.safetensors | 3900847544 | `c8fa152bd8a23bab2c0cfca43ff9f586bccd82b1cb67f2f84231f31d0f3cab47` |
| model-00007-of-00017.safetensors | 3900847544 | `5e33e16319d18d1e180187d9f858deddbbaf06d950abc88941bf027d1439c7bc` |
| model-00008-of-00017.safetensors | 3900847544 | `8561b86737884397772bb990b38c0efe896f66ed27815ca207ddc8ec7965ffe4` |
| model-00009-of-00017.safetensors | 3900847544 | `47f562bf77d986b53c5390b01a30a77576c3eed69191b484cf88b53bb64bce19` |
| model-00010-of-00017.safetensors | 3900847544 | `359450e2c9e261751b5803fcdd1d0a040029a6119a271dd8592d7bb37fa722b5` |
| model-00011-of-00017.safetensors | 3900847544 | `836f0570f5694ce1d55f505064190e2688926dad4f033384ae519d96faaad670` |
| model-00012-of-00017.safetensors | 3900847544 | `5307431e385a177375a5aa887eb1c546f3413dd2e2269c291672f11f752842b4` |
| model-00013-of-00017.safetensors | 3900847544 | `9b2657db02572dd4370186b35c0e0fa70218d7e2ec1190e4dc4a755c5cbd430e` |
| model-00014-of-00017.safetensors | 3900847544 | `b5f1f8af3b6bbf734790985590752fb815dd69566cf05ee578d70af74ace1d4c` |
| model-00015-of-00017.safetensors | 3900847544 | `8cdfcbf8913e10056c981db2db817f92c8601998deb9eabcae14fade98d76c14` |
| model-00016-of-00017.safetensors | 3900847544 | `977b3d2ca7f97dc3b518ed5087ddc43ccf7afb371190828f2334d7e4c81224ee` |
| model-00017-of-00017.safetensors | 3098588976 | `2853695483f9c61a8bd8b109025b3c591214a0362992fa844537f09acc81bd03` |

| json file (not LFS) | bytes | git blob id (Hub) |
| --- | --- | --- |
| config.json | 663 | `989289c4009026e35063c943c2a228e2c0873d31` |
| generation_config.json | 242 | `bf077f03dc569cfb8a90b3ec1ad20365a620bad6` |
| model.safetensors.index.json | 63248 | `4a7971b5e79db2f3ffd239ad57052a1bf607f874` |
| tokenizer.json | 7031645 | `443909a61d429dff23010e5bddd28ff530edda00` |
| tokenizer_config.json | 7305 | `07bfe0640cb5a0037f9322287fbfc682806cf672` |
| vocab.json | 2776833 | `4783fe10ac3adce15ac8f358ef5462739852c569` |

## Workload

One loader pod with the image mounted. A Python script, published with the campaign, does for
each shard in file-name order:
1. safetensors.safe_open(path, framework="numpy"), read the header;
2. for every tensor in header order: get_tensor(name), add its nbytes to a counter, feed its
   bytes to a running crc32, release it (one tensor in memory at a time);
3. then sha256 of the whole shard file read sequentially in 8 MiB blocks.
Recorded per shard: tensors in header, tensors read, tensor bytes, elapsed for step 2 and step 3,
sha256, any exception with errno. A shard counts as loaded if every tensor was read without an
exception and the file sha256 equals the Hub's. The loader does not stop at the first failure.
safetensors and numpy versions are pinned and recorded. Each shard is therefore read twice in
one trial (loader pass, digest pass).

## Systems under test

- UP: upstream stargz-snapshotter v0.18.2, as in campaign II.
- OLD: kliukovkin/stargz-snapshotter c2-eviction @ 6e87e34e1d8da4ca10e44b81a1891d583a4e66d5.
- NEW: c2-eviction-r1 @ db9d28127361a72259a49d208f4f77d1fe29563f.
Binaries built or fetched once, sha256 recorded and asserted before each trial. Shipped
configuration except the budget (queue_size 8192, background fetch at its default, enabled).

## Rig

As campaign IX: 2x i4i.2xlarge, cache on /cache-part (97.8 GB by df), kubelet eviction disabled
and asserted before and after each trial, cache wiped and snapshotter restarted before each trial.
Pre-fill, where stated, as in campaign II: a filler file on the cache partition sized so that
df use is 90% before the pod starts.

## Trials (fixed order; no reordering clause)

1. X-up-free: UP, no pre-fill. Baseline: the weights load on upstream when the disk has room.
2. X-up-full: UP, 90% pre-fill.
3. X-old-full: OLD, 90% pre-fill, budget 80 GB (as campaign II).
4. X-old-b50-1: OLD, no pre-fill, budget 50 GB (high 47.5, low 42.5): the image is larger than
   the budget.
5. X-old-b50-2: replicate of 4.
6. X-new-b50: NEW, as 4.
Hard cap 5 h wall clock from first instance launch; if the cap forces a cut, trials are dropped
from the end and the report says which. A flagged trial is kept and labelled, not rerun.

## Sampling

As campaign IX (15 s sampler: du of both cache tiers, df of both filesystems, index bytes,
pressure, evictions, evicted bytes, writes skipped, fetch errors by errno, dropped, rescans;
registry egress per blob; NIC counter), plus the loader's per-shard records.

## Predictions and what falsifies them

P1 X-up-free: every shard loads (all tensors, sha256 equal to the Hub's). If not, the image or the
   loader is wrong and nothing below is interpreted.
P2 X-up-full: at least one shard does not load: a read error (errno recorded) in the loader pass
   or the digest pass. If every shard loads on upstream at 90% pre-fill, the failure documented in
   campaign II does not occur for this image and that is the reported result.
P3 X-old-full: every shard loads, no read error, with writes skipped > 0 or ENOSPC reclaims > 0
   (the full partition was in fact hit). A read error or a digest mismatch falsifies the
   read-preserving claim for published weights.
P4 X-old-b50-1, X-old-b50-2, X-new-b50: every shard loads, no read error; the cache tree (du)
   never exceeds the high watermark by more than 1 GB in any 15 s sample after first reaching it;
   df of the cache partition never exceeds budget + non-cache at load + 5 GB. Evictions > 0.
P5 Every sha256 computed through the snapshotter in every trial that loads equals the Hub's
   value, including shards whose chunks were evicted and fetched again between the loader pass
   and the digest pass. One mismatch falsifies data integrity on this path.
P6 Completion time of X-old-b50-1 and -2 against X-up-free is reported as a ratio. No threshold;
   the number is the result. The comparison is between a bounded and an unbounded cache.
P7 X-new-b50 shows the same outcome as X-old-b50 on P4 and P5; rescans per trial reported.
P8 Tensors read and tensor bytes equal the header totals for every shard in every trial that
   loads.

## Reporting

RUN-REPORT-v13.md in the format of RUN-REPORT-v12.md: first screen with what was confirmed,
falsified and not exercised; facts tables (files, trials, per shard, sampler extremes); verdict
table against P1 to P8; interpretation; deviations; gaps; cost and teardown. Each number carries
the file it came from.
