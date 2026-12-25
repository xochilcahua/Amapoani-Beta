import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path.cwd()
out_dir = root / "evidence/W4-1/pictures"
out_dir.mkdir(parents=True, exist_ok=True)

swift_main = r"""
import AppKit
import Foundation

_ = NSApplication.shared
NSApplication.shared.setActivationPolicy(.prohibited)

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

let passage = "When the last ferry pulls away, the harbor goes quiet. Did they leave the light on? The water holds a thin line of light while gulls circle above the wooden pier."
let dictationText = "Since it occupies a fair amount of time and space in my life because I use it all the time, stopping dictation now opens the drafting card directly."
let notesText = "Call the harbor office before noon and ask about the ferry schedule."
let message = "Time is up. Your words are kept."

func wordRange(in text: String, word: String) -> TextRange {
    let ns = text as NSString
    let found = ns.range(of: word)
    guard found.location != NSNotFound else { return TextRange(location: 0, length: 0) }
    return TextRange(location: found.location, length: found.length)
}

func makeState(
    _ state: CapsuleState,
    phase: CapsulePhase = .idle,
    mode: ExpandedTextMode? = nil,
    text: String = "",
    elapsed: UInt64 = 0,
    total: UInt64 = 0,
    spoken: TextRange? = nil,
    cursor: Int? = nil,
    message: String = "",
    controls: Set<CapsuleControl> = [],
    destination: String? = nil,
    readingSource: ReadingSource? = nil
) -> CapsuleViewState {
    CapsuleViewState(
        state: state,
        phase: phase,
        expandedTextMode: mode,
        isVisible: true,
        elapsedMilliseconds: elapsed,
        totalMilliseconds: total,
        text: text,
        spokenWordRange: spoken,
        cursor: cursor,
        message: message,
        enabledControls: controls,
        canUndo: !text.isEmpty,
        destinationLabel: destination,
        readingSource: readingSource
    )
}

let variants: [(String, CapsuleViewState)] = [
    ("downward-expanded-draft", makeState(.expandedText, phase: .idle, mode: .draft, text: passage, cursor: passage.utf16.count, controls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])),
    ("downward-expanded-follow-along", makeState(.expandedText, phase: .playing, mode: .followAlong, text: passage, elapsed: 48_000, total: 152_000, spoken: wordRange(in: passage, word: "ferry"), controls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear])),
    ("downward-expanded-dictation", makeState(.expandedDictation, phase: .recording, text: dictationText, elapsed: 12_000, cursor: dictationText.utf16.count, controls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor], destination: "Into Draft")),
    ("downward-expanded-dictation-message", makeState(.expandedDictation, phase: .failed, text: notesText, elapsed: 12_000, cursor: notesText.utf16.count, message: message, controls: [.expandCollapse, .retry, .discard, .textEditor])),
    ("downward-expanded-selection-notes", makeState(.expandedText, phase: .playing, mode: .draft, text: notesText, elapsed: 12_000, total: 30_000, cursor: notesText.utf16.count, controls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor], readingSource: .selection)),
    ("downward-compact-playback", makeState(.compactPlayback, phase: .playing, text: passage, elapsed: 48_000, total: 152_000, controls: [.playPause, .stop, .expandCollapse, .seek])),
    ("downward-compact-message", makeState(.compactDictation, phase: .failed, elapsed: 12_000, message: message, controls: [.expandCollapse, .retry, .discard])),
]

let appearances: [(String, CapsuleAppearance)] = [
    ("light", CapsuleAppearance(isDark: false)),
    ("dark", CapsuleAppearance(isDark: true)),
]

for (appearanceName, appearance) in appearances {
    for (variantName, viewState) in variants {
        let url = outputDirectory.appendingPathComponent("\(variantName)-\(appearanceName).png")
        try CapsuleSnapshot.writePNG(
            state: viewState,
            appearance: appearance,
            to: url,
            scale: CapsuleSnapshot.defaultScale,
            expansion: .downward
        )
    }
}

print("wrote \(variants.count * appearances.count) pictures")
"""

with tempfile.TemporaryDirectory(prefix="w4-1-pics-") as tmp:
    src_dir = Path(tmp) / "src"
    src_dir.mkdir()
    for p in sorted((root / "Sources/AmapoaniCore").glob("*.swift")):
        shutil.copy2(p, src_dir / p.name)
    for p in sorted((root / "Sources/AmapoaniUI/Capsule").glob("*.swift")):
        text = p.read_text()
        lines = [
            line for line in text.splitlines()
            if line not in ("import AmapoaniCore", "import AmapoaniUI")
        ]
        cleaned = "\n".join(lines).replace("AmapoaniCore.TextRange", "TextRange") + "\n"
        (src_dir / p.name).write_text(cleaned)
    (src_dir / "main.swift").write_text(swift_main)
    binary = Path(tmp) / "downward-pictures"
    sources = sorted(str(p) for p in src_dir.glob("*.swift"))
    subprocess.run(
        ["swiftc", "-O", "-swift-version", "6", "-o", str(binary), *sources, "-framework", "AppKit"],
        check=True,
    )
    subprocess.run([str(binary), str(out_dir)], check=True)
