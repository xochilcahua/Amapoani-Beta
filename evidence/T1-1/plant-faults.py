#!/usr/bin/env python3
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

MUTATIONS = [
    (
        "stale reading task ID accepted",
        "Sources/AmapoaniCore/InteractionReducer.swift",
        """    case .readingProgress(let taskID, let progress):
        guard case .reading(var reading) = next.activity, reading.taskID == taskID else { break }""",
        """    case .readingProgress(let taskID, let progress):
        guard case .reading(var reading) = next.activity else { break }""",
        "staleReadingEventsAreRefused",
    ),
    (
        "preferences idle minutes not clamped",
        "Sources/AmapoaniCore/Preferences.swift",
        """    private func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }""",
        """    private func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        value
    }""",
        "everyKeyHandlesMinusOneZeroAndNineNinetyNine",
    ),
    (
        "closing typographic quote gets a stray space",
        "Sources/AmapoaniCore/Text.swift",
        """    private static let closingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "”", "’", "»", "…", "—"]""",
        """    private static let closingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "”", "’", "»", "…"]""",
        "insertDictationAddsNoSpaceBeforeClosingPunctuation",
    ),
    (
        "paste at cursor does not create an undo step",
        "Sources/AmapoaniCore/InteractionReducer.swift",
        """        if result.text != next.draft {
            recordDraftEdit(&next, coalescing: false)
            next.draft = result.text""",
        """        if result.text != next.draft {
            next.lastEditWasTyping = false
            next.draft = result.text""",
        "pasteAtCursorInsertsAndOneUndoRestores",
    ),
    (
        "automatic unload keeps the draft",
        "Sources/AmapoaniCore/InteractionReducer.swift",
        """private func clearDraftForUnload(_ state: inout InteractionState) {
    state.draft = ""
    state.draftUTF16Length = 0""",
        """private func clearDraftForUnload(_ state: inout InteractionState) {
    state.draftUTF16Length = 0""",
        "automaticUnloadRunsAfterTheIntervalWhenHidden",
    ),
    (
        "undo does nothing",
        "Sources/AmapoaniCore/InteractionReducer.swift",
        """        applyDraftSnapshot(&next, snapshot)
        next.lastEditWasTyping = false
        next.lastEditWasDictation = false
        lockAfterDraftEdit(&next, newLength: snapshot.utf16Length)

    case .redoDraft:""",
        """        next.lastEditWasTyping = false
        next.lastEditWasDictation = false
        lockAfterDraftEdit(&next, newLength: snapshot.utf16Length)

    case .redoDraft:""",
        "randomDraftSequencesMatchIndependentModel",
    ),
    (
        "compact segments discarded",
        "Sources/AmapoaniCore/InteractionReducer.swift",
        """        } else {
            dictation.pendingText = TextEditing.joinDictation(dictation.pendingText, trimmed)
            dictation.previewText = ""
            next.activity = .dictation(dictation)
        }""",
        """        } else {
            dictation.previewText = ""
            next.activity = .dictation(dictation)
        }""",
        "randomDraftSequencesMatchIndependentModel",
    ),
    (
        "wrong selectDraft",
        "Sources/AmapoaniCore/InteractionReducer.swift",
        """    case .selectDraft(let range):
        let selection = TextEditing.clampedRange(range, in: next.draft, utf16Count: next.draftUTF16Length)
        next.selection = selection
        next.cursor = selection.length == 0 ? selection.location : selection.location + selection.length""",
        """    case .selectDraft(let range):
        let selection = TextEditing.clampedRange(range, in: next.draft, utf16Count: next.draftUTF16Length)
        next.selection = TextRange(location: selection.location, length: 0)
        next.cursor = selection.length == 0 ? selection.location : selection.location + selection.length""",
        "randomDraftSequencesMatchIndependentModel",
    ),
]


def main():
    rows = []
    for name, relative, old, new, test_filter in MUTATIONS:
        path = ROOT / relative
        original = path.read_text()
        if original.count(old) != 1:
            print(f"mutation pattern not unique for: {name}", file=sys.stderr)
            return 2
        try:
            path.write_text(original.replace(old, new, 1))
            result = subprocess.run(
                ["swift", "test", "--filter", test_filter],
                cwd=ROOT,
                capture_output=True,
                text=True,
            )
            output = result.stdout + result.stderr
            if result.returncode == 0 or "Test run with" not in output or test_filter not in output:
                print(f"fault not caught: {name}", file=sys.stderr)
                return 1
            rows.append((name, test_filter, result.returncode))
        finally:
            path.write_text(original)
    print("| Fault | Failing test | Exit |")
    print("| --- | --- | ---: |")
    for name, test_filter, code in rows:
        print(f"| {name} | {test_filter} | {code} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
