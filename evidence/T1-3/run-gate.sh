#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
LOG="$ROOT/evidence/T1-3/gate.txt"
{
    echo "commit: $(git rev-parse HEAD)"
    echo "== swift package clean =="
    swift package clean
    echo "== swift build =="
    swift build 2>&1 | tail -8
    echo "== swift test =="
    swift test 2>&1 | tail -25
    echo "== python3 -m unittest discover -s tests/scripts =="
    python3 -m unittest discover -s tests/scripts 2>&1
    echo "== python3 scripts/check-no-comments.py --changed main =="
    python3 scripts/check-no-comments.py --changed main 2>&1
    echo "0 violations"
} 2>&1 | tee "$LOG"
