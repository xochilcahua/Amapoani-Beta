#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
WORK="$ROOT/work/t23-crash"
BIN="$WORK/crash-driver"
OUT="$ROOT/evidence/T2-3/crash.txt"
mkdir -p "$WORK"
SOURCES=()
for file in Sources/AmapoaniSpeech/Models/*.swift; do
    SOURCES+=("$file")
done
swiftc -O -o "$BIN" "${SOURCES[@]}" evidence/T2-3/crash_driver.swift -framework CoreML
{
    echo "commit: $(git rev-parse HEAD)"
    echo "load average: $(sysctl -n vm.loadavg)"
    for mode in file compile derived voice; do
        case "$mode" in
            file) target="model.bin" ;;
            compile) target="models/Test.mlmodelc" ;;
            derived) target="base-index-v3.json" ;;
            voice) target="af_bella.bin" ;;
        esac
        for point in staged intent-saved moved finalized; do
            case_dir="$WORK/$mode-$point"
            rm -rf "$case_dir"
            mkdir -p "$case_dir/root" "$case_dir/source"
            set +e
            "$BIN" prepare "$mode" "$case_dir/root" "$case_dir/source" "$point" "$target"
            code=$?
            set -e
            if [ "$code" -eq 0 ]; then
                echo "FAIL mode=$mode point=$point did not crash"
                exit 1
            fi
            echo "killed mode=$mode point=$point exit=$code"
            staging_count=$(find "$case_dir/root" -path '*/.staging/*' -type f | wc -l | tr -d ' ')
            echo "staging files after kill mode=$mode point=$point: $staging_count"
            if [ "$point" = "staged" ] && [ "$staging_count" -eq 0 ]; then
                echo "FAIL mode=$mode point=$point left no staging files"
                exit 1
            fi
            "$BIN" verify "$mode" "$case_dir/root" "$case_dir/source"
        done
    done
    echo "load average: $(sysctl -n vm.loadavg)"
} 2>&1 | tee "$OUT"
