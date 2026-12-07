#!/usr/bin/env python3
"""Campaign XI (v14): render the RUN-REPORT fact tables from V14-RESULT.json
(written by 97-v14-analyse.py), so that no number in the report is retyped.

  94-v14-report-tables.py <V14-RESULT.json> > tables.md
"""
import json, sys

R = [r for r in json.load(open(sys.argv[1])) if r["label"].startswith("R-")]


def gb(x, nd=2):
    return "-" if x in (None, "None") else ("%." + str(nd) + "f") % (float(x) / 1e9)


def n0(x):
    return "-" if x in (None, "None") else "%.0f" % float(x)


print("### Trials\n")
print("| trial | binary (sha256 asserted) | cache partition | pre-fill | budget | shards loaded | read errors | digest matches | tensors and bytes = header (loaded shards) | load s | du max GB | du above high, max GB | df max GB | df limit GB | evictions | evicted GB | writes skipped | ENOSPC reclaims | dropped | rescans | fetch errors | egress access log GB | egress NIC GB | flags |")
print("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
for r in R:
    print("| %s | %s (%s) | %s GB | %s%% | %s | %d/%d | %d | %d/%d | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
        r["label"], r["bin"], "ok" if r["binary_ok"] else "MISMATCH", r["root"], r["prefill"], gb(r["budget"], 0) + " GB" if r["bin"] != "UP" else "none (upstream)",
        r["loaded"], r["n_shards"], len(r["read_errors"]), r["digest_match"], r["n_shards"], "yes" if r["p8_ok"] else "NO " + ",".join(r["p8_mismatch"]),
        "%.1f" % r["load_s"] if r["load_s"] else "-", gb(r["du_max"]), gb(r["du_over_high_max"]), gb(r["df_max"]), gb(r["df_limit"]),
        n0(r["evictions"]), gb(r["evicted_bytes"]), n0(r["writes_skipped"]), n0(r["enospc_reclaims"]), n0(r["dropped"]), n0(r["rescans"]),
        "%s %s" % (n0(r["fetch_errors"]), json.dumps(r["fetch_errors_by_errno"]) if r["fetch_errors_by_errno"] else ""),
        gb(r["egress_log"], 3), gb(r["egress_nic"], 3), ", ".join(x.replace("FLAG-", "").replace(".txt", "") for x in r["flags"]) or "-"))
print("\n### Read errors (loader.jsonl)\n")
print("| trial | shard | pass | error |")
print("| --- | --- | --- | --- |")
for r in R:
    for e in r["read_errors"]:
        print("| %s | %s | %s | %s |" % (r["label"], e[0], e[1], e[2]))
print("\n### Per shard (loader.jsonl): tensors read / in header, loader pass s, digest pass s, loaded\n")
names = sorted({s["shard"] for r in R for s in r["shards"]})
print("| shard | " + " | ".join(r["label"] for r in R) + " |")
print("| --- | " + " | ".join("---" for _ in R) + " |")
for n in names:
    cells = []
    for r in R:
        s = next((x for x in r["shards"] if x["shard"] == n), None)
        if not s:
            cells.append("-"); continue
        cells.append("%s/%s, %.0f s, %s, %s" % (s.get("tensors_read"), s.get("header_tensors"), s.get("loader_s") or 0,
                     ("%.0f s" % s["digest_s"]) if s.get("digest_s") is not None else "EIO", "loaded" if s.get("loaded") else "**not loaded**"))
    print("| %s | %s |" % (n.replace("model-", "").replace(".safetensors", ""), " | ".join(cells)))
