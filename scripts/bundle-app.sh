#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
output="${AMAPOANI_OUTPUT_DIR:-$root/build/preview}"
output="$(python3 -c 'import pathlib, sys; print(pathlib.Path(sys.argv[1]).resolve())' "$output")"

forbidden_paths=(
    "$root/build/current"
    "/Applications"
    "$HOME/Applications"
)
for forbidden in "${forbidden_paths[@]}"; do
    resolved="$(python3 -c 'import pathlib, sys; print(pathlib.Path(sys.argv[1]).resolve())' "$forbidden")"
    if [[ "$output" == "$resolved" || "$output" == "$resolved/"* ]]; then
        echo "Refusing to write preview bundle inside forbidden path: $resolved" >&2
        exit 1
    fi
done

identity="-"
sign_options=()
if [[ -n "${AMAPOANI_SIGN_IDENTITY+set}" ]]; then
    identity="$AMAPOANI_SIGN_IDENTITY"
    if [[ -z "$identity" ]] || ! python3 -c '
import subprocess, sys
found = subprocess.run(["/usr/bin/security", "find-identity", "-p", "codesigning"], capture_output=True, text=True, check=True).stdout
wanted = sys.argv[1]
rows = [line.split(None, 2) for line in found.splitlines() if ")" in line and "\"" in line]
sys.exit(0 if any(wanted == row[1] or wanted == row[2].split("\"")[1] for row in rows if len(row) == 3) else 1)
' "$identity"; then
        echo "Signing identity not found: ${identity:-(empty)}" >&2
        exit 1
    fi
    sign_options=(--timestamp=none)
fi

swift build -c release
bin_dir="$(swift build -c release --show-bin-path)"
if [[ ! -x "$bin_dir/AHAMPO" || ! -x "$bin_dir/ahampo-speech" ]]; then
    echo "Release binaries missing from $bin_dir" >&2
    exit 1
fi

mkdir -p "$root/work"
stage="$(mktemp -d "$root/work/amapoani-bundle.XXXXXX")"
cleanup() {
    local code=$?
    if [[ -n "${stage:-}" ]]; then
        rm -rf "$stage"
    fi
    exit "$code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

bundle="$stage/Amapoani.app"
mac="$bundle/Contents/MacOS"
resources="$bundle/Contents/Resources"
mkdir -p "$mac" "$resources"

cp "$bin_dir/AHAMPO" "$mac/AHAMPO"
cp "$bin_dir/ahampo-speech" "$mac/ahampo-speech"
chmod +x "$mac/AHAMPO" "$mac/ahampo-speech"

found_ui_bundle=0
for item in "$bin_dir/"*.bundle; do
    if [[ -d "$item" ]]; then
        cp -R "$item" "$resources/"
        if [[ "$(basename "$item")" == "Amapoani_AmapoaniUI.bundle" ]]; then
            found_ui_bundle=1
        fi
    fi
done
if [[ "$found_ui_bundle" -ne 1 ]]; then
    echo "Missing SwiftPM resource bundle Amapoani_AmapoaniUI.bundle in $bin_dir" >&2
    exit 1
fi

cp Sources/AmapoaniUI/Resources/AppIcon.icns "$resources/AppIcon.icns"
cp -R Sources/AmapoaniUI/Resources/Icons "$resources/Icons"
cp LICENSE BRAND.md NOTICE THIRD_PARTY.md "$resources/"
cp -R licenses "$resources/licenses"

cp app/Info.plist "$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy \
    -c 'Set :CFBundleIdentifier local.ahampo.preview' \
    -c 'Set :CFBundleName Amapoani' \
    -c 'Set :CFBundleDisplayName Amapoani Preview' \
    -c 'Set :CFBundleExecutable AHAMPO' \
    -c 'Set :LSMinimumSystemVersion 15.0' \
    -c 'Delete :NSServices' \
    "$bundle/Contents/Info.plist"

for item in "$resources/"*.bundle; do
    if [[ -d "$item" ]]; then
        codesign --force --sign "$identity" ${sign_options[@]+"${sign_options[@]}"} "$item"
    fi
done
codesign --force --sign "$identity" ${sign_options[@]+"${sign_options[@]}"} "$mac/ahampo-speech"
codesign --force --sign "$identity" ${sign_options[@]+"${sign_options[@]}"} "$bundle"
codesign --verify --deep --strict "$bundle"

python3 "$root/scripts/install-build.py" "$bundle" "$output"
