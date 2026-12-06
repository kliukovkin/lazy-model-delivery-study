# Loader, local test before the rig (amendment 1)

Run on the workstation (macOS arm64) on 2026-12-06 with the versions pinned in the
loader image: Python 3.12.16, torch 2.5.1 (CPU), safetensors 0.4.5, numpy 2.1.3.

1. `make-test-shards.py` writes three shards with BF16 and F32 tensors and a
   `files.json`; shard 3's expected sha256 is deliberately wrong.
2. `loader.py model files.json` -> `loader-local-test.jsonl`: shards 1 and 2 load
   (all tensors read, tensor bytes equal the header total, sha256 equal); shard 3
   reads all tensors and is reported not loaded (sha_match false).
3. SIGBUS path -> `loader-local-sigbus-test.jsonl`: the child process for shard 1
   was made to kill itself with SIGBUS (how an I/O error on an mmapped page ends a
   process); the loader records `loader_exit -10`, `loader_signal SIGBUS`, the shard
   as not loaded, and still runs the digest pass.

For comparison, the pre-registered `framework="numpy"` path fails on every BF16
tensor with every safetensors version tried (LOADER-BLOCKER.txt).
