#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
LOG="$ROOT/evidence/T2-2/measurements.txt"
MODELS="${AMAPOANI_SPEECH_MODELS:-$ROOT/work/bakeoff}"
{
    echo "commit: $(git rev-parse HEAD)"
    echo "load_average_start: $(sysctl -n vm.loadavg)"
    swift build -c release 2>&1 | tail -5
    AMAPOANI_SPEECH_MODELS="$MODELS" python3 evidence/T2-2/measure_workers.py
    AMAPOANI_SPEECH_WORKER="$ROOT/.build/release/ahampo-speech" AMAPOANI_SPEECH_MEASURE=1 AMAPOANI_SPEECH_MODELS="$MODELS" swift test -c release --filter SpeechWorkerTimingTests 2>&1 | grep -E "MEASURE|Test run with|passed|failed|error:" || true
    AMAPOANI_SPEECH_WORKER="$ROOT/.build/release/ahampo-speech" AMAPOANI_SPEECH_MEASURE=1 swift test -c release --filter ReviewRegressionTests.sixtyMinuteFakeDictation 2>&1 | grep -E "MEASURE|Test run with|passed|failed|error:" || true
    AMAPOANI_SPEECH_WORKER="$ROOT/.build/release/ahampo-speech" AMAPOANI_SPEECH_MEASURE=1 swift test -c release --filter ReviewRegressionTests.backpressureBoundsBufferedAudio 2>&1 | grep -E "MEASURE|Test run with|passed|failed|error:" || true
    AMAPOANI_SPEECH_WORKER="$ROOT/.build/release/ahampo-speech" AMAPOANI_SPEECH_MODELS="$MODELS" python3 evidence/T2-2/measure_synthesis.py final
    echo "load_average_end: $(sysctl -n vm.loadavg)"
} 2>&1 | tee "$LOG"
