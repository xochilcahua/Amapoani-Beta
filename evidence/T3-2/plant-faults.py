import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

MUTATIONS = [
    (
        "Compact dictation runs expanded previews",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "guardsession.expanded",
        "guard session.expanded, !session.previewInFlight else { return }",
        "guard session.expanded || true, !session.previewInFlight else { return }",
        "previewsOnlyRunForExpandedDictation",
    ),
    (
        "Retry resends committed audio",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "rangecommitted",
        "let range = session.committedFrame..<max(session.committedFrame, end)",
        "let range = 0..<max(session.committedFrame, end)",
        "retrySendsOnlyUncommittedAudioSoNothingIsDoubled",
    ),
    (
        "Delivery skips the second destination check",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "checkdelivery",
        "        if check != .verified {\n            completeDelivery(session, outcome: Self.outcome(for: check))\n            return\n        }",
        "        if false && check != .verified {\n            completeDelivery(session, outcome: Self.outcome(for: check))\n            return\n        }",
        "destinationIsCheckedAgainBeforeDelivery",
    ),
    (
        "Failed preview leaves preview busy forever",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "previewfailure",
        "                guard session.phase == .recording || session.phase == .paused else { return }\n                session.previewInFlight = false\n                session.previewTask = nil\n            }\n        }\n    }",
        "                guard session.phase == .recording || session.phase == .paused else { return }\n                session.previewInFlight = true\n                session.previewTask = nil\n            }\n        }\n    }",
        "twoFailedPreviewsInARowDoNotStopLaterPreviews",
    ),
    (
        "Short recording is sent to the engine",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "shortrecording",
        "        if end < 4_800, !session.hasCommittedText {\n            hasSpeech = false",
        "        if false, !session.hasCommittedText {\n            hasSpeech = false",
        "shortRecordingUnderPointThreeSecondsEndsQuietly",
    ),
    (
        "Recording engine failure drops the kept recording",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "recordingkept",
        "        session.phase = .failed\n        emit(.failed(\n            taskID: session.taskID,\n            message: Self.message(for: error),\n            recordingKept: true))\n    }\n\n    private func handleFatalRecordingIssue(",
        "        session.phase = .failed\n        emit(.failed(\n            taskID: session.taskID,\n            message: Self.message(for: error),\n            recordingKept: false))\n    }\n\n    private func handleFatalRecordingIssue(",
        "engineFailureDuringSegmentWhileRecordingKeepsAudio",
    ),
    (
        "Segment failure is not retried silently",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "silentretry",
        "                    guard !retried else {",
        "                    guard false else {",
        "segmentFailureRetriesSilentlyWhileRecording",
    ),
    (
        "Foreign text is kept without a repair",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "foreignrepair",
        "        guard ForeignLanguageGuard.isForeign(text) else { return text }",
        "        guard false else { return text }",
        "segmentForeignTextIsRepaired",
    ),
    (
        "Time limit loses the app's message",
        "Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift",
        "timelimitmessage",
        "? \"Time limit reached. Finish to keep the transcript.\"",
        "? \"Time limit reached.\"",
        "textLimitEndsRecordingNormallyAndKeepsText",
    ),
]


def main():
    env = dict(os.environ)
    env.pop("AMAPOANI_SPEECH_MODELS", None)
    rows = []
    for name, relative, _key, old, new, test_filter in MUTATIONS:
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
                env=env,
                capture_output=True,
                text=True,
            )
            output = result.stdout + "\n" + result.stderr
            failures = re.findall(r'✘ Test "([^"]+)"', output)
            if not failures:
                failures = re.findall(r"✘ Test (\S+?)(?:\(| recorded)", output)
            if not failures and result.returncode != 0:
                failures = re.findall(r"error: .+", output)
            unique = []
            for failure in failures:
                if failure not in unique:
                    unique.append(failure)
            if result.returncode == 0 or not unique:
                print(f"fault not caught: {name}", file=sys.stderr)
                return 1
            for failure in unique:
                rows.append((name, failure, result.returncode))
        finally:
            path.write_text(original)
    subprocess.run(
        ["swift", "build", "--build-tests"],
        cwd=ROOT,
        env=env,
        capture_output=True,
        text=True,
    )
    print("| Fault | Failing test | Exit |")
    print("| --- | --- | ---: |")
    for name, failure, code in rows:
        print(f"| {name} | {failure} | {code} |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
