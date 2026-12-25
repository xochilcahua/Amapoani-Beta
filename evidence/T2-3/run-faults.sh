#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
OUT="$ROOT/evidence/T2-3/faults.txt"
{
    echo "commit: $(git rev-parse HEAD)"
    echo "load average: $(sysctl -n vm.loadavg)"
    python3 "$ROOT/evidence/T2-3/plant-faults.py"
} 2>&1 | tee "$OUT"
