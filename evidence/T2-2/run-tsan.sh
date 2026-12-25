#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
LOG="$ROOT/evidence/T2-2/tsan.txt"
{
    echo "commit: $(git rev-parse HEAD)"
    echo "load_average: $(sysctl -n vm.loadavg)"
    echo "== swift package clean =="
    swift package clean
    echo "== swift test --sanitize=thread --filter SpeechWorkerTests =="
    swift test --sanitize=thread --filter SpeechWorkerTests 2>&1 | tail -40
} 2>&1 | tee "$LOG"
