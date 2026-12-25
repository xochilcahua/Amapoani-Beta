#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
FOLDER=${1:-work/bakeoff}
if [ ! -d "$FOLDER" ]; then
    echo "usage: scripts/make-voice-samples.sh <bakeoff-folder>" >&2
    exit 2
fi
FOLDER=$(cd "$FOLDER" && pwd)
WORK="$ROOT/work/voice-samples"
OUT="$ROOT/Sources/AmapoaniUI/Resources/VoiceSamples"
mkdir -p "$WORK" "$OUT"
AMAPOANI_SPEECH_MODELS="$FOLDER" AMAPOANI_VOICE_SAMPLE_OUTPUT="$WORK" \
    swift test --filter VoiceSampleTests/generateVoiceSamples
for voice in af_heart af_bella am_michael bf_emma ef_dora em_alex; do
    afconvert -f m4af -d aac -b 64000 "$WORK/$voice.wav" "$OUT/$voice.m4a"
done
