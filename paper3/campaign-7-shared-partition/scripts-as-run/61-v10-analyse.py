#!/usr/bin/env python3
"""Campaign VII (v10) analysis. Reads results/v10/<label>/ bundles and the
registry slices next to them, and prints per-trial and per-filler-step facts.

  61-v10-analyse.py <results/v10>

Per step window = [step start, next step start) or [step start, end of sampling).
Lossy at a step = dropped updates at the step's pre-snapshot exceed the drop
count recorded by the most recent rescan that started before the step (0 for
a process that has not rescanned: hard_reset starts a fresh one).
"""
import csv, json, os, re, sys
from datetime import datetime, timezone

ROOT = sys.argv[1]


def ts_of_iso(s):
    s = s.strip()
    m = re.match(r'(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?(Z|[+-]\d\d:?\d\d)?', s)
    if not m:
        return None
    base = datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S")
    frac = float("0" + (m.group(2) or ".0")[:10]) if m.group(2) else 0.0
    tz = m.group(3) or "Z"
    off = 0
    if tz != "Z":
        tz = tz.replace(":", "")
        off = (int(tz[1:3]) * 3600 + int(tz[3:5]) * 60) * (1 if tz[0] == "+" else -1)
    return base.replace(tzinfo=timezone.utc).timestamp() + frac - off


def kv(path):
    d = {}
    if os.path.exists(path):
        for line in open(path, errors="replace"):
            if "=" in line:
                k, v = line.rstrip("\n").split("=", 1)
                d.setdefault(k.strip(), v.strip())
    return d


def fnum(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return None


def fm_events(path):
    """(epoch, msg, record) for every JSON line of fuse-manager.log."""
    out = []
    if not os.path.exists(path):
        return out
    for line in open(path, errors="replace"):
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            r = json.loads(line)
        except ValueError:
            continue
        t = ts_of_iso(r.get("time", ""))
        if t is not None:
            out.append((t, r.get("msg", ""), r))
    return out


def journal_events(path):
    out = []
    if not os.path.exists(path):
        return out
    for line in open(path, errors="replace"):
        t = ts_of_iso(line.split(" ", 1)[0])
        if t is not None:
            out.append((t, line))
    return out


def gb(x):
    return "NA" if x is None else "%.2f" % (x / 1e9)


def analyse(label, d):
    meta = kv(os.path.join(d, "meta.txt"))
    read = open(os.path.join(d, "full-read.txt"), errors="replace").read() if os.path.exists(os.path.join(d, "full-read.txt")) else ""
    m = re.search(r"READ range=\S+ attempted=(\d+) ok=(\d+) err=(\d+) bytes=(\d+) elapsed_s=([\d.]+)", read)
    errnos = re.search(r"ERRNOS (.*)", read)
    rows = list(csv.DictReader(open(os.path.join(d, "sampler.csv"))))
    for r in rows:
        r["_t"] = fnum(r["ts"])
    steps = list(csv.DictReader(open(os.path.join(d, "steps.csv"))))
    snaps = list(csv.DictReader(open(os.path.join(d, "step-snaps.csv"))))
    fm = fm_events(os.path.join(d, "fuse-manager.log"))
    jp = os.path.join(d, "journal-stargz-iso.txt")
    jn = journal_events(jp if os.path.exists(jp) else os.path.join(d, "journal-stargz.txt"))
    reg = kv(os.path.join(ROOT, label + "-registry", "egress.txt"))
    regb = kv(os.path.join(ROOT, label + "-registry", "registry-blobs.txt"))

    print("=" * 100)
    print("trial %s  arm %s  filler %s" % (label, meta.get("arm"), meta.get("filler")))
    if m:
        print("read: attempted=%s ok=%s err=%s bytes=%s elapsed_s=%s  errnos=%s" % (
            m.group(1), m.group(2), m.group(3), m.group(4), m.group(5), errnos.group(1) if errnos else "?"))
    else:
        print("read: NO READ LINE")
    print("read_s(driver)=%s deploy_to_ready_s=%s pod_phase_at_end=%s restarts=%s" % (
        meta.get("read_s"), meta.get("deploy_to_ready_s"), meta.get("pod_phase_at_end"), meta.get("pod_restarts_at_end")))
    txd = fnum(reg.get("tx_delta_bytes"))
    print("registry egress: NIC tx_delta=%s GB  access-log response bytes=%s GB" % (gb(txd), regb.get("total_response_GB", "NA")))

    rb0 = fnum(meta.get("read_begin_epoch"))
    rb1 = fnum(meta.get("read_end_epoch"))
    end_t = rows[-1]["_t"] if rows else None
    rescans_started = [(t, r.get("dropped", 0)) for t, msg, r in fm if "rescanning the cache tree" in msg]
    rescans_done = [t for t, msg, r in fm if "reconciliation rescan complete" in msg]
    reconciled = [(t, r.get("non_cache"), r.get("index_total"), r.get("partition_used")) for t, msg, r in fm if "reconciled against the filesystem" in msg]
    emerg = [(t, r.get("bytes")) for t, msg, r in fm if "emergency eviction freed" in msg]
    commit_fail_fm = [(t, str(r.get("error", ""))) for t, msg, r in fm if "failed to commit index updates" in msg]
    commit_fail_j = [t for t, line in jn if "failed to commit index updates" in line]
    nospace_fm = [t for t, msg, r in fm if "no space left" in json.dumps(r).lower()]
    print("rescans started=%d completed=%d  reconciliations(log)=%d  emergency evictions=%d  index-commit failures fm=%d journal=%d  no-space lines fm=%d" % (
        len(rescans_started), len(rescans_done), len(reconciled), len(emerg), len(commit_fail_fm), len(commit_fail_j), len(nospace_fm)))
    for t, nc, it, pu in reconciled:
        print("   reconcile @+%6.0fs non_cache=%s GB index_total=%s GB partition_used=%s GB" % (
            t - rb0 if rb0 else 0, gb(fnum(nc)), gb(fnum(it)), gb(fnum(pu))))

    def snap(phase, pct):
        for s in snaps:
            if s["phase"] == phase and s["step_pct"] == pct:
                return s
        return None

    def at(t):
        best = None
        for r in rows:
            if r["_t"] is not None and r["_t"] <= t:
                best = r
        return best

    print()
    hdr = ("step", "lands@s", "fill_s", "achieved_GB", "lossy", "dropped_pre", "du_pre_GB", "du_post_GB", "du+15", "du+30",
           "du_min_GB(@s)", "du_end_GB", "evict_n", "evict_GB", "rescans", "wskip", "idxENOSPC", "emerg", "df_avail_end_GB")
    print(" | ".join(hdr))
    starts = [fnum(s["start_epoch"]) for s in steps]
    for i, s in enumerate(steps):
        pct = s["pct"]
        st = fnum(s["start_epoch"])
        if st is None:
            print("s%s | NOT EXECUTED: %s" % (pct, s.get("first_error")))
            continue
        nxt = next((x for x in starts[i + 1:] if x is not None), None)
        w1 = nxt if nxt else (end_t if end_t else st)
        pre, post, p15, p30 = snap("pre", pct), snap("post", pct), snap("+15", pct), snap("+30", pct)
        dpre = fnum(pre["dropped"]) if pre else None
        last_rescan = [dr for t, dr in rescans_started if t <= st]
        base = fnum(last_rescan[-1]) if last_rescan else 0.0
        lossy = "yes" if (dpre is not None and dpre > base) else "no"
        win = [r for r in rows if r["_t"] is not None and st <= r["_t"] < w1]
        dus = [(fnum(r["du_total"]), r["_t"]) for r in win if fnum(r["du_total"]) is not None]
        dmin = min(dus) if dus else (None, None)
        r_end = win[-1] if win else at(w1)
        r_start = pre if pre else at(st)

        def delta(col):
            a = fnum(r_start[col]) if r_start else None
            b = fnum(r_end[col]) if r_end else None
            return None if a is None or b is None else b - a
        ev, evb, wsk = delta("evictions"), delta("evicted_bytes"), delta("writes_skipped")
        resc = len([t for t, _ in rescans_started if st <= t < w1])
        idx = len([t for t, _ in commit_fail_fm if st <= t < w1]) + len([t for t in commit_fail_j if st <= t < w1])
        em = len([t for t, _ in emerg if st <= t < w1])
        print(" | ".join(str(x) for x in (
            "s" + pct, "%.0f" % (st - rb0) if rb0 else "?", "%.1f" % (fnum(s["end_epoch"]) - st), gb(fnum(s["achieved_bytes"])), lossy,
            "%.0f" % dpre if dpre is not None else "NA",
            gb(fnum(pre["du_total"])) if pre else "NA", gb(fnum(post["du_total"])) if post else "NA",
            gb(fnum(p15["du_total"])) if p15 else "NA", gb(fnum(p30["du_total"])) if p30 else "NA",
            "%s(@%.0f)" % (gb(dmin[0]), dmin[1] - rb0) if dmin[0] is not None and rb0 else "NA",
            gb(fnum(r_end["du_total"])) if r_end else "NA",
            "%.0f" % ev if ev is not None else "NA", gb(evb), resc,
            "%.0f" % wsk if wsk is not None else "NA", idx, em,
            gb(fnum(r_end["df_cache_avail"])) if r_end else "NA")))
    # whole-trial totals from the sampler
    if rows:
        f, l = rows[0], rows[-1]
        print()
        print("totals over sampling: evictions=%s evicted=%s GB writes_skipped=%s dropped=%s fetch_errors=%s rescans(col)=%s du_max=%s GB du_end=%s GB" % (
            l["evictions"], gb(fnum(l["evicted_bytes"])), l["writes_skipped"], l["dropped"], l["fetch_errors"], l["rescans"],
            gb(max(fnum(r["du_total"]) or 0 for r in rows)), gb(fnum(l["du_total"]))))
        # near-zero spells (P4): consecutive samples with du_total < 1 GB after the first step
        s0 = starts[0] if starts and starts[0] else None
        if s0:
            spell, best = 0, 0
            for r in rows:
                if r["_t"] >= s0:
                    if (fnum(r["du_total"]) or 0) < 1e9:
                        spell += 1; best = max(best, spell)
                    else:
                        spell = 0
            print("longest run of samples with du_total < 1 GB after first step: %d samples (%.0f s)" % (best, best * float(meta.get("sample_s", 15))))


labels = sorted(x for x in os.listdir(ROOT) if os.path.isdir(os.path.join(ROOT, x)) and not x.endswith("-registry"))
for lab in labels:
    try:
        analyse(lab, os.path.join(ROOT, lab))
    except Exception as e:  # keep going: one broken bundle must not hide the others
        print("=" * 100)
        print("trial %s: analysis failed: %r" % (lab, e))
