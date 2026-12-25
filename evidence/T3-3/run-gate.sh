#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p evidence/T3-3

{
    echo "commit: $(git rev-parse HEAD)"
    echo "branch: $(git branch --show-current)"
    echo "date: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    echo "loadavg: $(sysctl -n vm.loadavg)"
    echo ""
    echo "=== swift package clean ==="
    swift package clean
    echo "PASS"
    echo ""
    echo "=== swift build ==="
    swift build
    echo "PASS"
    echo ""
    echo "=== swift test ==="
    swift test
    echo "PASS"
    echo ""
    echo "=== python3 -m unittest discover -s tests/scripts ==="
    python3 -m unittest discover -s tests/scripts
    echo "PASS"
    echo ""
    echo "=== python3 scripts/check-no-comments.py --changed main ==="
    python3 scripts/check-no-comments.py --changed main
    echo "PASS"
} 2>&1 | tee evidence/T3-3/gate.log

tail -n 45 evidence/T3-3/gate.log > evidence/T3-3/gate-tail.log
