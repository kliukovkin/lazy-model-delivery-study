#!/usr/bin/env python3
"""Campaign IX (v12): render the RUN-REPORT fact tables from V12-RESULT.json
(written by 84-v12-analyse.py), so that no number in the report is retyped.

  85-v12-report-tables.py <V12-RESULT.json> > tables.md
"""
import json, sys

R = json.load(open(sys.argv[1]))
TR = [r for r in R if r["label"][:2] in ("A-", "B-", "D-") or r["label"] == "G1"]


def gb(x, nd=2):
    return "-" if x in (None, "None") else ("%." + str(nd) + "f") % (float(x) / 1e9)


def s(x, nd=0):
    return "-" if x in (None, "None") else ("%." + str(nd) + "f") % float(x)


def probe(p):
    return "-" if not p else "%d/%d, %d err" % (p["ok"], p["attempted"], p["err"])


print("### Trials\n")
print("| trial | binary (sha256 asserted) | cache partition | queue | filler | phase 1 files | phase 1 s | phase 2 files | phase 2 s | dropped (end of phase 1 / end) | rescans | du min after low | du at end of phase 1 | longest du < low-1 GB after E3b (s) | E3b to next rescan (s) | flags |")
print("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
for r in TR:
    print("| %s | %s (%s) | %s GB | %s | %s | %s | %s | %s | %s | %s / %s | %s | %s | %s | %s | %s | %s |" % (
        r["label"], r["bin"], "ok" if r["binary_ok"] else "MISMATCH", r["root"], r["queue_size"], r["filler"],
        probe(r["p1"]), s(r["p1"]["elapsed_s"], 1) if r["p1"] else "-", probe(r["p2"]), s(r["p2"]["elapsed_s"], 1) if r["p2"] else "-",
        s(r["dropped_p1"]), s(r["dropped"]), len(r["rescans"]), gb(r.get("du_min_after_low")), gb(r["du_end_p1"]),
        s(r["under_longest_s"]), s(r.get("e3b_to_rescan_s"), 1), ", ".join(x.replace("FLAG-", "").replace(".txt", "") for x in r["flags"]) or "-"))
print("\n### Registry egress per phase (GB)\n")
print("| trial | access log: phase 1 | between phases | phase 2 | after phase 2 | NIC: phase 1 | NIC: phase 2 | access log total | NIC total | evicted |")
print("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
for r in TR:
    lg, nc = r["egress_log_phase"] or {}, r["egress_nic_phase"] or {}
    print("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (r["label"], gb(lg.get("p1"), 3), gb(lg.get("gap"), 3), gb(lg.get("p2"), 3), gb(lg.get("after"), 3),
          gb(nc.get("p1"), 3), gb(nc.get("p2"), 3), gb(r["egress_log"], 3), gb(r["egress_nic"], 3), gb(r["evicted_bytes"])))
for part, title in (("A", "Part A"), ("B", "Part B"), ("D", "Part D")):
    print("\n### Per event, %s\n" % title)
    print("| trial | event | at (s) | lossy (by) | since recon (s) | p-du before / after | p rise 30 s | next rescan after (s) / dur | nonCache before -> after | du min (at s) | below low | back at low (s) | evicted 120 s |")
    print("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
    for r in TR:
        if r["label"][0] != part:
            continue
        for e in r["events"]:
            if "t_rel" not in e:
                print("| %s | %s | not issued: %s |  |  |  |  |  |  |  |  |  |  |" % (r["label"], e["event"], e.get("note")))
                continue
            print("| %s | %s%s | %s | %s (%s) | %s | %s / %s | %s | %s / %s | %s -> %s | %s (%s) | %s | %s | %s |" % (
                r["label"], e["event"], " (forced)" if str(e["forced"]) == "1" else "", s(e["t_rel"]),
                "yes" if e["lossy"] else "no", s(e["lossy_by"]), s(e["s_since_recon"]),
                gb(e["p_minus_du_before"]), gb(e["p_minus_du_after"]), gb(e["pressure_rise_max_30s"]),
                s(e.get("rescan_start_after_s"), 1), s(e.get("rescan_duration_s"), 1),
                gb(e["noncache_before"]), gb(e.get("noncache_after")),
                gb(e.get("du_min")), s(e.get("du_min_at_s")), gb(e.get("over_eviction")), s(e.get("back_at_low_s")), gb(e.get("evicted_in_window"))))
print("\n### Rescans (fuse-manager.log: start time after read start, trigger filesystem / index, dropped)\n")
print("| trial | rescans |")
print("| --- | --- |")
for r in TR:
    print("| %s | %s |" % (r["label"], "; ".join("+%.0f s: %s / %s GB, %.0f" % (x["t_rel"], gb(x["fs"]), gb(x["index"]), float(x["dropped"] or 0)) for x in r["rescans"] if x["t_rel"] is not None) or "none"))
print("\n### Accounting-writer publish gaps > 10 s (fast-metrics.csv)\n")
print("| trial | queue | start (s) | length (s) | dropped increase | phase / event marker | next rescan start after gap end (s) |")
print("| --- | --- | --- | --- | --- | --- | --- |")
for r in TR:
    for g in r["writer_gaps"]:
        end = g["start_rel"] + g["len_s"]
        nxt = [x["t_rel"] for x in r["rescans"] if x["t_rel"] is not None and x["t_rel"] >= g["start_rel"]]
        print("| %s | %s | %.0f | %.0f | %.0f | %s | %s |" % (r["label"], r["queue_size"], g["start_rel"], g["len_s"], g["dropped_increase"], g["step"],
              ("%.1f" % (nxt[0] - end)) if nxt else "none"))
