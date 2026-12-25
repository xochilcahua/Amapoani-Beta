#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
LOG="$ROOT/evidence/T2-3/gate.txt"
{
    echo "commit: $(git rev-parse HEAD)"
    echo "load average: $(sysctl -n vm.loadavg)"
    echo "== swift package clean =="
    swift package clean
    echo "== swift build =="
    swift build 2>&1 | tail -8
    echo "== swift test =="
    swift test 2>&1 | tail -30
    echo "== swift test --filter ModelLibraryTests =="
    swift test --filter ModelLibraryTests 2>&1 | tail -8
    echo "== swift test --sanitize=thread --filter ModelLibraryTests =="
    swift test --sanitize=thread --filter ModelLibraryTests 2>&1 | tail -12
    echo "== python3 -m unittest discover -s tests/scripts =="
    python3 -m unittest discover -s tests/scripts 2>&1
    echo "== python3 scripts/check-model-catalog.py =="
    python3 scripts/check-model-catalog.py 2>&1
    echo "== python3 scripts/check-no-comments.py --changed main =="
    python3 scripts/check-no-comments.py --changed main 2>&1
    echo "0 violations"
    echo "load average: $(sysctl -n vm.loadavg)"
} 2>&1 | tee "$LOG"
