#!/usr/bin/env python3
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

FAULTS = [
    (
        "text mask is no longer clipped to the rounded shape",
        "Sources/AmapoaniUI/Capsule/CapsuleView.swift",
        """        if let clipPath {
            clipPath.addClip()
        }""",
        """        if let clipPath {
            _ = clipPath
        }""",
        "expandedCardContentStaysInsideRoundedShapeAtEveryCorner",
    ),
    (
        "progress bar is no longer clipped to the rounded shape",
        "Sources/AmapoaniUI/Capsule/CapsuleScrubber.swift",
        "        NSBezierPath(roundedRect: bounds, xRadius: clipRadius, yRadius: clipRadius).addClip()",
        "        _ = clipRadius",
        "progressBarStaysInsideRoundedShapeAndWholeWidthSeeks",
    ),
    (
        "dictation stripe no longer spans its full width",
        "Sources/AmapoaniUI/Capsule/CapsuleView.swift",
        "            NSRect(x: innerRect.minX, y: innerRect.minY, width: 3, height: innerRect.height).fill()",
        "            NSRect(x: innerRect.minX, y: innerRect.minY, width: 1, height: innerRect.height).fill()",
        "dividerDoesNotBreakEdgeMarksOrDictationStripe",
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
                timeout=600,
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
    out = ROOT / "evidence/T2-5/faults.txt"
    out.write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    return 0 if caught == len(FAULTS) else 1


if __name__ == "__main__":
    sys.exit(main())
