#!/bin/bash
# Generates the bundled daily puzzles: App/Daily/daily-<mode>-<tier>.json, one puzzle per day
# from DailySchedule.start. Deterministic: the same seeds always give the same files.
# Usage: scripts/make-daily.sh [days]   (default 213: 15 Dec 2026 to 15 Jul 2027)
set -euo pipefail
DAYS=${1:-213}
JOBS=8
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/App/Daily"
TMP=$(mktemp -d)
cd "$ROOT/SudokuCore" && swift build -c release --product sudoku-forge >/dev/null
FORGE="$ROOT/SudokuCore/.build/release/sudoku-forge"
mkdir -p "$OUT"
per=$(( (DAYS + JOBS - 1) / JOBS ))
for mode in classic killer mathdoku; do
  for tier in easy hard fiendish; do
    for j in $(seq 1 $JOBS); do
      # Seeds 9000+: never the ones used for the library.
      "$FORGE" --mode $mode --tier $tier --count $per --seed $((9000 + j)) --timeout 600 \
        --out "$TMP/$mode-$tier-$j.json" 2>/dev/null &
    done
    wait
    python3 - "$TMP" "$mode-$tier" "$DAYS" "$OUT/daily-$mode-$tier.json" <<'PY'
import json, sys, glob
tmp, name, days, out = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
seen, puzzles = set(), []
for j in range(1, 100):
    files = glob.glob(f"{tmp}/{name}-{j}.json")
    if not files: break
    for p in json.load(open(files[0])):
        if p["id"] not in seen:
            seen.add(p["id"]); puzzles.append(p)
assert len(puzzles) >= days, f"{name}: only {len(puzzles)} of {days}"
json.dump(puzzles[:days], open(out, "w"), sort_keys=True, separators=(",", ":"))
print(f"{name}: {days} puzzles")
PY
  done
done
rm -rf "$TMP"
