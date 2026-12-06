# Campaign XI (v14) - published model weights, replication with a corrected precondition: pre-registration

Written 2026-12-06 after campaign X (v13) and before the v14 rig exists.

Campaign X made "upstream loads the weights when the disk has room" (X-up-free on the 97.8 GB
partition) the precondition for interpreting every other trial, on the assumption that a failure
there could only mean a defective image or loader. The assumption was wrong. Upstream loaded 13
of 17 shards with digests equal to the Hub's and then failed with EIO and SIGBUS, because its
cache had grown to 93.95 GB for 65.5 GB of weights and filled the partition. By the rule of that
pre-registration its other trials are observations, not confirmations.

This campaign repeats the measurement with the precondition stated correctly, with every
prediction standing on its own, and with the outcome of campaign X written down as what is now
expected. It is a replication: the predictions below were written after campaign X's results were
known, and the report says so.

## Unchanged from campaign X

Model and revision (Qwen/Qwen2.5-32B-Instruct @ 5ede1c97bbab6ce5cda5812749b4c0bdf79b18dd, 17
shards, 65,527,841,856 bytes, the file table and sha256 values of PRE-REGISTRATION-v13.md), image
recipe (rebuilt this session; digest recorded), loader as amended (framework="pt", CPU torch
2.5.1, safetensors 0.4.5, child process per shard for the loader pass so that SIGBUS ends the
shard and is recorded; digest pass with read()), the definition of "loaded", rig (2x
i4i.2xlarge, node disk in three partitions as campaign IX), kubelet eviction disabled and
asserted, cache wiped and daemons restarted before each trial, binary sha256 asserted, sampling.
Systems: UP = upstream v0.18.2; OLD = c2-eviction @ 6e87e34e. Shipped configuration except the
budget; background fetch at its default (enabled).

New: the build record (download log, per-file sha256 verification, Dockerfile, layer list,
manifest) is copied off the registry host before the first trial and published.

## Trials (fixed order; no reordering clause; no gating between predictions)

1. R-up-160: UP, cache on /cache-part-160 (156.4 GB by df), no pre-fill.
2. R-up-100: UP, cache on /cache-part (97.8 GB), no pre-fill (replicates X-up-free).
3. R-up-full: UP, /cache-part, 90% pre-fill (replicates X-up-full).
4. R-old-full: OLD, /cache-part, 90% pre-fill, budget 80 GB (replicates X-old-full).
5. R-old-b50: OLD, /cache-part, no pre-fill, budget 50 GB (replicates X-old-b50).
Hard cap 5 h wall clock from first instance launch; trials are dropped from the end if the cap
forces it. A flagged trial is kept and labelled, not rerun.

## Predictions and what falsifies them

Each prediction is judged by itself. Validity of the image and loader does not depend on any one
trial: it is established if, in any trial, a shard that loads has a sha256 equal to the Hub's and
tensor counts and bytes equal to its header (Q0 below).

Q0 Every shard that loads in any trial has the Hub's sha256 and header-consistent tensor totals.
   One mismatch falsifies integrity on this path, for the system under which it occurred.
Q1 R-up-160: 17 of 17 shards load with no read error. The peak size of upstream's cache trees is
   reported; expectation from campaign X: more than the 65.5 GB of weights. If a shard fails on a
   partition that never fills, upstream has a failure this paper has not described and the
   report says so.
Q2 R-up-100: the partition fills (df avail 0) and at least one shard does not load (EIO or
   SIGBUS), as in X-up-free (13 of 17). If all 17 load, campaign X's observation is not
   replicated and is reported as not replicated.
Q3 R-up-full: at least one shard does not load, as in X-up-full (1 of 17).
Q4 R-old-full: 17 of 17 load, no read error, with writes skipped > 0 or ENOSPC reclaims > 0. A
   read error falsifies the read-preserving claim for these weights.
Q5 R-old-b50: 17 of 17 load, no read error; du never more than 1 GB above the high watermark
   (47.5 GB) in any 15 s sample after first reaching it; df of the cache partition never above
   budget + non-cache at load + 5 GB; evictions > 0.
Q6 Load time of R-old-b50 against R-up-160 (both expected to load everything) is reported as a
   ratio; no threshold. If R-up-160 does not load everything, the ratio is reported over the
   shards both loaded, and labelled so.

## Reporting

RUN-REPORT-v14.md in the format of RUN-REPORT-v13.md, with the campaign X value next to each
replicated quantity. First screen: what replicated, what did not, what was falsified. Each number
carries the file it came from.
