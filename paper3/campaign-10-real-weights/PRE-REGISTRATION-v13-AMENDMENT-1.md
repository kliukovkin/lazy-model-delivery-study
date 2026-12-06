# Campaign X (v13): amendment 1 to the pre-registration, made before any instance was launched

Written 2026-12-06, after the pre-registration was published (commit 8db77a7) and before any
instance, download or build. The pre-registration is not edited; this file changes one thing in
it and gives the reason.

## Reason

The pre-registered loader opened each shard with safetensors.safe_open(path, framework="numpy").
Every tensor of Qwen/Qwen2.5-32B-Instruct at the pinned revision is BF16, and numpy has no
bfloat16 dtype: get_tensor raises TypeError for every tensor (checked locally on a hand-written
safetensors file with safetensors 0.4.5, 0.6.2, 0.7.0 and 0.8.0 and numpy 2.1.3; the shard 1
header, fetched by HTTP range request, lists 35 of 35 tensors as BF16). No shard could load under
the pre-registered definition, for a reason unrelated to the snapshotter. The error was in the
pre-registration and was found before the rig existed. Record: LOADER-BLOCKER.txt.

## Change

Workload, steps 1 and 2 only:
1. safetensors.safe_open(path, framework="pt", device="cpu"), read the header;
2. for every tensor in header order: t = get_tensor(name); add t.numel() * t.element_size() to
   the byte counter; feed the tensor's bytes (t.contiguous().view(torch.uint8)) to the running
   crc32; release it (one tensor in memory at a time).
A CPU-only PyTorch build is pinned, baked into the loader image together with safetensors, and
both versions are recorded. The loader is run locally on a safetensors file that contains BF16
and F32 tensors before the rig exists, and that test is published with the campaign.

## Unchanged

Model, revision and file table; image; step 3 (sha256 of each shard against the Hub's value);
the definition of "loaded"; systems under test; rig; the six trials and their fixed order; the
cap; sampling; predictions P1 to P8; reporting. The report lists this amendment under deviations.
