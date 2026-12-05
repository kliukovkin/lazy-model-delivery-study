#!/usr/bin/env python3
"""Campaign VIII (v11) analysis.

  71-v11-analyse.py <results/v11> [--json out.json]

Per trial totals and, per filler event, the derived quantities listed in
PRE-REGISTRATION-v11.md ("Per event, derived"). Every number names its source:

  events.csv           event start/end, size, achieved, forced flag, E1 condition
  fast-metrics.csv     2 s: pressure, dropped, evicted bytes, rebuilds
  fast-du.csv          back-to-back du of httpcache+fscache (t_begin, t_end)
  sampler.csv          15 s v10 sampler (fallback for windows the fast samplers miss)
  reconcile-lines.jsonl / fuse-manager.log
                       "reconciled against the filesystem" (partition_used,
                       index_total, non_cache), rescan start ("rescanning the cache
                       tree", carries dropped) and completion (duration)
  meta.txt, full-read.txt, metrics-after.txt, log-counts.txt
  ../<label>-registry/egress.txt, registry-blobs.txt

Lossy at an event = dropped (last fast-metrics row at or before the event)
minus dropped carried by the most recent rescan-start line before the event
(0 if the process has not rescanned since its load: every trial starts from a
fresh process). The code forgives exactly that drop count at reconciliation.
"""
import csv, json, os, re, sys
from datetime import datetime, timezone

ROOT = sys.argv[1]
JSON_OUT = sys.argv[sys.argv.index("--json") + 1] if "--json" in sys.argv else None
WINDOW = 120.0


def ts_iso(s):
    m = re.match(r'(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(Z|[+-]\d\d:?\d\d)?', (s or "").strip())
    if not m:
        return None
    t = datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
    if m.group(2):
        t += float("0" + m.group(2)[:10])
    tz = m.group(3) or "Z"
    if tz != "Z":
        tz = tz.replace(":", "")
        t -= (int(tz[1:3]) * 3600 + int(tz[3:5]) * 60) * (1 if tz[0] == "+" else -1)
    return t


def f(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return None


def kv(p):
    d = {}
    if os.path.exists(p):
        for line in open(p, errors="replace"):
            if "=" in line:
                k, v = line.rstrip("\n").split("=", 1)
                d.setdefault(k.strip(), v.strip())
    return d


def rows(p):
    return list(csv.DictReader(open(p))) if os.path.exists(p) else []


def event_rows(p):
    """events.csv; arm P's marker text "arm P: marker only, nothing written"
    contains a comma (70-v11-trial.sh defect, RUN-REPORT-v11 L-entry), which
    splits the error field in two. Rejoin any row with one field too many."""
    if not os.path.exists(p):
        return []
    rd = list(csv.reader(open(p)))
    hdr, out = rd[0], []
    for r in rd[1:]:
        if len(r) == len(hdr) + 1:
            r = r[:8] + [r[8] + "," + r[9]] + r[10:]
        out.append(dict(zip(hdr, r)))
    return out


def gb(x, nd=2):
    return "NA" if x is None else ("%." + str(nd) + "f") % (x / 1e9)


def fm_lines(d):
    p = os.path.join(d, "fuse-manager.log")
    out = []
    if not os.path.exists(p):
        return out
    for line in open(p, errors="replace"):
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            r = json.loads(line)
        except ValueError:
            continue
        t = ts_iso(r.get("time"))
        if t is not None:
            out.append((t, r.get("msg", ""), r))
    return out


def trial(label, d):
    meta = kv(os.path.join(d, "meta.txt"))
    res = {"label": label, "arm": meta.get("arm"), "queue_size": meta.get("queue_size"), "dir": d}
    low, high = f(meta.get("low_bytes")), f(meta.get("high_bytes"))
    band = high - low if (low and high) else None
    rb0 = f(meta.get("read_begin_epoch"))
    read = open(os.path.join(d, "full-read.txt"), errors="replace").read() if os.path.exists(os.path.join(d, "full-read.txt")) else ""
    m = re.search(r"READ range=\S+ attempted=(\d+) ok=(\d+) err=(\d+) bytes=(\d+) elapsed_s=([\d.]+)", read)
    em = re.search(r"ERRNOS (.*)", read)
    res["ok"] = int(m.group(2)) if m else None
    res["err"] = int(m.group(3)) if m else None
    res["errnos"] = em.group(1) if em else None
    res["elapsed_s"] = f(m.group(5)) if m else None
    mt = open(os.path.join(d, "metrics-after.txt")).read() if os.path.exists(os.path.join(d, "metrics-after.txt")) else ""

    def msum(name):
        s = 0.0; seen = False
        for line in mt.splitlines():
            if line.startswith(name + " ") or line.startswith(name + "{"):
                s += float(line.split()[-1]); seen = True
        return s if seen else 0.0
    res["evicted_bytes"] = msum("stargz_fs_cache_evicted_bytes_total")
    res["evictions"] = msum("stargz_fs_cache_evictions_total")
    res["writes_skipped"] = msum("stargz_fs_cache_writes_skipped_total")
    res["dropped"] = msum("stargz_cache_index_dropped_events_total")
    res["fetch_errors"] = msum("stargz_fs_blob_fetch_errors_total")
    lc = kv(os.path.join(d, "log-counts.txt"))
    res["rescans_started"] = lc.get("rescan_started_fm"); res["rescans_completed"] = lc.get("rescan_complete_fm")
    res["index_commit_enospc"] = lc.get("index_commit_failed_fm"); res["emergency"] = lc.get("emergency_eviction_fm")
    eg = kv(os.path.join(ROOT, label + "-registry", "egress.txt"))
    rbk = kv(os.path.join(ROOT, label + "-registry", "registry-blobs.txt"))
    res["egress_nic"] = f(eg.get("tx_delta_bytes")); res["egress_log"] = f(rbk.get("total_response_bytes"))
    res["flags"] = sorted(x for x in os.listdir(d) if x.startswith("FLAG-"))

    fm = [x for x in fm_lines(d)]
    recon = [(t, f(r.get("partition_used")), f(r.get("index_total")), f(r.get("non_cache"))) for t, msg, r in fm if "reconciled against the filesystem" in msg]
    rstart = [(t, f(r.get("dropped")), f(r.get("filesystem_bytes")), f(r.get("index_bytes"))) for t, msg, r in fm if "rescanning the cache tree" in msg]
    rdone = [(t, f(r.get("duration")), f(r.get("index_bytes"))) for t, msg, r in fm if "reconciliation rescan complete" in msg]
    res["reconciliations"] = [{"t_rel": (t - rb0) if rb0 else None, "partition_used": pu, "index_total": it, "non_cache": nc} for t, pu, it, nc in recon]
    res["rescans"] = [{"t_rel": (t - rb0) if rb0 else None, "dropped": dr, "fs": fsb, "index": ib} for t, dr, fsb, ib in rstart]

    fmr = rows(os.path.join(d, "fast-metrics.csv"))
    for r in fmr:
        r["_t"] = f(r["ts_epoch"])
    fdu = rows(os.path.join(d, "fast-du.csv"))
    for r in fdu:
        r["_t"] = (f(r["t_begin"]) + f(r["t_end"])) / 2 if f(r["t_begin"]) and f(r["t_end"]) else None
        r["_te"] = f(r["t_end"]); r["_du"] = f(r["du_total"])
    smp = rows(os.path.join(d, "sampler.csv"))
    for r in smp:
        r["_t"] = f(r["ts"]); r["_du"] = f(r["du_total"])

    def last_before(lst, t, key="_t"):
        c = [r for r in lst if r.get(key) is not None and r[key] <= t]
        return c[-1] if c else None

    def first_after(lst, t, key="_t"):
        c = [r for r in lst if r.get(key) is not None and r[key] >= t]
        return c[0] if c else None

    du_series = [(r["_t"], r["_du"], "fast-du.csv") for r in fdu if r["_t"] and r["_du"] is not None] + \
                [(r["_t"], r["_du"], "sampler.csv") for r in smp if r["_t"] and r["_du"] is not None]
    du_series.sort()

    evs = []
    for e in event_rows(os.path.join(d, "events.csv")):
        s, en = f(e["start_epoch"]), f(e["end_epoch"])
        ev = {"event": e["event"], "size": f(e["size_bytes"]), "written": e.get("written"), "forced": e.get("forced"),
              "achieved": f(e["achieved_bytes"]), "rc": e["rc"], "error": e["error"]}
        if s is None:
            ev["note"] = e["error"]; evs.append(ev); continue
        ev["t_rel"] = s - rb0 if rb0 else None
        # lossiness
        pre = last_before(fmr, s)
        dpre = f(pre["dropped"]) if pre else None
        rs_before = [x for x in rstart if x[0] <= s]
        base = rs_before[-1][1] if rs_before else 0.0
        ev["dropped_at_event"] = dpre
        ev["dropped_at_last_recon"] = base
        ev["lossy_by"] = (dpre - base) if dpre is not None else None
        ev["lossy"] = (dpre is not None and dpre > base)
        rc_before = [x for x in recon if x[0] <= s]
        ev["s_since_recon"] = (s - rc_before[-1][0]) if rc_before else None
        ev["noncache_before"] = rc_before[-1][3] if rc_before else None
        # pressure minus du, immediately before and after
        dpre_r = last_before([r for r in fdu if r["_te"]], s, "_te")
        dpost_r = first_after([r for r in fdu if r["_t"]], en, "_t")
        ppost = first_after(fmr, en)
        ev["pressure_before"] = f(pre["pressure"]) if pre else None
        ev["pressure_after"] = f(ppost["pressure"]) if ppost else None
        ev["du_before"] = dpre_r["_du"] if dpre_r else None
        ev["du_after"] = dpost_r["_du"] if dpost_r else None
        ev["p_minus_du_before"] = (ev["pressure_before"] - ev["du_before"]) if ev["pressure_before"] is not None and ev["du_before"] is not None else None
        ev["p_minus_du_after"] = (ev["pressure_after"] - ev["du_after"]) if ev["pressure_after"] is not None and ev["du_after"] is not None else None
        win_p = [f(r["pressure"]) for r in fmr if r["_t"] and en <= r["_t"] <= en + 30 and f(r["pressure"]) is not None]
        ev["pressure_max_30s"] = max(win_p) if win_p else None
        ev["pressure_rise_max_30s"] = (ev["pressure_max_30s"] - ev["pressure_before"]) if win_p and ev["pressure_before"] is not None else None
        # next rescan
        nxt = [x for x in rstart if x[0] >= s]
        if nxt:
            t_rs = nxt[0][0]
            ev["rescan_start_after_s"] = t_rs - s
            dn = [x for x in rdone if x[0] >= t_rs]
            ev["rescan_duration_s"] = (dn[0][1] / 1e9) if dn and dn[0][1] is not None else None
            rc_after = [x for x in recon if x[0] >= t_rs]
            ev["noncache_after"] = rc_after[0][3] if rc_after else None
            ev["noncache_delta"] = (ev["noncache_after"] - ev["noncache_before"]) if rc_after and ev["noncache_before"] is not None else None
            ev["rescan_trigger_fs_minus_index"] = (nxt[0][2] - nxt[0][3]) if nxt[0][2] is not None and nxt[0][3] is not None else None
        # du window
        w = [(t, v, src) for t, v, src in du_series if s <= t <= s + WINDOW]
        if w:
            mn = min(w, key=lambda x: x[1])
            ev["du_min"] = mn[1]; ev["du_min_at_s"] = mn[0] - s; ev["du_min_src"] = mn[2]
            ev["du_max"] = max(v for _, v, _ in w)
            ev["over_eviction"] = max(0.0, low - mn[1]) if low else None
            back = [(t, v) for t, v, _ in du_series if t >= mn[0] and v >= low] if low else []
            if mn[1] >= (low or 0):
                ev["back_at_low_s"] = 0.0
            else:
                ev["back_at_low_s"] = (back[0][0] - s) if back else None
            ev["du_window_samples"] = len(w)
        a = last_before(fmr, s); b = last_before(fmr, s + WINDOW)
        ev["evicted_in_window"] = (f(b["evicted_bytes"]) - f(a["evicted_bytes"])) if a and b else None
        evs.append(ev)
    res["events"] = evs
    # P7: du floor after first reaching low; longest spell below 10 GB
    if low:
        reached = [t for t, v, _ in du_series if v >= low]
        if reached:
            after = [v for t, v, _ in du_series if t >= reached[0]]
            res["du_min_after_low"] = min(after) if after else None
        spell = best = 0.0; prev = None
        t_low = reached[0] if reached else float("inf")
        for t, v, _ in du_series:
            if t < t_low:
                continue
            if v < 10e9:
                spell = spell + (t - prev if prev is not None else 0.0)
                best = max(best, spell)
            else:
                spell = 0.0
            prev = t
        res["longest_below_10GB_s"] = best  # counted only after du first reached low
    return res


def fmt(x, kind="gb"):
    if x is None:
        return "NA"
    if kind == "gb":
        return gb(x)
    if kind == "s":
        return "%.0f" % x
    if kind == "s1":
        return "%.1f" % x
    return str(x)


labels = sorted(x for x in os.listdir(ROOT) if os.path.isdir(os.path.join(ROOT, x)) and not x.endswith("-registry"))
allres = []
for lab in labels:
    try:
        allres.append(trial(lab, os.path.join(ROOT, lab)))
    except Exception as e:
        print("trial %s: analysis failed: %r" % (lab, e))

print("TRIALS  (sources: full-read.txt, metrics-after.txt, log-counts.txt, ../<label>-registry/egress.txt + registry-blobs.txt)")
print("label | arm | queue | ok/280 | err | errnos | elapsed_s | egress_log_GB | egress_nic_GB | evicted_GB | evictions | dropped | rescans start/done | writes_skipped | idx_commit_ENOSPC | emergency | du_min_after_low_GB | longest_<10GB_s | flags")
for r in allres:
    print(" | ".join(str(x) for x in (r["label"], r["arm"], r["queue_size"], r["ok"], r["err"], r["errnos"], fmt(r["elapsed_s"], "s1"),
          gb(r["egress_log"], 3), gb(r["egress_nic"], 3), gb(r["evicted_bytes"]), "%.0f" % r["evictions"], "%.0f" % r["dropped"],
          "%s/%s" % (r["rescans_started"], r["rescans_completed"]), "%.0f" % r["writes_skipped"], r["index_commit_enospc"], r["emergency"],
          gb(r.get("du_min_after_low")), fmt(r.get("longest_below_10GB_s"), "s"), ",".join(r["flags"]) or "-")))
print()
print("RECONCILIATIONS  (source: fuse-manager.log 'reconciled against the filesystem'; rescan starts carry fs/index/dropped)")
for r in allres:
    print("%s: " % r["label"] + "; ".join("+%.0fs nc=%s it=%s pu=%s" % (x["t_rel"], gb(x["non_cache"]), gb(x["index_total"]), gb(x["partition_used"])) for x in r["reconciliations"] if x["t_rel"] is not None))
    print("   rescan starts: " + ("; ".join("+%.0fs fs=%s idx=%s dropped=%.0f" % (x["t_rel"], gb(x["fs"]), gb(x["index"]), x["dropped"] or 0) for x in r["rescans"] if x["t_rel"] is not None) or "none"))
print()
print("EVENTS  (sources: events.csv, fast-metrics.csv, fast-du.csv, sampler.csv, fuse-manager.log)")
hdr = ("trial", "event", "at_s", "written", "forced", "lossy(by)", "s_since_recon", "p-du_before", "p-du_after", "p_rise_max30",
       "rescan_after_s", "rescan_dur_s", "nc_before", "nc_after", "nc_delta", "du_min(at_s,src)", "du_max", "over_evict", "back_at_low_s", "evicted_120s")
print(" | ".join(hdr))
for r in allres:
    for e in r["events"]:
        if "t_rel" not in e:
            print(" | ".join((r["label"], e["event"], "NOT ISSUED: " + str(e.get("note")))))
            continue
        print(" | ".join(str(x) for x in (
            r["label"], e["event"], fmt(e["t_rel"], "s"), e["written"], e["forced"],
            "%s(%s)" % ("yes" if e["lossy"] else "no", "%.0f" % e["lossy_by"] if e["lossy_by"] is not None else "NA"),
            fmt(e["s_since_recon"], "s"), gb(e["p_minus_du_before"]), gb(e["p_minus_du_after"]), gb(e["pressure_rise_max_30s"]),
            fmt(e.get("rescan_start_after_s"), "s1"), fmt(e.get("rescan_duration_s"), "s1"),
            gb(e["noncache_before"]), gb(e.get("noncache_after")), gb(e.get("noncache_delta")),
            "%s(%s,%s)" % (gb(e.get("du_min")), fmt(e.get("du_min_at_s"), "s"), e.get("du_min_src", "NA")),
            gb(e.get("du_max")), gb(e.get("over_eviction")), fmt(e.get("back_at_low_s"), "s"), gb(e.get("evicted_in_window")))))
if JSON_OUT:
    json.dump(allres, open(JSON_OUT, "w"), indent=1, default=str)
