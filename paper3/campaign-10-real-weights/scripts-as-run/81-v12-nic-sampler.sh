#!/usr/bin/env bash
# Campaign IX (v12), REGISTRY host: 1 s NIC tx counter, so that phase-1 and
# phase-2 egress can be cut from one trial's window by time.
#   81-v12-nic-sampler.sh <iface> <out.csv> <stopfile>
set -u
IFACE="$1"; OUTF="$2"; STOP="$3"
echo "ts_epoch,tx_bytes" > "${OUTF}"
while [ ! -f "${STOP}" ]; do
  printf '%s,%s\n' "$(date +%s.%N)" "$(awk -v i="${IFACE}:" '$1==i {print $10}' /proc/net/dev)" >> "${OUTF}"
  sleep 1
done
