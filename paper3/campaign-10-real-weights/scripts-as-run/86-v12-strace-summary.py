#!/usr/bin/env python3
"""Campaign IX (v12): per-second summary of G1's strace (calls, total and maximum
duration per system call), so the trace can be published: the full
g1-strace.txt.gz is 176 MB and is kept in the private working directory only.

  gzip -dc g1-strace.txt.gz | 86-v12-strace-summary.py > g1-strace-per-second.csv
"""
import collections, re, sys

c = collections.defaultdict(collections.Counter)
mx = collections.defaultdict(float)
tot = collections.defaultdict(float)
rx = re.compile(r"^\d+\s+(\d\d:\d\d:\d\d)\.\d+\s+(\w+)\(.*<([\d.]+)>\s*$")
for line in sys.stdin:
    m = rx.match(line)
    if not m:
        continue
    s, sc, d = m.group(1), m.group(2), float(m.group(3))
    c[s][sc] += 1
    mx[(s, sc)] = max(mx[(s, sc)], d)
    tot[(s, sc)] += d
print("utc_second,syscall,calls,total_s,max_s")
for s in sorted(c):
    for sc, n in sorted(c[s].items()):
        print("%s,%s,%d,%.6f,%.6f" % (s, sc, n, tot[(s, sc)], mx[(s, sc)]))
