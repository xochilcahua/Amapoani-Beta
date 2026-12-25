#!/usr/bin/env python3
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

MUTATIONS = [
    (
        "look-ahead limit ignored",
        "Sources/AmapoaniFeatures/Reading/ReadingCoordinator.swift",
        """            let ahead = playback.duration - playback.position
            if ahead < readingAheadLimitSeconds { return }""",
        """            let ahead = playback.duration - playback.position
            _ = ahead
            return progressMaximumIntervalMilliseconds""",
        "boundedAheadBuffer",
    ),
    (
        "untimed trailing words stay dark",
        "Sources/AmapoaniFeatures/Reading/ReadingCoordinator.swift",
        """        guard !missing.isEmpty else { return }""",
        """        guard missing.count > 10_000 else { return }""",
        "missingTimingWords",
    ),
    (
        "pause does not stop playback",
        "Sources/AmapoaniFeatures/Reading/ReadingCoordinator.swift",
        """        run.paused = true
        playback.pause()""",
        """        run.paused = true""",
        "pauseAndResume",
    ),
    (
        "skip list not applied",
        "Sources/AmapoaniFeatures/Reading/ReadingPreparation.swift",
        """        let filtered = current.filter.filter(text).text""",
        """        let filtered = rawText""",
        "selectionRequest",
    ),
    (
        "paragraph pause ignored",
        "Sources/AmapoaniFeatures/Reading/ReadingLanguage.swift",
        """                let paragraph = gap.endIndex != source.endIndex
                    && (gap.contains("\\u{2029}")
                        || gap.lazy.filter(\\.isNewline).prefix(2).count == 2)""",
        """                let paragraph = false""",
        "paragraphPauses",
    ),
    (
        "stopping leaves synthesis running",
        "Sources/AmapoaniFeatures/Reading/ReadingCoordinator.swift",
        """            run.synthesisTask?.cancel()""",
        """            _ = run.synthesisTask""",
        "stopWhileWaiting",
    ),
]


def run(command):
    return subprocess.run(command, cwd=ROOT, capture_output=True, text=True)


def main():
    print("| Fault | Failing test | Exit |")
    print("| --- | --- | ---: |")
    for name, path, original, mutated, test in MUTATIONS:
        file = ROOT / path
        source = file.read_text()
        if original not in source:
            print(f"| {name} | NOT APPLIED: pattern missing | - |")
            continue
        file.write_text(source.replace(original, mutated, 1))
        try:
            result = run(["swift", "test", "--filter", test])
            exit_code = result.returncode
            output = result.stdout + result.stderr
            hit = f"✘ Test" in output or "failed" in output
            verdict = test if exit_code != 0 and hit else "NOT CAUGHT"
            print(f"| {name} | {verdict} | {exit_code} |")
        finally:
            run(["git", "checkout", "--", path])


if __name__ == "__main__":
    main()
