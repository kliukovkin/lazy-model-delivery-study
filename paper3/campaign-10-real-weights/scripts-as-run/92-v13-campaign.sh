#!/usr/bin/env bash
# Campaign X (v13) driver, WORKSTATION side. Runs after 89-v13-bringup.sh.
#   IMAGES.env from the registry build record -> push harness -> smoke (one shard,
#   OLD) -> the six trials in the pre-registered order, no reordering. Before each
#   trial the projected end (now + mean trial time so far, 1500 s before the first,
#   + 10 min teardown margin) is checked against the 5 h cap from SESSION-START;
#   the first trial that would cross it and every trial after it are dropped.
#   Then 99-aws-lifecycle.sh down + verify. 63-v10-capwatch.sh (CAP_S=18000)
#   enforces the cap independently.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TL="${HERE}/../TIMELINE.txt"
log() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "${TL}" >&2; }
S0=$(awk -F'epoch=' '/epoch=/{print $2}' "${HERE}/../SESSION-START.txt")
CAP=$(( S0 + 18000 ))
since() { echo $(( $(date +%s) - S0 )); }
# shellcheck disable=SC1091
. "${HERE}/../hosts.env"

TRIALS=(
  "X-up-free|BIN=UP PREFILL=0"
  "X-up-full|BIN=UP PREFILL=90"
  "X-old-full|BIN=OLD PREFILL=90 BUDGET=80000000000"
  "X-old-b50-1|BIN=OLD PREFILL=0 BUDGET=50000000000"
  "X-old-b50-2|BIN=OLD PREFILL=0 BUDGET=50000000000"
  "X-new-b50|BIN=NEW PREFILL=0 BUDGET=50000000000"
)
analyse() { python3 -I "${HERE}/93-v13-analyse.py" "${HERE}/../results/v13" --json "${HERE}/../results/v13/V13-RESULT.json" > "${HERE}/../results/v13/V13-RESULT.txt" 2>&1 || true; }

M=$(awk -F= '/^model_image=/{print $2}' "${HERE}/../IMAGES.txt")
L=$(awk -F= '/^loader_image=/{print $2}' "${HERE}/../IMAGES.txt")
{ echo "MODEL_IMG=${M/localhost:5000/${REG_PRIV}:5000}"; echo "LOADER_IMG=${L/localhost:5000/${REG_PRIV}:5000}"; } > "${HERE}/IMAGES.env"
log "campaign: IMAGES.env: $(tr '\n' ' ' < "${HERE}/IMAGES.env")"
log "campaign: re-pushing the harness as it stands now"
"${HERE}/push.sh" reg 2>/dev/null; "${HERE}/push.sh" node1 2>/dev/null

log "campaign: smoke (one shard, OLD) at +$(since)s"
"${HERE}/90-v13-trial.sh" run smoke-old BIN=OLD PREFILL=0 BUDGET=80000000000 SHARDS=0:1 || true
if ! grep -q '"kind": "summary", "shards": 1, "loaded": 1' "${HERE}/../results/v13/smoke-old/loader.jsonl" 2>/dev/null; then
  log "campaign: smoke FAILED; no trial is run"
  "${HERE}/99-aws-lifecycle.sh" down 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY.txt"; exit 1
fi

DURS=(); DROPPED=()
for t in "${TRIALS[@]}"; do
  lab="${t%%|*}"; prm="${t#*|}"
  if [ "${#DROPPED[@]}" -gt 0 ]; then DROPPED+=("${lab}"); continue; fi
  est=1500
  if [ "${#DURS[@]}" -gt 0 ]; then tot=0; for d in "${DURS[@]}"; do tot=$(( tot + d )); done; est=$(( tot / ${#DURS[@]} )); fi
  if [ $(( $(date +%s) + est + 600 )) -gt "${CAP}" ]; then
    log "campaign: ${lab} would end past the cap (+$(since)s now, est ${est}s); dropping it and everything after it"
    DROPPED+=("${lab}"); continue
  fi
  a0=$(date +%s)
  log "campaign: ${lab} at +$(since)s (${prm})"
  # shellcheck disable=SC2086
  "${HERE}/90-v13-trial.sh" run "${lab}" ${prm} || log "${lab} returned non-zero"
  DURS+=($(( $(date +%s) - a0 )))
  analyse
done
[ "${#DROPPED[@]}" -gt 0 ] && log "campaign: dropped by the cap: ${DROPPED[*]}"
log "campaign: trials done at +$(since)s; tearing down"
"${HERE}/99-aws-lifecycle.sh" down 2>&1 | tee "${HERE}/../TEARDOWN-VERIFY.txt"
log "campaign: teardown done at +$(since)s"
