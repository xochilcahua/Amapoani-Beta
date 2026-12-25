#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
if [ "$#" -ne 1 ]; then
    echo "usage: $0 <folder with five room recordings>" >&2
    exit 2
fi
FOLDER=$(cd "$1" && pwd)
MODELS="${AMAPOANI_SPEECH_MODELS:-$ROOT/work/bakeoff/models/parakeet-ultra}"
if [ ! -d "$MODELS/Encoder.mlmodelc" ]; then
    echo "Set AMAPOANI_SPEECH_MODELS to the Parakeet model folder." >&2
    exit 2
fi
cd "$ROOT"
AMAPOANI_SPEECH_MODELS="$MODELS" AMAPOANI_ROOM_RECORDINGS="$FOLDER" swift test --filter "AudioNoiseAndClipsTests/roomRecordingsInsertNoText"
