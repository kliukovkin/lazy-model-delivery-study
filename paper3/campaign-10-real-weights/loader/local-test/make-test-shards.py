#!/usr/bin/env python3
"""Local loader test (amendment 1): three small shards holding BF16 and F32 tensors,
written with safetensors.torch.save_file, and a files.json in the Hub format with
their sha256. Shard 3's sha256 is set to zeros on purpose, so the loader must
report it as not loaded (digest mismatch) while reading all its tensors."""
import hashlib, json, os
import torch
from safetensors.torch import save_file

torch.manual_seed(1)
os.makedirs("model", exist_ok=True)
save_file({"w.bf16": torch.randn(64, 32).to(torch.bfloat16), "b.f32": torch.randn(32), "e.bf16": torch.randn(7).to(torch.bfloat16)}, "model/model-00001-of-00003.safetensors")
save_file({"x.f32": torch.randn(128, 4), "y.bf16": torch.randn(3, 3).to(torch.bfloat16)}, "model/model-00002-of-00003.safetensors")
save_file({"z.bf16": torch.randn(10).to(torch.bfloat16)}, "model/model-00003-of-00003.safetensors")
sh = []
for n in sorted(os.listdir("model")):
    d = open("model/" + n, "rb").read()
    sh.append({"name": n, "bytes": len(d), "sha256": hashlib.sha256(d).hexdigest()})
sh[2]["sha256"] = "0" * 64
json.dump({"revision": "local-test", "shards": sh, "json": []}, open("files.json", "w"), indent=1)
