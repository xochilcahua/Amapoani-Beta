#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
bash evidence/T2-1/run-gate.sh
swift test --sanitize=thread --filter AudioEngineTests > evidence/T2-1/tsan.txt 2>&1
python3 evidence/T2-1/plant-faults.py > evidence/T2-1/faults.txt
{
    echo "commit: $(git rev-parse HEAD)"
    echo "== release capture callback budget =="
    swift test -c release --filter "AudioCaptureTests/realtimeCallbackBudget" 2>&1
    echo "== release rapid seeks =="
    swift test -c release --filter "AudioPlaybackTests/rapidSeeks" 2>&1
    echo "== release sample snapshot lock =="
    swift test -c release --filter AudioSampleStoreTests 2>&1
    echo "== loadavg =="
    sysctl -n vm.loadavg
} > evidence/T2-1/timing.txt
MODELS="${AMAPOANI_SPEECH_MODELS:-$ROOT/work/bakeoff/models/parakeet-ultra}"
BAKEOFF="${AMAPOANI_BAKEOFF:-$ROOT/work/bakeoff}"
if [ -d "$MODELS/Encoder.mlmodelc" ]; then
    {
        echo "commit: $(git rev-parse HEAD)"
        echo "loadavg: $(sysctl -n vm.loadavg)"
        AMAPOANI_SPEECH_MODELS="$MODELS" AMAPOANI_BAKEOFF="$BAKEOFF" swift test --filter AudioNoiseAndClipsTests 2>&1
    } > evidence/T2-1/real-engine.txt
fi
