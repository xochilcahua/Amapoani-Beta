#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
LOG="$ROOT/evidence/T3-2/gate.txt"
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
{
    echo "commit: $(git rev-parse HEAD)"
    echo "loadavg: $(sysctl -n vm.loadavg)"
    echo "== swift package clean =="
    swift package clean
    echo "== swift build =="
    swift build 2>&1 | tail -8
    echo "== swift test =="
    if swift test > "$TMP" 2>&1; then
        echo "swift test: passed"
    else
        echo "swift test: FAILED"
    fi
    grep -E "✘ Test|Test run with|error:" "$TMP" | tail -40 || true
    echo "== swift test --filter DictationTests =="
    if swift test --filter DictationTests > "$TMP" 2>&1; then
        echo "DictationTests: passed"
    else
        echo "DictationTests: FAILED"
    fi
    grep -E "✘ Test|Test run with|error:" "$TMP" | tail -20 || true
    echo "== python3 -m unittest discover -s tests/scripts =="
    python3 -m unittest discover -s tests/scripts 2>&1 | tail -8
    echo "== python3 scripts/check-no-comments.py --changed main =="
    python3 scripts/check-no-comments.py --changed main 2>&1
    echo "== loadavg end =="
    sysctl -n vm.loadavg
} 2>&1 | tee "$LOG"
