#!/usr/bin/env python3
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

FAULTS = [
    (
        "bottom edge moves on expand",
        "Sources/AmapoaniUI/Capsule/CapsuleGeometry.swift",
        "        var y = clampedAnchor.y\n        if y + height > usable.maxY {",
        "        var y = clampedAnchor.y + (height > CapsuleMetrics.compactHeight ? 10 : 0)\n        if y + height > usable.maxY {",
        "bottomEdgeDoesNotMoveOnExpandAndCollapse",
    ),
    (
        "panel can become key in compact states",
        "Sources/AmapoaniUI/Capsule/CapsuleGeometry.swift",
        """    public static func allowsPanelKeyFocus(_ state: CapsuleViewState) -> Bool {
        textEditorIsEditable(state)
    }""",
        """    public static func allowsPanelKeyFocus(_ state: CapsuleViewState) -> Bool {
        true
    }""",
        "panelNeverTakesFocusInIdleOrCompactAndOnlyForInlineEditing",
    ),
    (
        "marked text composition is overwritten by store update",
        "Sources/AmapoaniUI/Capsule/CapsuleView.swift",
        "        if marked && editable && old != nil {",
        "        if false && marked && editable && old != nil {",
        "typingKeepsCursorAndScrollAndProtectsMarkedText",
    ),
    (
        "follow along leaves unspoken words at full opacity",
        "Sources/AmapoaniUI/Capsule/CapsuleView.swift",
        "            .foregroundColor: palette.foreground.withAlpha(palette.unspokenOpacity).nsColor,",
        "            .foregroundColor: palette.foreground.nsColor,",
        "followAlongDimsUnspokenWordsAndAdvancesSpokenPrefix",
    ),
    (
        "context menu drops Settings",
        "Sources/AmapoaniUI/Capsule/CapsuleMenu.swift",
        '            title: "Settings…",',
        '            title: "Preferences…",',
        "contextMenuContentsComeAsDataAndEmitActions",
    ),
    (
        "scrubber fractions clamp to half the track",
        "Sources/AmapoaniUI/Capsule/CapsuleScrubber.swift",
        "        let clamped = min(max(fraction, 0), 1)",
        "        let clamped = min(max(fraction, 0), 0.5)",
        "scrubberFailurePathsAndAccessibility",
    ),
    (
        "preview drawing no longer reflows following text",
        "Sources/AmapoaniUI/Capsule/CapsuleEditor.swift",
        """    public override func draw(_ dirtyRect: NSRect) {
        if previewText.isEmpty || hasMarkedText() {
            super.draw(dirtyRect)
            return
        }""",
        """    public override func draw(_ dirtyRect: NSRect) {
        if true || previewText.isEmpty || hasMarkedText() {
            super.draw(dirtyRect)
            return
        }""",
        "previewInMiddleMovesFollowingTextInDrawingAndMapsClicks",
    ),
    (
        "button palette change does not request redraw",
        "Sources/AmapoaniUI/Capsule/CapsuleButton.swift",
        """        didSet {
            if oldValue != palette { invalidateDrawing() }
        }""",
        """        didSet {
            if false && oldValue != palette { invalidateDrawing() }
        }""",
        "buttonRedrawIsRequestedWhenDrawingChanges",
    ),
]


def main():
    results = []
    caught = 0
    for name, relative, old, new, test_name in FAULTS:
        path = ROOT / relative
        original = path.read_text()
        if old not in original:
            results.append((name, test_name, "NOT-APPLIED", 1))
            continue
        path.write_text(original.replace(old, new, 1))
        try:
            completed = subprocess.run(
                ["swift", "test", "--filter", test_name],
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=300,
            )
            output = completed.stdout + completed.stderr
            failed = completed.returncode != 0 and "✘ Test" in output
            results.append((name, test_name, "caught" if failed else "MISSED", completed.returncode))
            if failed:
                caught += 1
        finally:
            path.write_text(original)
    lines = ["| Fault | Failing test | Exit |", "| --- | --- | ---: |"]
    for name, test_name, verdict, code in results:
        lines.append("| {} | {} | {} |".format(name, test_name, code if verdict == "caught" else verdict))
    out = ROOT / "evidence/T2-4/faults.txt"
    out.write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    return 0 if caught == len(FAULTS) else 1


if __name__ == "__main__":
    sys.exit(main())
