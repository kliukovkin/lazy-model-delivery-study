#!/usr/bin/env python3
"""Campaign IX (v12) analysis: helpers and per-event logic carried from 71-v11-analyse.py.

  84-v12-analyse.py <results/v12> [--json out.json]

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




# =============================================================== v12 additions
import gzip


def read_probe(p):
    t = open(p, errors="replace").read() if os.path.exists(p) else ""
    m = re.search(r"READ range=\S+ attempted=(\d+) ok=(\d+) err=(\d+) bytes=(\d+) elapsed_s=([\d.]+)", t)
    e = re.search(r"ERRNOS (.*)", t)
    if not m:
        return None
    return {"attempted": int(m.group(1)), "ok": int(m.group(2)), "err": int(m.group(3)), "bytes": int(m.group(4)),
            "elapsed_s": float(m.group(5)), "errnos": e.group(1) if e else None}


def access_log_windows(label, wins):
    """bytes written by the registry, per named [a, b) epoch window, from the access-log slice."""
    p = os.path.join(ROOT, label + "-registry", "registry-access.log.gz")
    out = {k: 0 for k in wins}
    if not os.path.exists(p):
        return None
    for line in gzip.open(p, "rt", errors="replace"):
        if "response completed" not in line:
            continue
        tm = re.search(r'time="([^"]+)"', line); w = re.search(r'http\.response\.written=(\d+)', line)
        if not (tm and w):
            continue
        t = ts_iso(tm.group(1))
        for k, (a, b) in wins.items():
            if a is not None and b is not None and a <= t < b:
                out[k] += int(w.group(1))
    return out


def nic_at(rowsn, t):
    prev = None
    for r in rowsn:
        if r[0] >= t:
            if prev is None:
                return r[1]
            a, b = prev, r
            return a[1] + (b[1] - a[1]) * (t - a[0]) / (b[0] - a[0]) if b[0] > a[0] else b[1]
        prev = r
    return prev[1] if prev else None


ACTIVE = {"read", "E1", "E2", "E3a", "E3b", "after-events", "phase1-end", "phase2"}


def trial12(label, d):
    res = trial(label, d)
    meta = kv(os.path.join(d, "meta.txt"))
    res["bin"] = meta.get("bin"); res["part"] = label.split("-")[0]
    res["root"] = meta.get("root"); res["filler"] = meta.get("filler"); res["queue_size"] = meta.get("queue_size")
    res["budget"] = f(meta.get("budget_bytes"))
    ba = kv(os.path.join(d, "binary-assert.txt"))
    g = lambda k: (ba.get(k) or "").split(" ")[0]
    res["binary_ok"] = bool(ba) and g("want_grpc_sha256") == g("running_grpc_sha256") and g("want_fm_sha256") == g("running_fm_sha256") \
        and ba.get("provenance_sha") == ba.get("want_commit")
    res["running_fm_sha256"] = g("running_fm_sha256")
    res["p1"] = read_probe(os.path.join(d, "full-read.txt"))
    res["p2"] = read_probe(os.path.join(d, "phase2-read.txt"))
    rb0 = f(meta.get("read_begin_epoch")); p1e = f(meta.get("p1_end_epoch")); p2b = f(meta.get("p2_begin_epoch")); p2e = f(meta.get("p2_end_epoch"))
    eg = kv(os.path.join(ROOT, label + "-registry", "egress.txt"))
    wb = f(eg.get("window_begin_epoch")); we = f(eg.get("window_end_epoch"))
    wins = {"p1": (wb, p1e + 10 if p1e else None), "gap": (p1e + 10 if p1e else None, p2b), "p2": (p2b, p2e + 10 if p2e else None),
            "after": (p2e + 10 if p2e else (p1e + 10 if p1e else None), we)}
    res["egress_log_phase"] = access_log_windows(label, wins)
    nrows = []
    np_ = os.path.join(ROOT, label + "-registry", "nic.csv")
    if os.path.exists(np_):
        for r in rows(np_):
            a, b = f(r.get("ts_epoch")), f(r.get("tx_bytes"))
            if a is not None and b is not None:
                nrows.append((a, b))
    res["egress_nic_phase"] = {k: (nic_at(nrows, b) - nic_at(nrows, a)) if nrows and a and b else None for k, (a, b) in wins.items()}
    mp1 = os.path.join(d, "metrics-after-phase1.txt")
    res["dropped_p1"] = None
    if os.path.exists(mp1):
        for line in open(mp1):
            if line.startswith("stargz_cache_index_dropped_events_total "):
                res["dropped_p1"] = float(line.split()[-1])
    dp = os.path.join(d, "du-after-phase1.txt")
    res["du_end_p1"] = None
    if os.path.exists(dp):
        x = open(dp).read().split()
        if len(x) >= 2:
            res["du_end_p1"] = float(x[0]) + float(x[1])
    low = f(meta.get("low_bytes"))
    # du series (fast-du + sampler), phase 1 only
    ser = []
    for r in rows(os.path.join(d, "fast-du.csv")):
        a, b, v = f(r.get("t_begin")), f(r.get("t_end")), f(r.get("du_total"))
        if a and b and v is not None:
            ser.append(((a + b) / 2, v, "fast-du.csv"))
    for r in rows(os.path.join(d, "sampler.csv")):
        a, v = f(r.get("ts")), f(r.get("du_total"))
        if a and v is not None:
            ser.append((a, v, "sampler.csv"))
    ser.sort()
    e3b = next((e for e in res["events"] if e["event"] == "E3b" and "t_rel" in e), None)
    res["e3b_rel"] = e3b["t_rel"] if e3b else None
    res["under_longest_s"] = None; res["under_spans"] = []
    if e3b and low and rb0 and p1e:
        t3 = rb0 + e3b["t_rel"]
        s = [(t, v) for t, v, _ in ser if t3 <= t <= p1e]
        best = 0.0; start = None; last = None
        for t, v in s:
            if v < low - 1e9:
                if start is None:
                    start = t
                last = t
            else:
                if start is not None:
                    span = t - start
                    res["under_spans"].append((start - rb0, span)); best = max(best, span); start = None
        if start is not None:
            span = p1e - start
            res["under_spans"].append((start - rb0, span)); best = max(best, span)
        res["under_longest_s"] = best
        nxt = [x for x in res["rescans"] if x["t_rel"] is not None and x["t_rel"] >= e3b["t_rel"]]
        res["e3b_to_rescan_s"] = (nxt[0]["t_rel"] - e3b["t_rel"]) if nxt else None
        rc = [x for x in res["reconciliations"] if x["t_rel"] is not None and x["t_rel"] <= e3b["t_rel"]]
        res["e3b_since_recon_s"] = (e3b["t_rel"] - rc[-1]["t_rel"]) if rc else None
        back = [t for t, v in s if v >= low and t > t3]
        dmin = min((v for t, v in s if t <= t3 + 120), default=None)
        res["e3b_du_min_120"] = dmin
        res["e3b_back_at_low_s"] = None if dmin is None else (0.0 if dmin >= low else ((min(t for t in back if t > [tt for tt, vv in s if vv == dmin][0]) - t3) if [t for t in back if t > [tt for tt, vv in s if vv == dmin][0]] else None))
    # writer publish gaps (continuous 2 s metrics sampler)
    fmr = rows(os.path.join(d, "fast-metrics.csv"))
    gaps = []; i = 0
    while i < len(fmr):
        j = i
        key = lambda r: (r.get("pressure"), r.get("metric_bytes"), r.get("evictions"))
        while j + 1 < len(fmr) and key(fmr[j + 1]) == key(fmr[i]):
            j += 1
        a, b = f(fmr[i]["ts_epoch"]), f(fmr[j]["ts_epoch"])
        if a and b and b - a > 10 and fmr[i].get("step") in ACTIVE:
            dd = (f(fmr[j]["dropped"]) or 0) - (f(fmr[i]["dropped"]) or 0)
            gaps.append({"start_rel": a - rb0 if rb0 else None, "len_s": b - a, "dropped_increase": dd, "step": fmr[i].get("step"), "pressure": fmr[i].get("pressure")})
        i = j + 1
    res["writer_gaps"] = gaps
    # df maximum of the cache partition (P9)
    dfmax = 0.0
    for r in rows(os.path.join(d, "sampler.csv")) + fmr:
        v = f(r.get("df_cache_used"))
        if v and v > dfmax:
            dfmax = v
    res["df_cache_max"] = dfmax
    nc0 = res["reconciliations"][0]["non_cache"] if res["reconciliations"] else None
    res["p9_limit"] = (res["budget"] + nc0 + 5e9) if (res["budget"] and nc0 is not None) else None
    # outage
    op = os.path.join(d, "outage.txt")
    res["outage"] = [l.strip() for l in open(op)] if os.path.exists(op) else None
    # G1 correlation
    sp = os.path.join(d, "g1-strace-slow.txt")
    if os.path.exists(sp) and rb0:
        day = datetime.fromtimestamp(rb0, timezone.utc).strftime("%Y-%m-%d")
        calls = []
        for line in open(sp, errors="replace"):
            m = re.match(r'\s*(?:\[pid\s+)?(\d+)\]?\s+(\d\d:\d\d:\d\d\.\d+)\s+(\w+)\(.*<([\d.]+)>\s*$', line)
            if m:
                t = ts_iso(day + "T" + m.group(2) + "Z")
                calls.append((t, m.group(3), float(m.group(4))))
        io = []
        ip = os.path.join(d, "g1-iostat.txt")
        if os.path.exists(ip):
            cur = None; hdr = None
            for line in open(ip, errors="replace"):
                ts = re.match(r'(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)', line.strip())
                if ts:
                    cur = ts_iso(ts.group(1) + "Z") if not re.search(r'[+-]\d{4}$', line.strip()) else ts_iso(line.strip().replace(" ", ""))
                    continue
                if line.startswith("Device"):
                    hdr = line.split(); continue
                if hdr and cur and line.split() and line.split()[0].startswith("nvme"):
                    vals = dict(zip(hdr, line.split()))
                    io.append((cur, f(vals.get("%util")), f(vals.get("w_await")), f(vals.get("aqu-sz"))))
        for gp in gaps:
            a = rb0 + gp["start_rel"]; b = a + gp["len_s"]
            cc = [c for c in calls if a - 2 <= c[0] - c[2] <= b + 2]
            gp["strace_calls_ge_0.1s"] = len(cc)
            gp["strace_max_call"] = max(cc, key=lambda c: c[2]) if cc else None
            ii = [x for x in io if a <= x[0] <= b]
            gp["iostat_max_util"] = max((x[1] or 0 for x in ii), default=None)
            gp["iostat_max_w_await"] = max((x[2] or 0 for x in ii), default=None)
        res["g1_slow_calls"] = len(calls)
        res["g1_slowest"] = sorted(calls, key=lambda c: -c[2])[:5]
    return res


labels = sorted(x for x in os.listdir(ROOT) if os.path.isdir(os.path.join(ROOT, x)) and not x.endswith("-registry") and not x.endswith("-INVALID"))
ORDER = ["smoke-old", "smoke-new", "A-old-1", "A-new-1", "A-ctl-new", "A-new-2", "A-old-2", "A-new-3", "B-old-2", "B-old-3",
         "D-ctl-old", "D-new-1", "D-old-1", "D-ctl-new", "D-new-2", "G1"]
labels.sort(key=lambda x: (ORDER.index(x) if x in ORDER else 99, x))
allres = []
for lab in labels:
    try:
        allres.append(trial12(lab, os.path.join(ROOT, lab)))
    except Exception as e:
        print("trial %s: analysis failed: %r" % (lab, e))


def pr(x, kind="gb"):
    return fmt(x, kind)


print("TRIALS  (sources: meta.txt, binary-assert.txt, full-read.txt, phase2-read.txt, metrics-after(-phase1).txt, log-counts.txt, du-after-phase1.txt, sampler.csv, fast-du.csv, FLAG-*.txt)")
print("label | bin | binary_ok | root | queue | filler | p1 ok/att err | p1 s | p2 ok/att err | p2 s | dropped_p1 | dropped_end | rescans | du_min_after_low | du_end_p1 | under_longest_s (after E3b, du<low-1GB) | E3b->rescan_s | df_cache_max / P9 limit | flags")
for r in allres:
    p1, p2 = r["p1"], r["p2"]
    print(" | ".join(str(x) for x in (r["label"], r["bin"], r["binary_ok"], r["root"], r["queue_size"], r["filler"],
          "%d/%d %d" % (p1["ok"], p1["attempted"], p1["err"]) if p1 else "NA", pr(p1["elapsed_s"], "s1") if p1 else "NA",
          "%d/%d %d" % (p2["ok"], p2["attempted"], p2["err"]) if p2 else "-", pr(p2["elapsed_s"], "s1") if p2 else "-",
          "%.0f" % r["dropped_p1"] if r["dropped_p1"] is not None else "NA", "%.0f" % r["dropped"],
          "%s/%s" % (r["rescans_started"], r["rescans_completed"]), gb(r.get("du_min_after_low")), gb(r["du_end_p1"]),
          pr(r["under_longest_s"], "s"), pr(r.get("e3b_to_rescan_s"), "s1"), "%s / %s" % (gb(r["df_cache_max"]), gb(r["p9_limit"])),
          ",".join(r["flags"]) or "-")))
print()
print("EGRESS PER PHASE  (registry-access.log.gz by time window; NIC from nic.csv; windows: p1 = trial start .. p1 end + 10 s, gap, p2 = p2 begin .. p2 end + 10 s, after)")
print("label | log p1 GB | log gap GB | log p2 GB | log after GB | nic p1 GB | nic p2 GB | total log GB | total NIC GB | evicted GB")
for r in allres:
    lg, nc = r["egress_log_phase"] or {}, r["egress_nic_phase"] or {}
    print(" | ".join(str(x) for x in (r["label"], gb(lg.get("p1"), 3), gb(lg.get("gap"), 3), gb(lg.get("p2"), 3), gb(lg.get("after"), 3),
          gb(nc.get("p1"), 3), gb(nc.get("p2"), 3), gb(r["egress_log"], 3), gb(r["egress_nic"], 3), gb(r["evicted_bytes"]))))
print()
print("RECONCILIATIONS AND RESCANS  (source: fuse-manager.log)")
for r in allres:
    print("%s: " % r["label"] + "; ".join("+%.0fs nc=%s it=%s pu=%s" % (x["t_rel"], gb(x["non_cache"]), gb(x["index_total"]), gb(x["partition_used"])) for x in r["reconciliations"] if x["t_rel"] is not None))
    print("   rescan starts (trigger fs / index, dropped): " + ("; ".join("+%.0fs fs=%s idx=%s dropped=%.0f" % (x["t_rel"], gb(x["fs"]), gb(x["index"]), x["dropped"] or 0) for x in r["rescans"] if x["t_rel"] is not None) or "none"))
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
print()
print("UNDER-OCCUPANCY SPANS after E3b (du < low - 1 GB; start s after read start, length s)  (sampler.csv + fast-du.csv)")
for r in allres:
    if r.get("e3b_rel") is not None:
        print("%s: E3b at +%.0fs, %s s after last reconciliation; du min in 120 s %s GB; back at low %s s; spans: %s" % (
            r["label"], r["e3b_rel"], pr(r.get("e3b_since_recon_s"), "s"), gb(r.get("e3b_du_min_120")), pr(r.get("e3b_back_at_low_s"), "s"),
            "; ".join("+%.0f for %.0f" % s for s in r["under_spans"]) or "none"))
print()
print("WRITER PUBLISH GAPS > 10 s  (fast-metrics.csv: pressure, index bytes and eviction count all unchanged; G1 columns from g1-strace-slow.txt, g1-iostat.txt)")
for r in allres:
    for gp in r["writer_gaps"]:
        extra = ""
        if "strace_calls_ge_0.1s" in gp:
            mc = gp["strace_max_call"]
            extra = " | strace calls >=0.1s: %d, longest %s | iostat max %%util %s, max w_await %s ms" % (
                gp["strace_calls_ge_0.1s"], ("%s %.3fs" % (mc[1], mc[2])) if mc else "none", gp["iostat_max_util"], gp["iostat_max_w_await"])
        print("%s | +%.0fs | %.0f s | dropped +%.0f | step %s%s" % (r["label"], gp["start_rel"], gp["len_s"], gp["dropped_increase"], gp["step"], extra))
print()
for r in allres:
    if r.get("outage"):
        print("OUTAGE CHECK  (%s/outage.txt)" % r["label"])
        for l in r["outage"]:
            print("   " + l)
    if r.get("g1_slow_calls") is not None:
        print("G1: strace calls >= 0.1 s: %d; slowest: %s" % (r["g1_slow_calls"], r["g1_slowest"]))
if JSON_OUT:
    json.dump(allres, open(JSON_OUT, "w"), indent=1, default=str)
