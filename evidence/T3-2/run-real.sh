#!/bin/bash
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
MODELS="${AMAPOANI_SPEECH_MODELS:-$ROOT/work/bakeoff/models/parakeet-ultra}"
BAKEOFF="${AMAPOANI_BAKEOFF:-$ROOT/work/bakeoff}"
LOG="$ROOT/evidence/T3-2/real-engine.txt"
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
FAILED=0
run_one() {
    local filter="$1"
    echo "== $filter =="
    echo "loadavg: $(sysctl -n vm.loadavg)"
    AMAPOANI_SPEECH_MODELS="$MODELS" AMAPOANI_BAKEOFF="$BAKEOFF" swift test -c release --filter "$filter" > "$TMP" 2>&1
    local rc=$?
    grep -E "METRIC|✔ Test|✘ Test|Test run with|error:" "$TMP" || true
    echo "exit: $rc"
    echo "loadavg: $(sysctl -n vm.loadavg)"
    if [ "$rc" -ne 0 ]; then FAILED=1; fi
}
{
    echo "commit: $(git rev-parse HEAD)"
    run_one realEngineStopToDeliveredTextLatency
    run_one realEngineSegmentationMatchesWholeRecording
    run_one realEngineWordLatency
    run_one realEngineLiveTextEnglish
    run_one realEngineLiveTextSpanish
} > >(tee "$LOG") 2>&1
wait
if grep -q "^exit: [1-9]" "$LOG"; then
    exit 1
fi
exit 0
