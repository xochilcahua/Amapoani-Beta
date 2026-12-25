#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
FOLDER=${1:-work/bakeoff}
FOLDER=$(cd "$FOLDER" && pwd)
LOG="$ROOT/evidence/T1-3/minimal-assets.log"
{
    echo "models folder: $FOLDER"
    AMAPOANI_SPEECH_MODELS="$FOLDER" swift test --filter MinimalAssetSetTests
} 2>&1 | tee "$LOG"
