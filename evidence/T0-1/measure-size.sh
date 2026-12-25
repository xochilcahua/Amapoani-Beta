#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
mkdir -p "$root/work"
backup="$(mktemp "$root/work/package-size.XXXXXX")"
cp "$root/Package.swift" "$backup"
restore() {
    cp "$backup" "$root/Package.swift"
    rm -f "$backup"
}
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
measure() {
    local label="$1"
    local scratch="$2"
    swift build -c release --scratch-path "$scratch" >/dev/null 2>&1
    local bin
    bin="$(swift build -c release --scratch-path "$scratch" --show-bin-path)"
    local speech ahampo
    speech="$(stat -f%z "$bin/ahampo-speech")"
    ahampo="$(stat -f%z "$bin/AHAMPO")"
    printf '| %s | %s | %s |\n' "$label" "$speech" "$ahampo"
}
printf '| FluidAudio traits | ahampo-speech bytes | AHAMPO bytes |\n'
printf '| --- | ---: | ---: |\n'
measure "TTS + NemoTextProcessing" "$root/work/build-size-chosen"
python3 - "$root/Package.swift" <<'PY'
import sys
from pathlib import Path
path = Path(sys.argv[1])
text = path.read_text()
old = 'traits: ["TTS", "NemoTextProcessing"]'
new = 'traits: ["TTS", "NemoTextProcessing", "Diarizer"]'
if text.count(old) != 1:
    raise SystemExit("trait line not found")
path.write_text(text.replace(old, new, 1))
PY
measure "TTS + NemoTextProcessing + Diarizer" "$root/work/build-size-all"
