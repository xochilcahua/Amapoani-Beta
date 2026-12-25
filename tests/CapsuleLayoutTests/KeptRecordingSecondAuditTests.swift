import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniUI

@MainActor
private func startKeptRecording(_ store: InteractionStore) throws -> SpeechTaskID {
    let effects = store.apply(.startDictation(expanded: false, destination: .none))
    let start = try #require(
        effects.compactMap { effect -> DictationStart? in
            if case .startDictation(let start) = effect { return start }
            return nil
        }.first)
    return start.taskID
}

@MainActor
private func failTwiceKeepingTheRecording(
    _ store: InteractionStore,
    taskID: SpeechTaskID
) {
    store.apply(.finishDictation)
    _ = store.apply(.dictationFailed(taskID: taskID, message: "First failure", recordingKept: true))
    _ = store.apply(.dictationFailed(taskID: taskID, message: "Second failure", recordingKept: true))
}

@MainActor
private func escapeAction(_ store: InteractionStore) -> CapsuleAction? {
    CapsuleKeyRouter.action(
        for: CapsuleKeyInput(key: "\u{1b}"),
        state: store.state.viewState,
        shortcuts: IsolatedDefaults().shortcuts)
}

@Suite("Kept recording second audit")
@MainActor
struct KeptRecordingSecondAuditTests {
    @Test("Escape hides a failed recording instead of discarding it")
    func escapeHidesFailedRecording() throws {
        let store = InteractionStore()
        _ = store.apply(.show(now: 0))
        let taskID = try startKeptRecording(store)
        failTwiceKeepingTheRecording(store, taskID: taskID)
        #expect(store.state.dictation?.phase == .failed)

        #expect(escapeAction(store) == .hide)
    }

    @Test("Hiding a failed recording keeps it for Retry")
    func hidingKeepsTheRecording() throws {
        let store = InteractionStore()
        _ = store.apply(.show(now: 0))
        let taskID = try startKeptRecording(store)
        failTwiceKeepingTheRecording(store, taskID: taskID)

        _ = store.apply(.hide(now: 0))

        #expect(store.state.isVisible == false)
        #expect(store.state.dictation?.phase == .failed)
        #expect(store.state.activeTaskID == taskID)
        #expect(store.state.viewState.isEnabled(.retry))
        #expect(store.state.viewState.isEnabled(.discard))

        _ = store.apply(.show(now: 0))
        #expect(store.state.dictation?.phase == .failed)
        #expect(store.state.viewState.isEnabled(.retry))
        #expect(store.state.viewState.isEnabled(.discard))
    }

    @Test("Discard still deletes a kept recording")
    func discardStillDeletesTheRecording() throws {
        let store = InteractionStore()
        let taskID = try startKeptRecording(store)
        failTwiceKeepingTheRecording(store, taskID: taskID)

        _ = store.apply(.discardDictation(taskID: taskID))

        #expect(store.state.activity == .none)
        #expect(store.state.dictation == nil)
    }

    @Test("Escape is no longer the hint for Discard")
    func escapeIsNotTheDiscardKey() {
        #expect(CapsuleKeyRouter.route(for: .discard).key != "\u{1b}")
    }
}
