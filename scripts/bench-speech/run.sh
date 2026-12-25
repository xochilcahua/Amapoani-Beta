#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
if [ "$#" -lt 1 ]; then
    echo "usage: scripts/bench-speech/run.sh <bakeoff-folder>" >&2
    exit 2
fi
FOLDER=$(cd "$1" && pwd)
OUT_DIR="$ROOT/evidence/T1-3"
WORK="$ROOT/work/bench-speech-run"
mkdir -p "$OUT_DIR" "$WORK"

KOKORO=""
for candidate in "$FOLDER/home/.cache/fluidaudio/Models" "$FOLDER/Models" "$FOLDER"; do
    if [ -d "$candidate/kokoro-82m-coreml/ANE-v3" ]; then
        KOKORO="$candidate"
        break
    fi
done
if [ -z "$KOKORO" ]; then
    echo "no Kokoro model folder under $FOLDER" >&2
    exit 2
fi

PARAKEET=""
for candidate in "$FOLDER/models/parakeet-ultra" "$FOLDER/parakeet-ultra" "$FOLDER"; do
    if [ -d "$candidate/Encoder.mlmodelc" ]; then
        PARAKEET="$candidate"
        break
    fi
done
if [ -z "$PARAKEET" ]; then
    echo "no Parakeet model folder under $FOLDER" >&2
    exit 2
fi

CLIPS="$ROOT/scripts/bench-speech/clips.tsv"
if [ -f "$FOLDER/fleurs/list.tsv" ]; then
    CLIPS="$FOLDER/fleurs/list.tsv"
fi
TEXTS="$ROOT/scripts/bench-speech/texts.json"

swift build -c release --package-path "$ROOT/scripts/bench-speech" --scratch-path "$ROOT/work/bench-speech-build" >"$WORK/build.log" 2>&1
BENCH="$ROOT/work/bench-speech-build/release/bench"

"$BENCH" kokoro "$KOKORO" "$TEXTS" 1 9 >"$WORK/kokoro-folded.json" 2>"$WORK/kokoro-folded.log"
"$BENCH" kokoro "$KOKORO" "$TEXTS" 0 9 >"$WORK/kokoro-base.json" 2>"$WORK/kokoro-base.log"
"$BENCH" parakeet "$PARAKEET" "$FOLDER" "$CLIPS" "$WORK/parakeet.json" >"$WORK/parakeet-summary.json" 2>"$WORK/parakeet.log"
"$BENCH" accuracy "$KOKORO" "$PARAKEET" "$TEXTS" >"$WORK/accuracy.json" 2>"$WORK/accuracy.log"
LOADAVG=$(sysctl -n vm.loadavg)
python3 "$ROOT/scripts/bench-speech/report.py" "$WORK/kokoro-folded.json" "$WORK/kokoro-base.json" "$WORK/parakeet.json" "$WORK/accuracy.json" "$LOADAVG" "$OUT_DIR/bench-speech.md"
