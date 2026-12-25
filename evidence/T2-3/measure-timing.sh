#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
OUT="$ROOT/evidence/T2-3/timing.txt"
{
    echo "timing limit: cancelled waiter returns within 1.0 s"
    echo "test: ModelLibraryDownloadTests/stopWhileWaiting"
    echo "start load average: $(sysctl -n vm.loadavg)"
    for run in 1 2 3 4 5 6 7 8 9; do
        swift test --filter ModelLibraryDownloadTests/stopWhileWaiting 2>&1 \
            | grep -E 'Test "Cancelling a waiter' | tail -1
    done
    echo "end load average: $(sysctl -n vm.loadavg)"
} 2>&1 | tee "$OUT"
