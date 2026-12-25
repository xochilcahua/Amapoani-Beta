#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRATCH="$ROOT/work/t2-4-perf"
OUT="$ROOT/evidence/T2-4/perf.txt"
rm -rf "$SCRATCH"
mkdir -p "$SCRATCH/src"

for source in "$ROOT"/Sources/AmapoaniCore/*.swift; do
    cp "$source" "$SCRATCH/src/$(basename "$source")"
done
for source in "$ROOT"/Sources/AmapoaniUI/Capsule/*.swift; do
    sed '/^import AmapoaniCore$/d; /^import AmapoaniUI$/d; s/AmapoaniCore\.TextRange/TextRange/g' "$source" > "$SCRATCH/src/$(basename "$source")"
done

cat > "$SCRATCH/src/main.swift" <<'SWIFT'
import AppKit
import Foundation

_ = NSApplication.shared
NSApplication.shared.setActivationPolicy(.prohibited)

let base = "The quick brown fox jumps over the lazy dog while the harbor sleeps. "
var text = ""
while text.utf8.count < 20_000 {
    text += base
}
text = String(text.prefix(20_000))
var ranges: [TextRange] = []
var location = 0
for part in text.split(separator: " ", omittingEmptySubsequences: false) {
    let length = part.utf16.count
    if length > 0 { ranges.append(TextRange(location: location, length: length)) }
    location += length + 1
}

@MainActor
func runTrial() -> [Double] {
    let view = CapsuleView()
    let start = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .followAlong,
        isVisible: true,
        elapsedMilliseconds: 0,
        totalMilliseconds: 600_000,
        text: text,
        spokenWordRange: ranges[0],
        enabledControls: [.playPause, .stop, .expandCollapse, .seek]
    )
    view.update(start)
    var durations: [Double] = []
    durations.reserveCapacity(300)
    for index in 1...300 {
        let state = CapsuleViewState(
            state: .expandedText,
            phase: .playing,
            expandedTextMode: .followAlong,
            isVisible: true,
            elapsedMilliseconds: UInt64(index) * 500,
            totalMilliseconds: 600_000,
            text: text,
            spokenWordRange: ranges[index - 1],
            enabledControls: [.playPause, .stop, .expandCollapse, .seek]
        )
        let begin = DispatchTime.now().uptimeNanoseconds
        view.update(state)
        let end = DispatchTime.now().uptimeNanoseconds
        durations.append(Double(end - begin) / 1_000_000.0)
    }
    return durations
}

var all: [Double] = []
var trialMedians: [Double] = []
for _ in 0..<9 {
    let trial = runTrial().sorted()
    all.append(contentsOf: trial)
    trialMedians.append(trial[trial.count / 2])
    print(String(format: "trial median %.3f ms p95 %.3f ms max %.3f ms", trial[trial.count / 2], trial[Int(Double(trial.count - 1) * 0.95)], trial[trial.count - 1]))
}
all.sort()
trialMedians.sort()
print(String(format: "steps %d", all.count))
print(String(format: "median %.3f ms", all[all.count / 2]))
print(String(format: "p95 %.3f ms", all[Int(Double(all.count - 1) * 0.95)]))
print(String(format: "max %.3f ms", all[all.count - 1]))
print(String(format: "median of 9 trial medians %.3f ms", trialMedians[trialMedians.count / 2]))
SWIFT

swiftc -O -swift-version 6 -o "$SCRATCH/measure-perf" "$SCRATCH"/src/*.swift -framework AppKit

{
    printf 'commit %s\n' "$(git -C "$ROOT" rev-parse --short HEAD)"
    printf 'uptime %s\n' "$(uptime)"
    printf 'build release -O, passage 20000 characters, 300 consecutive word steps per trial, 9 trials\n'
    "$SCRATCH/measure-perf"
    printf 'uptime %s\n' "$(uptime)"
} > "$OUT"
cat "$OUT"
