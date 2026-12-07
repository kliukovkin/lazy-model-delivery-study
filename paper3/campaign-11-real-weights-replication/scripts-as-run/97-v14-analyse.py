#!/usr/bin/env python3
"""Campaign XI (v14) analysis (campaign X analysis + cache root, free-space minimum,
the campaign X value next to each replicated quantity, and the inputs for Q0 to Q6).

  97-v14-analyse.py <results/v14> [--json out.json] [--x <campaign X V13-RESULT.json>]

Sources, per trial directory:
  meta.txt              binary, pre-fill, budget, watermarks, load_s, df before the pod
  binary-assert.txt     sha256 of the running daemons against the intended binary
  loader.jsonl          per-shard loader records (versions, shard, summary)
  sampler.csv           15 s: du of both tiers, df, index, pressure, evictions, ...
  fast-metrics.csv      2 s: writer publish gaps
  metrics-after.txt     evictions, evicted bytes, writes skipped, dropped, fetch errors by errno
  log-counts.txt        rescans, ENOSPC reclaims, I/O-error and no-space log lines
  reconcile-lines.jsonl non-cache bytes at load (first reconciliation)
  ../<label>-registry/  egress.txt (NIC), registry-blobs.txt (access log, per blob)
"""
import csv, json, os, re, sys

ROOT = sys.argv[1]
JSON_OUT = sys.argv[sys.argv.index("--json") + 1] if "--json" in sys.argv else None
XJSON = sys.argv[sys.argv.index("--x") + 1] if "--x" in sys.argv else os.path.expanduser("~/oss/bench-results-v13/results/v13/V13-RESULT.json")


def kv(p):
    d = {}
    if os.path.exists(p):
        for line in open(p, errors="replace"):
            if "=" in line:
                k, v = line.rstrip("\n").split("=", 1)
                d.setdefault(k.strip(), v.strip())
    return d


def f(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return None


def rows(p):
    return list(csv.DictReader(open(p))) if os.path.exists(p) else []


def metric_sum(text, name):
    s = 0.0; seen = False; byl = {}
    for line in text.splitlines():
        if line.startswith(name + " ") or line.startswith(name + "{"):
            v = float(line.split()[-1]); s += v; seen = True
            m = re.search(r'errno="([^"]*)"', line)
            if m:
                byl[m.group(1)] = byl.get(m.group(1), 0) + v
    return (s if seen else None), byl


def gb(x, nd=2):
    return "-" if x is None else ("%." + str(nd) + "f") % (x / 1e9)


def trial(label, d):
    meta = kv(os.path.join(d, "meta.txt"))
    r = {"label": label, "bin": meta.get("bin"), "root": meta.get("root"), "prefill": meta.get("prefill_pct"), "budget": f(meta.get("budget_bytes")),
         "high": f(meta.get("high_bytes")), "low": f(meta.get("low_bytes")), "load_s": f(meta.get("load_s")),
         "deploy_to_ready_s": meta.get("deploy_to_ready_s"), "loader_exec_rc": meta.get("loader_exec_rc"),
         "df_before_pod": meta.get("df_cache_before_pod"), "prefill_bytes": f(meta.get("prefill_bytes"))}
    ba = kv(os.path.join(d, "binary-assert.txt"))
    g = lambda k: (ba.get(k) or "").split(" ")[0]
    r["binary_ok"] = bool(ba) and g("want_grpc_sha256") == g("running_grpc_sha256") and g("want_fm_sha256") == g("running_fm_sha256")
    r["flags"] = sorted(x for x in os.listdir(d) if x.startswith("FLAG-"))
    # loader
    shards = []; versions = None; summary = None
    lp = os.path.join(d, "loader.jsonl")
    if os.path.exists(lp):
        for line in open(lp, errors="replace"):
            try:
                o = json.loads(line)
            except ValueError:
                continue
            if o.get("kind") == "shard":
                shards.append(o)
            elif o.get("kind") == "versions":
                versions = o
            elif o.get("kind") == "summary":
                summary = o
    r["versions"] = versions; r["summary"] = summary; r["shards"] = shards
    r["n_shards"] = len(shards); r["loaded"] = sum(1 for s in shards if s.get("loaded"))
    r["digest_match"] = sum(1 for s in shards if s.get("sha_match"))
    r["digest_mismatch"] = [s["shard"] for s in shards if s.get("sha256") and not s.get("sha_match")]
    errs = []
    for s in shards:
        if s.get("header_error"):
            errs.append((s["shard"], "header", s["header_error"]))
        if s.get("loader_exit") not in (0, None):
            errs.append((s["shard"], "loader", "exit %s %s" % (s.get("loader_exit"), s.get("loader_signal", ""))))
        for e in s.get("tensor_errors") or []:
            errs.append((s["shard"], "tensor", "%s errno=%s" % (e.get("error"), e.get("errno"))))
        if s.get("digest_error"):
            errs.append((s["shard"], "digest", s["digest_error"]))
    r["read_errors"] = errs
    r["p8_ok"] = all(s.get("tensors_read") == s.get("header_tensors") and s.get("tensor_bytes") == s.get("header_bytes") for s in shards if s.get("loaded"))
    r["p8_mismatch"] = [s["shard"] for s in shards if s.get("loaded") and not (s.get("tensors_read") == s.get("header_tensors") and s.get("tensor_bytes") == s.get("header_bytes"))]
    # sampler extremes
    sm = rows(os.path.join(d, "sampler.csv"))
    du = [(f(x["ts"]), f(x["du_total"])) for x in sm if f(x.get("du_total")) is not None]
    dfu = [f(x["df_cache_used"]) for x in sm if f(x.get("df_cache_used")) is not None]
    fm = rows(os.path.join(d, "fast-metrics.csv"))
    dfu += [f(x["df_cache_used"]) for x in fm if f(x.get("df_cache_used")) is not None]
    r["du_max"] = max((v for _, v in du), default=None)
    lb0 = f(meta.get("load_begin_epoch"))
    av = [(f(x["ts"]), f(x["df_cache_avail"])) for x in sm if f(x.get("df_cache_avail")) is not None]
    r["df_avail_min"] = min((v for _, v in av), default=None)
    z = [t for t, v in av if v == 0]
    r["first_avail0_rel"] = (z[0] - lb0) if (z and lb0) else None
    mx = max(sm, key=lambda x: f(x.get("du_total")) or 0) if sm else None
    r["du_max_http"] = f(mx["du_http"]) if mx else None; r["du_max_fs"] = f(mx["du_fs"]) if mx else None
    r["df_max"] = max(dfu, default=None)
    r["du_over_high_max"] = None
    if r["high"] and r["bin"] != "UP":
        after = False; worst = None
        for t, v in du:
            if not after and v >= r["high"]:
                after = True
            if after:
                worst = v - r["high"] if worst is None else max(worst, v - r["high"])
        r["du_over_high_max"] = worst
    rl = os.path.join(d, "reconcile-lines.jsonl")
    nc0 = None
    if os.path.exists(rl):
        for line in open(rl, errors="replace"):
            try:
                o = json.loads(line)
            except ValueError:
                continue
            if "reconciled against the filesystem" in o.get("msg", ""):
                nc0 = f(o.get("non_cache")); break
    r["noncache_at_load"] = nc0
    r["df_limit"] = (r["budget"] + nc0 + 5e9) if (r["bin"] != "UP" and r["budget"] and nc0 is not None) else None
    mt = open(os.path.join(d, "metrics-after.txt")).read() if os.path.exists(os.path.join(d, "metrics-after.txt")) else ""
    r["evictions"] = metric_sum(mt, "stargz_fs_cache_evictions_total")[0]
    r["evicted_bytes"] = metric_sum(mt, "stargz_fs_cache_evicted_bytes_total")[0]
    r["writes_skipped"] = metric_sum(mt, "stargz_fs_cache_writes_skipped_total")[0]
    r["dropped"] = metric_sum(mt, "stargz_cache_index_dropped_events_total")[0]
    fe, fe_by = metric_sum(mt, "stargz_fs_blob_fetch_errors_total")
    r["fetch_errors"] = fe; r["fetch_errors_by_errno"] = fe_by
    lc = kv(os.path.join(d, "log-counts.txt"))
    r["rescans"] = f(lc.get("rescan_started_fm")); r["enospc_reclaims"] = f(lc.get("emergency_eviction_fm"))
    r["no_space_lines"] = (f(lc.get("journal_no_space")) or 0) + (f(lc.get("fuse_manager_no_space")) or 0)
    r["io_error_lines"] = (f(lc.get("journal_input_output_error")) or 0) + (f(lc.get("fuse_manager_input_output_error")) or 0)
    eg = kv(os.path.join(ROOT, label + "-registry", "egress.txt"))
    rb = kv(os.path.join(ROOT, label + "-registry", "registry-blobs.txt"))
    r["egress_nic"] = f(eg.get("tx_delta_bytes")); r["egress_log"] = f(rb.get("total_response_bytes"))
    # writer gaps
    gaps = []; i = 0
    lb = f(meta.get("load_begin_epoch"))
    while i < len(fm):
        j = i
        key = lambda x: (x.get("pressure"), x.get("metric_bytes"), x.get("evictions"))
        while j + 1 < len(fm) and key(fm[j + 1]) == key(fm[i]):
            j += 1
        a, b = f(fm[i]["ts_epoch"]), f(fm[j]["ts_epoch"])
        if a and b and b - a > 10 and fm[i].get("step") == "load" and r["bin"] != "UP":
            gaps.append({"start_rel": a - lb if lb else None, "len_s": b - a, "dropped_increase": (f(fm[j]["dropped"]) or 0) - (f(fm[i]["dropped"]) or 0)})
        i = j + 1
    r["writer_gaps"] = gaps
    return r


labels = [x for x in os.listdir(ROOT) if os.path.isdir(os.path.join(ROOT, x)) and not x.endswith("-registry") and not x.endswith("-INVALID")]
ORDER = ["smoke-old", "R-up-160", "R-up-100", "R-up-full", "R-old-full", "R-old-b50"]
labels.sort(key=lambda x: (ORDER.index(x) if x in ORDER else 99, x))
R = []
for lab in labels:
    try:
        R.append(trial(lab, os.path.join(ROOT, lab)))
    except Exception as e:
        print("trial %s: analysis failed: %r" % (lab, e))

print("TRIALS  (sources: meta.txt, binary-assert.txt, loader.jsonl, sampler.csv, fast-metrics.csv, metrics-after.txt, log-counts.txt, reconcile-lines.jsonl, <label>-registry/)")
print("label | bin | binary_ok | root | prefill | budget GB | shards loaded/N | read errors | digest match/N | P8 ok | load s | du max GB | du over high max GB | df max GB | df limit GB | evictions | evicted GB | writes skipped | ENOSPC reclaims | dropped | rescans | fetch errors (by errno) | egress log GB | egress NIC GB | flags")
for r in R:
    print(" | ".join(str(x) for x in (
        r["label"], r["bin"], r["binary_ok"], r["root"], r["prefill"], gb(r["budget"]) if r["bin"] != "UP" else "-",
        "%d/%d" % (r["loaded"], r["n_shards"]), len(r["read_errors"]), "%d/%d" % (r["digest_match"], r["n_shards"]), r["p8_ok"],
        "%.1f" % r["load_s"] if r["load_s"] else "-", gb(r["du_max"]), gb(r["du_over_high_max"]), gb(r["df_max"]), gb(r["df_limit"]),
        "%.0f" % r["evictions"] if r["evictions"] is not None else "-", gb(r["evicted_bytes"]),
        "%.0f" % r["writes_skipped"] if r["writes_skipped"] is not None else "-", "%.0f" % (r["enospc_reclaims"] or 0),
        "%.0f" % r["dropped"] if r["dropped"] is not None else "-", "%.0f" % (r["rescans"] or 0),
        "%s %s" % ("%.0f" % r["fetch_errors"] if r["fetch_errors"] is not None else "-", r["fetch_errors_by_errno"] or ""),
        gb(r["egress_log"], 3), gb(r["egress_nic"], 3), ",".join(r["flags"]) or "-")))
print()
print("LOADER VERSIONS  (loader.jsonl kind=versions)")
for r in R:
    v = r["versions"] or {}
    print("%s: python %s torch %s safetensors %s numpy %s" % (r["label"], v.get("python"), v.get("torch"), v.get("safetensors"), v.get("numpy")))
print()
print("READ ERRORS  (loader.jsonl)")
for r in R:
    for e in r["read_errors"][:40]:
        print("%s | %s | %s | %s" % (r["label"], e[0], e[1], e[2]))
    if len(r["read_errors"]) > 40:
        print("%s | ... %d more" % (r["label"], len(r["read_errors"]) - 40))
print()
print("PER SHARD  (loader.jsonl: header tensors/bytes, tensors/bytes read, loader exit, loader s, digest s, sha256 match, loaded)")
for r in R:
    for s in r["shards"]:
        print("%s | %s | %s/%s | %s/%s | exit %s%s | %.1f | %s | %s | %s" % (
            r["label"], s["shard"], s.get("tensors_read"), s.get("header_tensors"), s.get("tensor_bytes"), s.get("header_bytes"),
            s.get("loader_exit"), (" " + s["loader_signal"]) if s.get("loader_signal") else "", s.get("loader_s") or 0,
            "%.1f" % s["digest_s"] if s.get("digest_s") else ("ERR " + str(s.get("digest_error"))), s.get("sha_match"), s.get("loaded")))
print()
print("WRITER PUBLISH GAPS > 10 s during the load  (fast-metrics.csv)")
for r in R:
    for g in r["writer_gaps"]:
        print("%s | +%.0f s | %.0f s | dropped +%.0f" % (r["label"], g["start_rel"], g["len_s"], g["dropped_increase"]))

# ------------------------------------------------------------ campaign X alongside
X = {x["label"]: x for x in json.load(open(XJSON))} if os.path.exists(XJSON) else {}
PAIR = {"R-up-100": ["X-up-free"], "R-up-full": ["X-up-full"], "R-old-full": ["X-old-full"], "R-old-b50": ["X-old-b50-1", "X-old-b50-2"]}
Q = [("shards loaded", lambda r: "%d/%d" % (r["loaded"], r["n_shards"])), ("read errors", lambda r: len(r["read_errors"])),
     ("digest matches", lambda r: "%d/%d" % (r["digest_match"], r["n_shards"])), ("load s", lambda r: "%.1f" % r["load_s"] if r.get("load_s") else "-"),
     ("du max GB", lambda r: gb(r.get("du_max"))), ("du above high GB", lambda r: gb(r.get("du_over_high_max"))), ("df max GB", lambda r: gb(r.get("df_max"))),
     ("evictions", lambda r: "%.0f" % r["evictions"] if r.get("evictions") is not None else "-"), ("evicted GB", lambda r: gb(r.get("evicted_bytes"))),
     ("writes skipped", lambda r: "%.0f" % r["writes_skipped"] if r.get("writes_skipped") is not None else "-"),
     ("ENOSPC reclaims", lambda r: "%.0f" % (r.get("enospc_reclaims") or 0)), ("egress log GB", lambda r: gb(r.get("egress_log"), 3))]
print()
print("REPLICATION  (this campaign | campaign X; campaign X values from %s)" % XJSON)
for r in R:
    if r["label"] not in PAIR:
        continue
    xs = [X[k] for k in PAIR[r["label"]] if k in X]
    for name, fn in Q:
        print("%s | %s | %s | %s" % (r["label"], name, fn(r), " ; ".join("%s %s" % (x["label"], fn(x)) for x in xs)))
print()
print("Q INPUTS")
d = {r["label"]: r for r in R}
loaded = [(r["label"], s) for r in R for s in r["shards"] if s.get("loaded")]
print("Q0 loaded shards %d; sha256 mismatches among them %d; header-inconsistent %d; digest mismatches anywhere %s" % (
    len(loaded), sum(1 for _, s in loaded if not s.get("sha_match")), sum(1 for r in R for x in r.get("p8_mismatch", [])), {r["label"]: r["digest_mismatch"] for r in R if r["digest_mismatch"]} or "none"))
for lab, q in (("R-up-160", "Q1"), ("R-up-100", "Q2"), ("R-up-full", "Q3"), ("R-old-full", "Q4"), ("R-old-b50", "Q5")):
    r = d.get(lab)
    if not r:
        print("%s %s: not run" % (q, lab)); continue
    print("%s %s: loaded %d/%d, read errors %d, df avail min %s GB (first 0 at %s s), du max %s GB (http %s, fs %s), du above high %s GB, df max %s / limit %s GB, evictions %s, writes skipped %s, ENOSPC reclaims %s" % (
        q, lab, r["loaded"], r["n_shards"], len(r["read_errors"]), gb(r["df_avail_min"]), "%.0f" % r["first_avail0_rel"] if r["first_avail0_rel"] is not None else "never",
        gb(r["du_max"]), gb(r["du_max_http"]), gb(r["du_max_fs"]), gb(r["du_over_high_max"]), gb(r["df_max"]), gb(r["df_limit"]), r["evictions"], r["writes_skipped"], r["enospc_reclaims"]))
a, b = d.get("R-old-b50"), d.get("R-up-160")
if a and b and a.get("load_s") and b.get("load_s"):
    both = {s["shard"] for s in a["shards"] if s.get("loaded")} & {s["shard"] for s in b["shards"] if s.get("loaded")}
    ta = sum(s["loader_s"] + (s.get("digest_s") or 0) for s in a["shards"] if s["shard"] in both)
    tb = sum(s["loader_s"] + (s.get("digest_s") or 0) for s in b["shards"] if s["shard"] in both)
    print("Q6 load time R-old-b50 / R-up-160 = %.1f / %.1f = %.3f; over the %d shards both loaded (loader + digest): %.1f / %.1f = %.3f" % (
        a["load_s"], b["load_s"], a["load_s"] / b["load_s"], len(both), ta, tb, ta / tb if tb else float("nan")))
if JSON_OUT:
    json.dump(R, open(JSON_OUT, "w"), indent=1, default=str)
