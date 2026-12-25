import Testing
import AmapoaniCore

private enum SpecState: String, CaseIterable {
    case idle, recording, paused, finishing, delivering
    case readingLoading, readingPlaying, readingPaused, failed
}

private enum SpecCell {
    case startDictation
    case finishDictation
    case stopThenDictate
    case read
    case stopReading
    case toggle
    case hide
    case ignored
}

private struct SpecRow {
    let dictate: SpecCell
    let read: SpecCell
    let toggleDraft: SpecCell
    let escapeWithKeyboard: SpecCell
    let escapeWithout: SpecCell
}

private func specRow(_ state: SpecState) -> SpecRow {
    switch state {
    case .idle:
        SpecRow(dictate: .startDictation, read: .read, toggleDraft: .toggle,
                escapeWithKeyboard: .hide, escapeWithout: .ignored)
    case .recording, .paused:
        SpecRow(dictate: .finishDictation, read: .ignored, toggleDraft: .toggle,
                escapeWithKeyboard: .finishDictation, escapeWithout: .finishDictation)
    case .finishing, .delivering:
        SpecRow(dictate: .ignored, read: .ignored, toggleDraft: .toggle,
                escapeWithKeyboard: .hide, escapeWithout: .ignored)
    case .readingLoading, .readingPlaying, .readingPaused:
        SpecRow(dictate: .stopThenDictate, read: .stopReading, toggleDraft: .toggle,
                escapeWithKeyboard: .stopReading, escapeWithout: .stopReading)
    case .failed:
        SpecRow(dictate: .ignored, read: .ignored, toggleDraft: .toggle,
                escapeWithKeyboard: .hide, escapeWithout: .ignored)
    }
}

@MainActor
private func viewState(_ state: SpecState, expanded: Bool) throws -> CapsuleViewState {
    let store = InteractionStore()
    _ = store.apply(.show(now: 0))
    switch state {
    case .idle:
        break
    case .recording, .paused, .finishing, .delivering, .failed:
        let destination: DictationDestination =
            state == .delivering ? .verified(label: "Notes") : .none
        let effects = store.apply(.startDictation(expanded: false, destination: destination))
        let taskID = try #require(effects.compactMap { effect -> SpeechTaskID? in
            if case .startDictation(let start) = effect { return start.taskID }
            return nil
        }.first)
        if state == .paused {
            _ = store.apply(.toggleDictationPause)
        }
        if state == .finishing || state == .delivering || state == .failed {
            _ = store.apply(.finishDictation)
        }
        if state == .delivering {
            _ = store.apply(.dictationFinished(taskID: taskID, remainingText: "Words"))
        }
        if state == .failed {
            _ = store.apply(.dictationFailed(taskID: taskID, message: "First", recordingKept: true))
            _ = store.apply(.dictationFailed(taskID: taskID, message: "Second", recordingKept: true))
        }
    case .readingLoading, .readingPlaying, .readingPaused:
        _ = store.apply(.changeDraft(text: "Read me aloud", selection: TextRange(location: 0, length: 0)))
        let effects = store.apply(.startReading(
            ReadingRequest(source: .draft, text: "Read me aloud", language: .english, voice: .heart)))
        let taskID = try #require(effects.compactMap { effect -> SpeechTaskID? in
            if case .startReading(let start) = effect { return start.taskID }
            return nil
        }.first)
        if state != .readingLoading {
            _ = store.apply(.readingPlaying(taskID: taskID))
        }
        if state == .readingPaused {
            _ = store.apply(.togglePlayback)
        }
    }
    if expanded {
        _ = store.apply(.expand)
    }
    return store.state.viewState
}

private func expectedPhase(_ state: SpecState) -> CapsulePhase {
    switch state {
    case .idle: .idle
    case .recording: .recording
    case .paused, .readingPaused: .paused
    case .finishing: .finishing
    case .delivering: .delivering
    case .readingLoading: .loading
    case .readingPlaying: .playing
    case .failed: .failed
    }
}

private func matches(_ cell: SpecCell, _ decision: CapsuleKeyDecision) -> Bool {
    switch (cell, decision) {
    case (.startDictation, .perform(.startDictation)),
         (.finishDictation, .perform(.finishDictation)),
         (.stopThenDictate, .perform(.stopReadingAndStartDictation)),
         (.read, .perform(.readAloud)),
         (.stopReading, .perform(.stopPlayback)),
         (.stopReading, .perform(.cancelSpeechTask)),
         (.toggle, .perform(.toggleDraft)),
         (.hide, .perform(.hide)):
        true
    case (.ignored, .ignore(let reason)):
        !reason.isEmpty
    default:
        false
    }
}

@MainActor
@Test(arguments: [false, true])
func everyKeyFollowsTheShortcutTableInEveryState(expanded: Bool) throws {
    for state in SpecState.allCases {
        let view = try viewState(state, expanded: expanded)
        #expect(view.phase == expectedPhase(state), "setup \(state) expanded \(expanded)")
        let activity = CapsuleKeyActivity(view)
        let row = specRow(state)
        for keyboard in [false, true] {
            let cells: [(CapsuleToggleKey, SpecCell)] = [
                (.dictate, row.dictate),
                (.read, row.read),
                (.toggleDraft, row.toggleDraft),
                (.escape, keyboard ? row.escapeWithKeyboard : row.escapeWithout),
            ]
            for (key, cell) in cells {
                let decision = CapsuleKeyPolicy.decide(
                    key, activity: activity, capsuleHasKeyboard: keyboard)
                #expect(
                    matches(cell, decision),
                    "\(key) in \(state) expanded \(expanded) keyboard \(keyboard): \(decision)")
            }
        }
    }
}

@MainActor
@Test func escapeIsOwnedEverywhereOnlyWhileReadingOrRecording() throws {
    let owned: Set<SpecState> = [
        .recording, .paused, .readingLoading, .readingPlaying, .readingPaused,
    ]
    for expanded in [false, true] {
        for state in SpecState.allCases {
            let activity = CapsuleKeyActivity(try viewState(state, expanded: expanded))
            #expect(activity.ownsEscapeEverywhere == owned.contains(state), "\(state) \(expanded)")
        }
    }
    #expect(CapsuleKeyActivity.starting.ownsEscapeEverywhere)
}
