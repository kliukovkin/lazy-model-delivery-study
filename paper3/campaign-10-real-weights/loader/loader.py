#!/usr/bin/env python3
"""Campaign X (v13) loader: read published safetensors shards the way model
runtimes load them, and verify every byte against the Hub.

PRE-REGISTRATION-v13.md as amended by PRE-REGISTRATION-v13-AMENDMENT-1.md.
For each shard, in file-name order:
  1. safetensors.safe_open(path, framework="pt", device="cpu"), read the header;
  2. for every tensor in header order: get_tensor(name), add numel * element_size
     to the byte counter, feed t.contiguous().view(torch.uint8) to a running
     crc32, release it (one tensor in memory at a time);
  3. sha256 of the whole shard file read sequentially in 8 MiB blocks.
A shard counts as loaded if every tensor was read without an exception and the
file sha256 equals the Hub's. The loader never stops at the first failure.

Steps 1 and 2 run in a child process per shard: safetensors reads through mmap,
and an I/O error on a mapped page arrives as SIGBUS, which would otherwise kill
the whole loader. The child streams one line per tensor, so a shard whose child
dies still reports how far it got and which signal ended it. Step 3 uses read(),
so an I/O error there is an OSError with an errno.

  loader.py <model-dir> <hub-files.json> [first-shard-index last-shard-index]
Output: one JSON object per line (kind = versions | shard | summary).
"""
import errno, hashlib, json, os, signal, struct, subprocess, sys, time, zlib

CHILD = r'''
import json, sys, time, zlib, errno
import torch
from safetensors import safe_open
path = sys.argv[1]
names = json.loads(sys.argv[2])
crc = 0; nb = 0; n = 0; t0 = time.time()
with safe_open(path, framework="pt", device="cpu") as f:
    for name in names:
        try:
            t = f.get_tensor(name)
            b = t.numel() * t.element_size()
            crc = zlib.crc32(t.contiguous().view(torch.uint8).numpy(), crc)
            nb += b; n += 1
            del t
            print(json.dumps({"t": name, "ok": 1, "bytes": b}), flush=True)
        except Exception as e:
            print(json.dumps({"t": name, "ok": 0, "error": "%s: %s" % (type(e).__name__, e),
                              "errno": getattr(e, "errno", None)}), flush=True)
print(json.dumps({"done": 1, "tensors_read": n, "tensor_bytes": nb, "crc32": "%08x" % (crc & 0xffffffff),
                  "elapsed_s": time.time() - t0}), flush=True)
'''


def header(path):
    """Tensor names in header order, count and total data bytes, from the raw header."""
    with open(path, "rb") as f:
        n = struct.unpack("<Q", f.read(8))[0]
        h = json.loads(f.read(n))
    names = [k for k in h if k != "__metadata__"]
    total = sum(h[k]["data_offsets"][1] - h[k]["data_offsets"][0] for k in names)
    return names, total


def sha256_file(path):
    h = hashlib.sha256(); t0 = time.time(); nb = 0
    with open(path, "rb") as f:
        while True:
            b = f.read(8 << 20)
            if not b:
                break
            h.update(b); nb += len(b)
    return h.hexdigest(), nb, time.time() - t0


def main():
    mdir, hubf = sys.argv[1], sys.argv[2]
    hub = {s["name"]: s for s in json.load(open(hubf))["shards"]}
    shards = sorted(x for x in os.listdir(mdir) if x.endswith(".safetensors"))
    if len(sys.argv) >= 5:
        shards = shards[int(sys.argv[3]):int(sys.argv[4])]
    import torch, safetensors, numpy
    print(json.dumps({"kind": "versions", "python": sys.version.split()[0], "torch": torch.__version__,
                      "safetensors": safetensors.__version__, "numpy": numpy.__version__,
                      "shards": shards, "started_epoch": time.time()}), flush=True)
    loaded = 0; t_all = time.time()
    for s in shards:
        path = os.path.join(mdir, s)
        rec = {"kind": "shard", "shard": s, "hub_sha256": hub.get(s, {}).get("sha256"), "hub_bytes": hub.get(s, {}).get("bytes"),
               "start_epoch": time.time()}
        try:
            names, hbytes = header(path)
            rec["header_tensors"] = len(names); rec["header_bytes"] = hbytes
        except OSError as e:
            names = []; rec["header_error"] = "%s errno=%s %s" % (type(e).__name__, e.errno, errno.errorcode.get(e.errno, "?"))
        except Exception as e:
            names = []; rec["header_error"] = "%s: %s" % (type(e).__name__, e)
        # steps 1-2 in a child
        t0 = time.time(); tens_err = []; last = None; nread = 0; nbytes = 0
        if names:
            p = subprocess.Popen([sys.executable, "-c", CHILD, path, json.dumps(names)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            for line in p.stdout:
                try:
                    o = json.loads(line)
                except ValueError:
                    continue
                if "t" in o:
                    if o["ok"]:
                        nread += 1; nbytes += o["bytes"]
                    else:
                        tens_err.append(o)
                elif o.get("done"):
                    last = o
            rc = p.wait(); err = p.stderr.read()
            rec["loader_exit"] = rc
            if rc < 0:
                rec["loader_signal"] = signal.Signals(-rc).name
            if rc != 0 and err:
                rec["loader_stderr_tail"] = err.strip().splitlines()[-3:]
        rec["loader_s"] = time.time() - t0
        rec["tensors_read"] = nread; rec["tensor_bytes"] = nbytes
        rec["crc32"] = last["crc32"] if last else None
        rec["tensor_errors"] = tens_err[:20]; rec["tensor_error_count"] = len(tens_err)
        # step 3
        try:
            dig, dbytes, ds = sha256_file(path)
            rec["sha256"] = dig; rec["digest_bytes"] = dbytes; rec["digest_s"] = ds
        except OSError as e:
            rec["sha256"] = None; rec["digest_error"] = "%s errno=%s %s" % (type(e).__name__, e.errno, errno.errorcode.get(e.errno, "?"))
            rec["digest_errno"] = e.errno
        rec["sha_match"] = bool(rec.get("sha256") and rec["sha256"] == rec["hub_sha256"])
        rec["all_tensors"] = bool(names) and nread == len(names) and rec.get("loader_exit") == 0 and not tens_err
        rec["loaded"] = rec["all_tensors"] and rec["sha_match"]
        rec["end_epoch"] = time.time()
        loaded += rec["loaded"]
        print(json.dumps(rec), flush=True)
    print(json.dumps({"kind": "summary", "shards": len(shards), "loaded": loaded, "elapsed_s": time.time() - t_all}), flush=True)


if __name__ == "__main__":
    main()
