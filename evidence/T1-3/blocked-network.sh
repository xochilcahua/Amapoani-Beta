#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
FOLDER=${1:-work/bakeoff}
FOLDER=$(cd "$FOLDER" && pwd)
PROFILE='(version 1)(allow default)(deny network*)'
LOG="$ROOT/evidence/T1-3/blocked-network.log"
{
    echo "sandbox profile: $PROFILE"
    echo "models folder: $FOLDER"
    if sandbox-exec -p "$PROFILE" /usr/bin/curl -sS --max-time 3 https://huggingface.co >/dev/null 2>&1; then
        echo "sandbox failed to block network"
        exit 1
    fi
    echo "network probe inside sandbox: blocked"
    swift build --build-tests >/dev/null 2>&1
    AMAPOANI_SPEECH_MODELS="$FOLDER" sandbox-exec -p "$PROFILE" xcrun xctest .build/out/Products/Debug/AmapoaniSpeechTests.xctest
    echo "AmapoaniSpeechTests passed under sandbox with network denied"
} 2>&1 | tee "$LOG"
