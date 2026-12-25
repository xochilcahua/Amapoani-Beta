#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
LOG="$ROOT/evidence/T3-2/foreign-repair.txt"
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
{
    echo "commit: $(git rev-parse HEAD)"
    echo "loadavg: $(sysctl -n vm.loadavg)"
    AMAPOANI_SPEECH_MODELS="${AMAPOANI_SPEECH_MODELS:-$ROOT/work/bakeoff/models/parakeet-ultra}" swift test --filter foreignRepairAtReducedLevels > "$TMP" 2>&1 || true
    grep -E "METRIC AMP|✘ Test|✔ Test run" "$TMP" || true
    echo "loadavg end: $(sysctl -n vm.loadavg)"
} 2>&1 | tee "$LOG"
