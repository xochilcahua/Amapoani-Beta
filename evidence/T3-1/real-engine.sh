#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
MODELS="${AMAPOANI_SPEECH_MODELS:-$ROOT/work/bakeoff/home/.cache/fluidaudio/Models}"
OUT="$ROOT/evidence/T3-1/real-engine.txt"
{
    echo "commit: $(git rev-parse HEAD)"
    echo "loadavg: $(sysctl -n vm.loadavg)"
    echo "models: $MODELS"
    AMAPOANI_SPEECH_MODELS="$MODELS" swift test -c release --filter ReadingRealEngineTests 2>&1 |
        grep -E 'METRIC|✔ Test|✘ Test|passed after|failed after|Test run'
    echo "loadavg end: $(sysctl -n vm.loadavg)"
} > "$OUT"
cat "$OUT"
