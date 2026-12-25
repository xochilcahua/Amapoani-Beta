#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
out="$root/evidence/T1-2"
scratch="$root/work/t1-2-gate"
mkdir -p "$scratch"
cd "$root"
{
  echo "commit $(git rev-parse HEAD)"
  echo "== swift package clean =="
  swift package clean
  echo "== swift build =="
  swift build > "$scratch/build.log" 2>&1
  tail -5 "$scratch/build.log"
  echo "== swift test =="
  swift test > "$scratch/test.log" 2>&1
  grep -E "Test run with|warning:|error:" "$scratch/test.log" | tail -20
  echo "== python3 -m unittest discover -s tests/scripts =="
  python3 -m unittest discover -s tests/scripts 2>&1 | tail -6
  echo "== python3 scripts/check-no-comments.py --changed main =="
  python3 scripts/check-no-comments.py --changed main
  echo "0 violations"
} > "$out/gate.txt"
python3 "$out/faults.py" > "$out/faults.txt"
