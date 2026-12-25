#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
LOG="$ROOT/evidence/T3-2/peak-groups.txt"
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
{
    echo "commit: $(git rev-parse HEAD)"
    echo "loadavg: $(sysctl -n vm.loadavg)"
    AMAPOANI_SPEECH_MODELS="${AMAPOANI_SPEECH_MODELS:-$ROOT/work/bakeoff/models/parakeet-ultra}" swift test --filter peakGroupGainMeasurement > "$TMP" 2>&1 || true
    grep -E "METRIC PEAK|✘ Test|✔ Test run" "$TMP" || true
    AMAPOANI_SPEECH_MODELS="${AMAPOANI_SPEECH_MODELS:-$ROOT/work/bakeoff/models/parakeet-ultra}" swift test --filter noiseOnlyInventsTextInAtMostTenOfOneHundredFortyFourCases > "$TMP" 2>&1 || true
    grep -E "METRIC NOISE|✘ Test|✔ Test run" "$TMP" || true
    echo "loadavg end: $(sysctl -n vm.loadavg)"
} 2>&1 | tee "$LOG"
