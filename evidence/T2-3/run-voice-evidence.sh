#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
FOLDER=${1:-work/bakeoff}
OUT="$ROOT/evidence/T2-3/voice-samples.txt"
PROFILE='(version 1)(allow default)(deny network*)(allow network-bind (local ip "localhost:*"))(allow network-inbound (local ip "localhost:*"))(allow network-outbound (remote ip "localhost:*"))'
METRICS="$ROOT/work/t23-proof-metrics.txt"
LOG="$ROOT/work/t23-proof.log"
{
    echo "commit: $(git rev-parse HEAD)"
    echo "load average: $(sysctl -n vm.loadavg)"
    echo "sandbox profile: $PROFILE"
    if sandbox-exec -p "$PROFILE" /usr/bin/curl -sS --max-time 3 https://huggingface.co >/dev/null 2>&1; then
        echo "sandbox failed to block network"
        exit 1
    fi
    echo "network probe inside sandbox: blocked"
    swift build --build-tests >/dev/null 2>&1
    AMAPOANI_SPEECH_MODELS="$FOLDER" AMAPOANI_T23_PROOF_OUTPUT="$METRICS" \
        sandbox-exec -p "$PROFILE" xcrun xctest .build/out/Products/Debug/ModelLibraryTests.xctest \
        >"$LOG" 2>&1
    grep -E 'Test "Voice conversion|Test "Library downloads|Suite "Voice|Test run with' "$LOG" | tail -8
    echo "== proof metrics =="
    cat "$METRICS"
    echo "== bundled samples =="
    ls -l "$ROOT/Sources/AmapoaniUI/Resources/VoiceSamples"
    echo "== catalog check =="
    python3 "$ROOT/scripts/check-model-catalog.py"
    echo "load average: $(sysctl -n vm.loadavg)"
} 2>&1 | tee "$OUT"
