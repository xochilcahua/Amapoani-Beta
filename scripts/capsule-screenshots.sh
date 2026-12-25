#!/bin/bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/evidence/T2-4/screenshots"
SCRATCH="$ROOT/work/capsule-screenshots"
mkdir -p "$OUT" "$SCRATCH"

cat > "$SCRATCH/main.swift" <<'SWIFT'
import AppKit
import Foundation

_ = NSApplication.shared
NSApplication.shared.setActivationPolicy(.prohibited)

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

let passage = "When the last ferry pulls away, the harbor goes quiet. Did they leave the light on? The water holds a thin line of light while gulls circle above the wooden pier."
let dictationText = "Since it occupies a fair amount of time and space in my life because I use it all the time, stopping dictation now opens the drafting card directly."
let previewDraft = "Since it occupies a fair amount of time and space in my life because I use it all the time, "
let previewPending = "stopping dictation now opens the drafting card directly."
let previewMiddleDraft = "Since it occupies a fair amount of time and space in my life, stopping dictation now opens the drafting card directly."
let previewMiddleLocation = (previewMiddleDraft as NSString).range(of: "stopping").location
let previewMiddlePending = "and then "
let notesText = "Call the harbor office before noon and ask about the ferry schedule."
let paragraphText = "The harbor was quiet that morning, and the ferry had not yet left its dock. A thin line of light moved slowly across the water while gulls circled above the wooden pier."
let longPassage = (1...7).map { "Paragraph \($0). \(paragraphText)" }.joined(separator: "\n\n")
let messageOneLine = "Select text or type a draft."
let messageTwoLines = "The microphone shortcut is unavailable. Check Setup Help or use the global shortcut."
let messageThreeLines = "The microphone shortcut is unavailable. Check Setup Help or use the global shortcut. Allow Amapoani in Privacy & Security to read selected text."

func wordRange(in text: String, word: String, occurrence: Int = 0) -> TextRange {
    let ns = text as NSString
    var search = NSRange(location: 0, length: ns.length)
    var found = NSRange(location: 0, length: 0)
    for _ in 0...max(0, occurrence) {
        found = ns.range(of: word, options: [], range: search)
        guard found.location != NSNotFound else { return TextRange(location: 0, length: 0) }
        let next = found.location + found.length
        search = NSRange(location: next, length: ns.length - next)
    }
    return TextRange(location: found.location, length: found.length)
}

func wordRange(in text: String, linePrefix: String, word: String) -> TextRange {
    let line = text.components(separatedBy: "\n").first { $0.hasPrefix(linePrefix) } ?? ""
    let lineOffset = (text as NSString).range(of: line).location
    let wordOffset = (line as NSString).range(of: word).location
    return TextRange(location: lineOffset + wordOffset, length: (word as NSString).length)
}

func state(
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
    previewText: String = "",
    previewLocation: Int? = nil,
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
        previewText: previewText,
        previewLocation: previewLocation,
        readingSource: readingSource
    )
}

let variants: [(String, CapsuleViewState)] = [
    ("state-idle", state(.idle, phase: .idle, controls: [.microphone, .paste, .speaker])),
    ("state-compact-dictation", state(.compactDictation, phase: .recording, elapsed: 12_000, controls: [.playPause, .stop, .cancel, .expandCollapse], destination: "Into Draft")),
    ("state-expanded-dictation", state(.expandedDictation, phase: .recording, text: dictationText, elapsed: 12_000, cursor: dictationText.utf16.count, controls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor], destination: "Into Draft")),
    ("state-compact-playback", state(.compactPlayback, phase: .playing, text: passage, elapsed: 48_000, total: 152_000, controls: [.playPause, .stop, .expandCollapse, .seek])),
    ("state-expanded-follow-along", state(.expandedText, phase: .playing, mode: .followAlong, text: passage, elapsed: 48_000, total: 152_000, spoken: wordRange(in: passage, word: "ferry"), controls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear])),
    ("state-expanded-follow-along-middle", state(.expandedText, phase: .playing, mode: .followAlong, text: longPassage, elapsed: 96_000, total: 320_000, spoken: wordRange(in: longPassage, linePrefix: "Paragraph 5.", word: "ferry"), controls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear])),
    ("state-expanded-preview", state(.expandedDictation, phase: .recording, text: previewDraft, elapsed: 9_000, cursor: previewDraft.utf16.count, controls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor], destination: "Into Draft", previewText: previewPending, previewLocation: previewDraft.utf16.count)),
    ("state-expanded-preview-middle", state(.expandedDictation, phase: .recording, text: previewMiddleDraft, elapsed: 9_000, cursor: previewMiddleLocation, controls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor], destination: "Into Draft", previewText: previewMiddlePending, previewLocation: previewMiddleLocation)),
    ("state-expanded-draft", state(.expandedText, phase: .idle, mode: .draft, text: passage, cursor: passage.utf16.count, controls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])),
    ("state-expanded-draft-empty", state(.expandedText, phase: .idle, mode: .draft, text: "", cursor: 0, controls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])),
    ("phase-compact-dictation-paused", state(.compactDictation, phase: .paused, elapsed: 12_000, controls: [.playPause, .stop, .cancel, .expandCollapse])),
    ("phase-compact-dictation-finishing", state(.compactDictation, phase: .finishing, elapsed: 12_000, controls: [.stop, .cancel, .expandCollapse])),
    ("phase-compact-dictation-delivering", state(.compactDictation, phase: .delivering, elapsed: 12_000, controls: [.stop, .cancel, .expandCollapse], destination: "Into Chrome")),
    ("phase-compact-dictation-failed", state(.compactDictation, phase: .failed, elapsed: 12_000, message: "Transcription failed after retrying.", controls: [.expandCollapse, .retry, .discard])),
    ("phase-expanded-dictation-finishing", state(.expandedDictation, phase: .finishing, text: dictationText, elapsed: 12_000, cursor: dictationText.utf16.count, controls: [.stop, .cancel, .expandCollapse, .textEditor])),
    ("phase-expanded-dictation-delivering", state(.expandedDictation, phase: .delivering, text: dictationText, elapsed: 12_000, cursor: dictationText.utf16.count, controls: [.stop, .cancel, .expandCollapse], destination: "Into Chrome")),
    ("phase-expanded-dictation-failed", state(.expandedDictation, phase: .failed, text: dictationText, elapsed: 12_000, cursor: dictationText.utf16.count, message: "Transcription failed after retrying.", controls: [.expandCollapse, .retry, .discard, .textEditor])),
    ("phase-compact-playback-loading", state(.compactPlayback, phase: .loading, text: passage, controls: [.expandCollapse, .stop])),
    ("phase-expanded-follow-along-loading", state(.expandedText, phase: .loading, mode: .followAlong, text: passage, controls: [.expandCollapse, .stop, .copy, .clear])),
    ("phase-expanded-selection-notes", state(.expandedText, phase: .playing, mode: .draft, text: notesText, elapsed: 12_000, total: 30_000, cursor: notesText.utf16.count, controls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor], readingSource: .selection)),
    ("phase-idle-message", state(.idle, phase: .idle, message: "Select text or type a draft.", controls: [.microphone, .paste, .speaker])),
    ("message-one-line", state(.idle, phase: .idle, message: messageOneLine, controls: [.microphone, .paste, .speaker])),
    ("message-two-lines", state(.compactDictation, phase: .failed, elapsed: 12_000, message: messageTwoLines, controls: [.expandCollapse, .retry, .discard])),
    ("message-three-lines", state(.compactDictation, phase: .failed, elapsed: 12_000, message: messageThreeLines, controls: [.expandCollapse, .retry, .discard])),
]

let appearances: [(String, CapsuleAppearance)] = [
    ("light", CapsuleAppearance(isDark: false)),
    ("dark", CapsuleAppearance(isDark: true)),
]

for (appearanceName, appearance) in appearances {
    for (variantName, viewState) in variants {
        let url = outputDirectory.appendingPathComponent("\(variantName)-\(appearanceName).png")
        try CapsuleSnapshot.writePNG(state: viewState, appearance: appearance, to: url, scale: CapsuleSnapshot.defaultScale)
    }
}

@MainActor
final class OverviewView: NSView {
    struct Column {
        let title: String
        let appearance: CapsuleAppearance
        let rows: [(name: String, image: NSImage, size: CGSize)]
    }

    let columns: [Column]
    let rowHeights: [CGFloat]
    let columnWidth: CGFloat
    let labelHeight: CGFloat = 22
    let gap: CGFloat = 14
    let margin: CGFloat = 20

    override var isFlipped: Bool { true }

    init(columns: [Column], rowHeights: [CGFloat], columnWidth: CGFloat) {
        self.columns = columns
        self.rowHeights = rowHeights
        self.columnWidth = columnWidth
        let width = margin * 2 + CGFloat(columns.count) * columnWidth + CGFloat(max(0, columns.count - 1)) * margin
        let height = margin * 2 + rowHeights.reduce(0, +)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        for (index, column) in columns.enumerated() {
            let x = margin + CGFloat(index) * (columnWidth + margin)
            let background = column.appearance.isDark
                ? NSColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 1)
                : NSColor(srgbRed: 0.92, green: 0.93, blue: 0.95, alpha: 1)
            background.setFill()
            NSRect(x: x, y: margin, width: columnWidth, height: bounds.height - 2 * margin).fill()
            let labelColor = column.appearance.isDark
                ? NSColor(srgbRed: 0.92, green: 0.93, blue: 0.95, alpha: 1)
                : NSColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 1)
            var y = margin
            for (rowIndex, row) in column.rows.enumerated() {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: labelColor,
                ]
                NSAttributedString(string: "\(row.name) — \(column.title)", attributes: attributes).draw(at: NSPoint(x: x + 10, y: y + 2))
                let imageY = y + labelHeight
                let target = NSRect(x: x + (columnWidth - row.size.width) / 2, y: imageY, width: row.size.width, height: row.size.height)
                row.image.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                y += rowHeights[rowIndex]
            }
        }
        context.restoreGraphicsState()
    }
}

@MainActor
final class EdgeScreenView: NSView {
    let capsuleAppearance: CapsuleAppearance
    let cardImage: NSImage
    let cardVisibleFrame: CGRect
    let title: String

    override var isFlipped: Bool { true }

    init(appearance: CapsuleAppearance, cardImage: NSImage, cardVisibleFrame: CGRect, screenSize: CGSize, title: String) {
        self.capsuleAppearance = appearance
        self.cardImage = cardImage
        self.cardVisibleFrame = cardVisibleFrame
        self.title = title
        super.init(frame: NSRect(origin: .zero, size: screenSize))
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        let desktop = capsuleAppearance.isDark
            ? NSColor(srgbRed: 0.16, green: 0.18, blue: 0.22, alpha: 1)
            : NSColor(srgbRed: 0.80, green: 0.83, blue: 0.88, alpha: 1)
        desktop.setFill()
        bounds.fill()
        let topBar = capsuleAppearance.isDark
            ? NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1)
            : NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 1)
        topBar.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 24).fill()
        let labelColor = capsuleAppearance.isDark
            ? NSColor(srgbRed: 0.90, green: 0.92, blue: 0.95, alpha: 1)
            : NSColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: labelColor,
        ]
        NSAttributedString(string: "Top edge of screen — \(title)", attributes: attributes).draw(at: NSPoint(x: 14, y: 4))
        let cardX = cardVisibleFrame.minX - CapsuleMetrics.shadowInset
        let cardTop = bounds.height - cardVisibleFrame.maxY - CapsuleMetrics.shadowInset
        cardImage.draw(
            in: NSRect(x: cardX, y: cardTop, width: cardImage.size.width, height: cardImage.size.height),
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
        context.restoreGraphicsState()
    }
}

var columnRows: [[(name: String, image: NSImage, size: CGSize)]] = []
var rowHeights: [CGFloat] = Array(repeating: 0, count: variants.count)
var maxWidth: CGFloat = 0
let overviewScale = CapsuleSnapshot.defaultScale
let overviewLabelHeight: CGFloat = 22
let overviewGap: CGFloat = 14
for (_, appearance) in appearances {
    var rows: [(name: String, image: NSImage, size: CGSize)] = []
    for (index, variant) in variants.enumerated() {
        let rep = CapsuleSnapshot.render(state: variant.1, appearance: appearance, scale: overviewScale)
        let size = rep?.size ?? .zero
        let image = NSImage(size: size)
        if let rep { image.addRepresentation(rep) }
        rows.append((variant.0, image, size))
        maxWidth = max(maxWidth, size.width)
        rowHeights[index] = max(rowHeights[index], size.height + overviewLabelHeight + overviewGap)
    }
    columnRows.append(rows)
}
let overviewColumns = appearances.enumerated().map { entry in
    OverviewView.Column(title: entry.element.0, appearance: entry.element.1, rows: columnRows[entry.offset])
}
let overview = OverviewView(columns: overviewColumns, rowHeights: rowHeights, columnWidth: maxWidth)
overview.layoutSubtreeIfNeeded()
let overviewWidth = overview.bounds.width
let overviewHeight = overview.bounds.height
if let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int((overviewWidth * overviewScale).rounded()),
    pixelsHigh: Int((overviewHeight * overviewScale).rounded()),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) {
    rep.size = NSSize(width: overviewWidth, height: overviewHeight)
    if let context = NSGraphicsContext(bitmapImageRep: rep) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        overview.displayIgnoringOpacity(overview.bounds, in: context)
        NSGraphicsContext.restoreGraphicsState()
        if let data = rep.representation(using: .png, properties: [:]) {
            try data.write(to: outputDirectory.appendingPathComponent("overview.png"), options: .atomic)
        }
    }
}

for (appearanceName, appearance) in appearances {
    let edgeState = state(
        .expandedText,
        phase: .playing,
        mode: .followAlong,
        text: longPassage,
        elapsed: 20_000,
        total: 200_000,
        spoken: wordRange(in: longPassage, linePrefix: "Paragraph 3.", word: "harbor"),
        controls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear]
    )
    let edgeSize = CapsuleLayout.size(for: edgeState, measuredDictationTextHeight: nil)
    let edgeScreen = CapsuleScreen(
        frame: CGRect(x: 0, y: 0, width: 900, height: 420),
        visibleFrame: CGRect(x: 0, y: 0, width: 900, height: 396)
    )
    guard let placement = CapsulePlacement.place(anchor: nil, position: .topCenter, size: edgeSize, anchorWidth: CapsuleLayout.width(for: edgeState), screens: [edgeScreen]),
          let cardRep = CapsuleSnapshot.render(state: edgeState, appearance: appearance, scale: CapsuleSnapshot.defaultScale) else { continue }
    let cardImage = NSImage(size: cardRep.size)
    cardImage.addRepresentation(cardRep)
    let edgeView = EdgeScreenView(
        appearance: appearance,
        cardImage: cardImage,
        cardVisibleFrame: placement.visibleFrame,
        screenSize: edgeScreen.frame.size,
        title: "expanded card shifts down just enough while open, then returns on collapse"
    )
    edgeView.layoutSubtreeIfNeeded()
    let edgeWidth = edgeView.bounds.width
    let edgeHeight = edgeView.bounds.height
    if let outRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int((edgeWidth * CapsuleSnapshot.defaultScale).rounded()),
        pixelsHigh: Int((edgeHeight * CapsuleSnapshot.defaultScale).rounded()),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) {
        outRep.size = NSSize(width: edgeWidth, height: edgeHeight)
        if let context = NSGraphicsContext(bitmapImageRep: outRep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            edgeView.displayIgnoringOpacity(edgeView.bounds, in: context)
            NSGraphicsContext.restoreGraphicsState()
            if let data = outRep.representation(using: .png, properties: [:]) {
                try data.write(to: outputDirectory.appendingPathComponent("edge-top-\(appearanceName).png"), options: .atomic)
            }
        }
    }
}

print("kind\tkey\tvalue")
for (appearanceName, appearance) in appearances {
    let palette = CapsulePalette.palette(for: appearance)
    let colors: [(String, CapsuleColor)] = [
        ("background", palette.background),
        ("foreground", palette.foreground),
        ("mutedForeground", palette.mutedForeground),
        ("border", palette.border),
        ("divider", palette.divider),
        ("hover", palette.hover),
        ("active", palette.active),
        ("red", palette.red),
        ("blue", palette.blue),
        ("blueTrack", palette.blueTrack),
        ("scrollThumb", palette.scrollThumb),
    ]
    for (key, color) in colors {
        print("color\t\(appearanceName).\(key)\t\(color.hexString)")
    }
    print("metric\t\(appearanceName).unspokenOpacity\t\(palette.unspokenOpacity)")
    print("metric\t\(appearanceName).cornerRadius\t\(CapsuleMetrics.cornerRadius)")
    print("metric\t\(appearanceName).borderWidth\t\(CapsuleMetrics.borderWidth)")
    print("metric\t\(appearanceName).compactHeight\t\(CapsuleMetrics.compactHeight)")
}
let sizeSamples: [(String, CapsuleViewState)] = [
    ("idle", state(.idle, phase: .idle, controls: [.microphone, .paste, .speaker])),
    ("compactDictation", state(.compactDictation, phase: .recording)),
    ("expandedDictation", state(.expandedDictation, phase: .recording, text: dictationText)),
    ("compactPlayback", state(.compactPlayback, phase: .playing)),
    ("expandedText", state(.expandedText, phase: .idle, mode: .draft)),
]
for (name, viewState) in sizeSamples {
    let width = CapsuleLayout.size(for: viewState, measuredDictationTextHeight: nil).width
    let height = CapsuleLayout.size(for: viewState, measuredDictationTextHeight: nil).height
    print("size\t\(name)\t\(Int(width))x\(Int(height))")
}
for (name, message) in [("one-line", messageOneLine), ("two-lines", messageTwoLines), ("three-lines", messageThreeLines)] {
    let messageState = state(.compactDictation, phase: .failed, elapsed: 12_000, message: message, controls: [.expandCollapse, .retry, .discard])
    if let layout = CapsuleLayout.messageLayout(for: messageState) {
        print("message\t\(name)\t\(layout.lineCount) lines \(Int(layout.cardWidth))x\(Int(layout.blockHeight))")
    }
}
SWIFT

rm -rf "$SCRATCH/src"
mkdir -p "$SCRATCH/src"
for source in "$ROOT"/Sources/AmapoaniCore/*.swift; do
    cp "$source" "$SCRATCH/src/$(basename "$source")"
done
for source in "$ROOT"/Sources/AmapoaniUI/Capsule/*.swift; do
    sed '/^import AmapoaniCore$/d; /^import AmapoaniUI$/d; s/AmapoaniCore\.TextRange/TextRange/g' "$source" > "$SCRATCH/src/$(basename "$source")"
done
cp "$SCRATCH/main.swift" "$SCRATCH/src/main.swift"

swiftc -O -swift-version 6 -o "$SCRATCH/capsule-screenshots" \
    "$SCRATCH"/src/*.swift \
    -framework AppKit

"$SCRATCH/capsule-screenshots" "$OUT" > "$OUT/metrics.txt"

python3 - "$ROOT" "$OUT/metrics.txt" "$OUT/../comparison.md" <<'PY'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
metrics_path = Path(sys.argv[2])
out_path = Path(sys.argv[3])
html = (root / "docs/specs/Minimalist-Desktop-Capsule-Prototype.html").read_text()
spec = (root / "docs/specs/capsule-redesign-specification.md").read_text()

root_match = re.search(r":root\s*\{(.*?)\}", html, re.S)
dark_match = re.search(r"@media \(prefers-color-scheme: dark\)\s*\{.*?:root\s*\{(.*?)\}", html, re.S)

def tokens(block):
    result = {}
    for name, value in re.findall(r"--cap-([a-z-]+):\s*([^;]+);", block or ""):
        hex_match = re.search(r"#[0-9A-Fa-f]{6}", value)
        if hex_match:
            result[name] = hex_match.group(0)[1:].upper()
        else:
            result[name] = value.strip()
    return result

light_tokens = tokens(root_match.group(1) if root_match else "")
dark_tokens = tokens(dark_match.group(1) if dark_match else "")

metrics = {}
for line in metrics_path.read_text().splitlines():
    parts = line.split("\t")
    if len(parts) >= 3:
        metrics[(parts[0], parts[1])] = parts[2]

mapping = [
    ("bg", "background"),
    ("fg", "foreground"),
    ("fg-muted", "mutedForeground"),
    ("border", "border"),
    ("divider", "divider"),
    ("hover", "hover"),
    ("active", "active"),
    ("red", "red"),
    ("blue", "blue"),
    ("blue-track", "blueTrack"),
    ("scroll-thumb", "scrollThumb"),
]

lines = []
lines.append("Prototype reference: `docs/specs/Minimalist-Desktop-Capsule-Prototype.html` (CSS tokens and layout units).")
lines.append("")
lines.append("The prototype is HTML/CSS at 1x, so it was not rendered: no browser or web view was launched and no new software was installed. Sizes and colours of both follow instead.")
lines.append("")
lines.append("## Colours")
lines.append("")
lines.append("| Token | Prototype light | Capsule light | Prototype dark | Capsule dark |")
lines.append("| --- | --- | --- | --- | --- |")
for ref, key in mapping:
    lines.append("| `{}` | `#{}` | `#{}` | `#{}` | `#{}` |".format(
        ref,
        light_tokens.get(ref, "?"),
        metrics.get(("color", "light." + key), "?"),
        dark_tokens.get(ref, "?"),
        metrics.get(("color", "dark." + key), "?"),
    ))
lines.append("")
lines.append("| Token | Prototype | Capsule light | Capsule dark |")
lines.append("| --- | --- | --- | --- |")
lines.append("| unspoken word opacity | 0.40 | {} | {} |".format(
    metrics.get(("metric", "light.unspokenOpacity"), "?"),
    metrics.get(("metric", "dark.unspokenOpacity"), "?"),
))
lines.append("")
lines.append("## Sizes")
lines.append("")
lines.append("| State | Specification / prototype | Capsule |")
lines.append("| --- | --- | --- |")
rows = [
    ("Idle", "116 x 38", "idle"),
    ("Compact Dictation", "210 x 38", "compactDictation"),
    ("Expanded Dictation", "360 wide, auto-grow 64-260 plus 38 bar and 1 divider", "expandedDictation"),
    ("Compact Playback", "256 x 38", "compactPlayback"),
    ("Expanded Follow Along / Draft", "360 wide, text box auto-grows 72-108 with 10 px insets plus 38 bar and 1 divider", "expandedText"),
]
for label, ref, key in rows:
    lines.append("| {} | {} | {} |".format(label, ref, metrics.get(("size", key), "?")))
lines.append("")
lines.append("Shared tokens: border {} px, corner radius {} px, compact row height {} px (prototype: border 1 px, radius 6 px, row 36 px plus 2 px border).".format(
    metrics.get(("metric", "light.borderWidth"), "?"),
    metrics.get(("metric", "light.cornerRadius"), "?"),
    metrics.get(("metric", "light.compactHeight"), "?"),
))
lines.append("")
lines.append("See `owner-notes.md` for the visible differences and the questions for the owner.")
out_path.write_text("\n".join(lines) + "\n")
print("wrote", len(metrics), "metrics and", out_path)
PY

echo "screenshots written to $OUT"
