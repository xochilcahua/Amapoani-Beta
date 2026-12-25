#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
LOG="$ROOT/evidence/T3-2/tsan.txt"
{
    echo "commit: $(git rev-parse HEAD)"
    echo "loadavg: $(sysctl -n vm.loadavg)"
    swift test --sanitize=thread --filter DictationTests 2>&1 | grep -E "✘|WARNING|data race|Test run with|error:" || true
    echo "== loadavg end =="
    sysctl -n vm.loadavg
} 2>&1 | tee "$LOG"
