#!/bin/bash
# Generates the bundled daily and weekly puzzles:
#   App/Daily/daily-<mode>-<tier>.json   one puzzle per day from DailySchedule.start (Easy, Hard, Fiendish)
#   App/Daily/weekly-<mode>-nightmare.json  one puzzle per week, weeks starting Monday 14 Dec 2026
# Deterministic: the same seeds always give the same files.
# Usage: scripts/make-daily.sh [days] [weeks]   (defaults 213 and 32: to mid-July 2027)
#        ONLY=daily|weekly scripts/make-daily.sh   to make just one kind
set -euo pipefail
DAYS=${1:-213}
WEEKS=${2:-32}
JOBS=8
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/App/Daily"
TMP=$(mktemp -d)
cd "$ROOT/SudokuCore" && swift build -c release --product sudoku-forge >/dev/null
FORGE="$ROOT/SudokuCore/.build/release/sudoku-forge"
mkdir -p "$OUT"

# make <mode> <tier> <count> <first seed> <output file>
make() {
  local mode=$1 tier=$2 count=$3 seed=$4 out=$5
  local per=$(( (count + JOBS - 1) / JOBS ))
  for j in $(seq 1 $JOBS); do
    # Seeds 9000+: never the ones used for the library.
    "$FORGE" --mode $mode --tier $tier --count $per --seed $((seed + j)) --timeout 1200 \
      --out "$TMP/$mode-$tier-$j.json" 2>/dev/null &
  done
  wait
  python3 - "$TMP" "$mode-$tier" "$count" "$out" <<'PY'
import json, sys, glob
tmp, name, count, out = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
seen, puzzles = set(), []
for j in range(1, 100):
    files = glob.glob(f"{tmp}/{name}-{j}.json")
    if not files: break
    for p in json.load(open(files[0])):
        if p["id"] not in seen:
            seen.add(p["id"]); puzzles.append(p)
assert len(puzzles) >= count, f"{name}: only {len(puzzles)} of {count}"
json.dump(puzzles[:count], open(out, "w"), sort_keys=True, separators=(",", ":"))
print(f"{out.split('/')[-1]}: {count} puzzles")
PY
  rm -f "$TMP"/$mode-$tier-*.json
}

for mode in classic killer mathdoku; do
  if [ "${ONLY:-}" != weekly ]; then
    for tier in easy hard fiendish; do make $mode $tier $DAYS 9000 "$OUT/daily-$mode-$tier.json"; done
  fi
  if [ "${ONLY:-}" != daily ]; then
    make $mode nightmare $WEEKS 9100 "$OUT/weekly-$mode-nightmare.json"
  fi
done
rm -rf "$TMP"
