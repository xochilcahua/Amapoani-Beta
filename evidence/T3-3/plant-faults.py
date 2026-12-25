import pathlib
import subprocess
import sys


ROOT = pathlib.Path(__file__).resolve().parents[2]
FAULTS = [
    (
        "F1-drop-idle-reschedule",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        "        syncIdleTimer()\n",
        "\n",
        "automaticUnloadCountsSleepAndReschedulesEarlyTick",
    ),
    (
        "F2-allow-service-during-dictation",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """        if case .dictation = store.state.activity {
            return "Finish recording before reading a selection."
        }""",
        """        if false {
            return "Finish recording before reading a selection."
        }""",
        "serviceReadRejectsEmptyAndActiveDictationIncludingDelivery",
    ),
    (
        "F3-drop-invocation-guard-on-paste",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """            let result = await dependencies.clipboard.readText()
            guard store.state.isVisible, store.state.invocation?.id == invocationID else { return }""",
        """            let result = await dependencies.clipboard.readText()
            guard store.state.isVisible else { return }""",
        "pasteWhileHiddenAndReopenedDiscardsStaleInvocation",
    ),
    (
        "F4-skip-mic-key-release-on-quit",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        "            dependencies.microphoneKey.releaseOnQuit()",
        "",
        "microphoneKeyConfigurationAndQuitReleaseCleanly",
    ),
    (
        "F5-drop-handoff-retries",
        ROOT / "Sources/AmapoaniFeatures/Shell/LaunchHandoff.swift",
        "        for attempt in 0..<3 {",
        "        for attempt in 0..<1 {",
        "transientPortRaceRetriesAndSucceeds",
    ),
    (
        "F6-skip-mic-shortcut-rollback",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        "            if status != .active {",
        "            if false {",
        "failedMicrophoneKeyConfigurationUnbindsShortcut",
    ),
    (
        "F7-preview-runs-mic-key",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """    public func handleMicrophoneKeyRequested() {
        guard !dependencies.configuration.isPreviewBesideInstalledApp else { return }""",
        """    public func handleMicrophoneKeyRequested() {""",
        "previewBesideInstalledAppLeavesMicrophoneKeyCompletelyAlone",
    ),
    (
        "F8-mic-key-double-wait-and-late-set",
        ROOT / "Sources/AmapoaniDesktop/MicrophoneKey.swift",
        """            if state.releaseStarted {
                guard let deadline = state.deadline else { return nil }
                return (false, deadline)
            }""",
        """            if false {
                return nil
            }""",
        "releaseOnQuitWhileConfigureIsReadingPreventsSetAndDoubleQuitDoesNotDoubleWait",
    ),
    (
        "F9-focus-before-capture",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """    private func captureInvocation(_ invocationID: InvocationID) {
        Task { @MainActor [weak self] in""",
        """    private func captureInvocation(_ invocationID: InvocationID) {
        focusPanelIfPolicyAllows()
        Task { @MainActor [weak self] in""",
        "captureCompletesBeforeFocusAndHiddenInvocationNeverFocuses",
    ),
    (
        "F10-editing-only-focuses-panel",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """        guard dependencies.configuration.focusPolicy == .afterShortcut,
              store.state.isVisible else {""",
        "        guard store.state.isVisible else {",
        "focusPolicyEditingOnlyNeverFocusesInIdleOrCompact",
    ),
    (
        "F11-destination-owner-no-cache",
        ROOT / "Sources/AmapoaniFeatures/Shell/InvocationDestinationOwner.swift",
        """        if focus.isKey,
           let currentCapture,
           capturedFocusLossCount == focus.focusLossCount {
            return currentCapture
        }""",
        """        if false,
           focus.isKey,
           let currentCapture,
           capturedFocusLossCount == focus.focusLossCount {
            return currentCapture
        }""",
        "invocationDestinationOwnerCachesAndClearsAcrossInvocations",
    ),
    (
        "F12-shell-ignores-end-invocation",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """        if !store.state.isVisible {
            if let endingInvocation {
                dependencies.selection.endInvocation(endingInvocation)
            } else {
                dependencies.selection.endInvocation()
            }
            dependencies.capsule.hide()
        }""",
        """        if !store.state.isVisible {
            dependencies.capsule.hide()
        }""",
        "startDictationDoesNotPerformLateShellDestinationCapture",
    ),
    (
        "F13-capsule-panel-ignores-non-editing-focus",
        ROOT / "Sources/AmapoaniUI/Capsule/CapsulePanel.swift",
        "        let allowed = stateAllowsKeyFocus || allowsNonEditingKeyFocus",
        "        let allowed = stateAllowsKeyFocus",
        "panelNeverTakesFocusInIdleOrCompactAndOnlyForInlineEditing",
    ),
    (
        "F14-dictation-keeps-stale-dest-when-not-key",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """        let destination: DictationDestination = dependencies.capsule.isKeyWindow
            ? (store.state.invocation?.destination ?? .none)
            : .none""",
        "        let destination: DictationDestination = store.state.invocation?.destination ?? .none",
        "startDictationStartsImmediatelyWithoutWaitingWhenNotKey",
    ),
    (
        "F15-late-end-erases-newer-invocation",
        ROOT / "Sources/AmapoaniFeatures/Shell/InvocationDestinationOwner.swift",
        "        if id >= currentInvocationID {",
        "        if true {",
        "invocationDestinationOwnerHandlesLateEndAndKeyboardFocus",
    ),
    (
        "F16-expanded-capsule-skips-editor-focus",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """        if store.state.isExpanded, store.state.viewState.isEnabled(.textEditor) {
            dependencies.capsule.focusEditorIfEditable()
        } else {""",
        """        if false {
            dependencies.capsule.focusEditorIfEditable()
        } else {""",
        "expandedCapsuleShownAgainFocusesEditorInBothPolicies",
    ),
    (
        "F17-second-release-on-quit-returns-early",
        ROOT / "Sources/AmapoaniDesktop/MicrophoneKey.swift",
        """            if state.releaseStarted {
                guard let deadline = state.deadline else { return nil }
                return (false, deadline)
            }""",
        """            if state.releaseStarted {
                return nil
            }""",
        "concurrentSecondReleaseOnQuitSharesFirstDeadlineAndDoesNotReturnEarly",
    ),
    (
        "F18-owner-ignores-keyboard-focus",
        ROOT / "Sources/AmapoaniFeatures/Shell/InvocationDestinationOwner.swift",
        "        let focus = await keyboardFocus()",
        "        let focus = CapsuleKeyboardFocus(isKey: true, focusLossCount: 0)",
        "destinationOwnerDecidesByCapsuleKeyboardFocusWithoutForceRefresh",
    ),
    (
        "F19-capture-timeout-disabled",
        ROOT / "Sources/AmapoaniFeatures/Shell/InvocationDestinationOwner.swift",
        "            Task.detached {\n                try? await Task.sleep(nanoseconds: limit)",
        "            Task.detached {\n                try? await Task.sleep(nanoseconds: limit * 20)",
        "destinationCaptureTimesOutWithinOneSecond",
    ),
    (
        "F20-sigterm-handler-fires-twice",
        ROOT / "Sources/AmapoaniFeatures/Shell/TerminationSignalHandler.swift",
        "            guard let self, !self.handled else { return }",
        "            guard let self else { return }",
        "terminationSignalHandlerCallsTerminateOnceAndCancels",
    ),
    (
        "F21-next-launch-skips-stale-mic-repair",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        "           (preferences.microphoneKeyShortcut || dependencies.defaults.bool(forKey: PreferenceKey.ownsMicrophoneKeyMapping)) {",
        "           preferences.microphoneKeyShortcut {",
        "nextLaunchRepairsOwnedMicrophoneKeyWhenShortcutOffOrOnAndSkipsPreviewBesideInstalled",
    ),
    (
        "F22-selection-timeout-too-short",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """    public static let selectionTimeoutNanoseconds = UInt64(
        (DesktopTimeouts.retryTotal + DesktopTimeouts.copyWait + DesktopTimeouts.confirmation) * 1_000_000_000
    )""",
        "    public static let selectionTimeoutNanoseconds: UInt64 = 1_000_000_000",
        "slowSelectionAt2400msSucceedsAndRestoresClipboardWithoutCancelling",
    ),
    (
        "F23-selection-timeout-cancels-worker",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        """    private func readSelectionWithTimeout() async -> SelectionReading {
        let selection = dependencies.selection
        let limit = Self.selectionTimeoutNanoseconds
        return await withCheckedContinuation { continuation in
            let gate = TimeoutOnceGate()
            Task { @MainActor in
                let result = await selection.readSelection()
                if gate.claim() {
                    continuation.resume(returning: result)
                }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: limit)
                if gate.claim() {
                    continuation.resume(returning: .unavailable)
                }
            }
        }
    }""",
        """    private func readSelectionWithTimeout() async -> SelectionReading {
        let selection = dependencies.selection
        let limit = Self.selectionTimeoutNanoseconds
        return await withCheckedContinuation { continuation in
            let gate = TimeoutOnceGate()
            let worker = Task { @MainActor in
                let result = await selection.readSelection()
                if gate.claim() {
                    continuation.resume(returning: result)
                }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: limit)
                if gate.claim() {
                    worker.cancel()
                    continuation.resume(returning: .unavailable)
                }
            }
        }
    }""",
        "timedOutSelectionIsNeverCancelledAndRestoresClipboardAndDeduplicatesReadAloud",
    ),
    (
        "F24-read-aloud-not-deduplicated",
        ROOT / "Sources/AmapoaniFeatures/Shell/AppShell.swift",
        "        guard store.state.activity == .none, activeSelectionRead == nil else { return }",
        "        guard store.state.activity == .none else { return }",
        "timedOutSelectionIsNeverCancelledAndRestoresClipboardAndDeduplicatesReadAloud",
    ),
    (
        "F25-owner-ignores-focus-loss-count",
        ROOT / "Sources/AmapoaniFeatures/Shell/InvocationDestinationOwner.swift",
        """        if focus.isKey,
           let currentCapture,
           capturedFocusLossCount == focus.focusLossCount {
            return currentCapture
        }""",
        """        if focus.isKey,
           let currentCapture {
            return currentCapture
        }""",
        "destinationOwnerInvalidatesHeldCaptureAfterCapsuleLosesKeyFocus",
    ),
]


def main():
    for name, path, old, _, _ in FAULTS:
        assert old in path.read_text(encoding="utf-8"), f"Anchor missing for {name} in {path}"
    rows = ["| Fault | Target | Expected failing test | Caught |", "| --- | --- | --- | --- |"]
    all_caught = True
    for name, path, old, new, expected_test in FAULTS:
        original = path.read_text(encoding="utf-8")
        assert old in original, f"Anchor missing for {name} in {path}"
        try:
            mutated = original.replace(old, new, 1)
            path.write_text(mutated, encoding="utf-8")
            proc = subprocess.run(
                ["swift", "test", "--filter", expected_test],
                cwd=str(ROOT),
                capture_output=True,
                text=True,
            )
            caught = proc.returncode != 0
            all_caught = all_caught and caught
            rows.append(f"| {name} | `{path.name}` | `{expected_test}` | {'YES' if caught else 'NO'} |")
            print(f"{name}: {'CAUGHT' if caught else 'MISSED'}")
        finally:
            path.write_text(original, encoding="utf-8")

    output = "\n".join(rows) + "\n"
    (ROOT / "evidence/T3-3/faults.txt").write_text(output, encoding="utf-8")
    return 0 if all_caught else 1


if __name__ == "__main__":
    sys.exit(main())
