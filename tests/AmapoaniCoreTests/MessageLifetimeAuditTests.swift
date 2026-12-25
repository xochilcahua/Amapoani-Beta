import Foundation
import Testing
import AmapoaniCore

@MainActor
private func startMessageDictation(_ store: InteractionStore) throws -> SpeechTaskID {
    let effects = store.apply(.startDictation(expanded: false, destination: .none))
    let start = try #require(
        effects.compactMap { effect -> DictationStart? in
            if case .startDictation(let start) = effect { return start }
            return nil
        }.first)
    return start.taskID
}

@Suite("Message lifetime audit")
@MainActor
struct MessageLifetimeAuditTests {
    @Test("Hiding clears the message and the next summon starts clean")
    func hideClearsMessage() {
        let store = InteractionStore()
        store.apply(.show(now: 0))
        store.apply(.setMessage("Old message"))
        store.apply(.hide(now: 10))
        #expect(store.state.message.isEmpty)
        store.apply(.show(now: 20))
        #expect(store.state.message.isEmpty)
    }

    @Test("A failed recording kept for Retry still offers its buttons after hide and summon")
    func failedRecordingSurvivesHide() throws {
        let store = InteractionStore()
        store.apply(.show(now: 0))
        let taskID = try startMessageDictation(store)
        store.apply(.finishDictation)
        _ = store.apply(.dictationFailed(taskID: taskID, message: "First failure", recordingKept: true))
        _ = store.apply(.dictationFailed(taskID: taskID, message: "Second failure", recordingKept: true))
        #expect(store.state.dictation?.phase == .failed)
        store.apply(.hide(now: 10))
        store.apply(.show(now: 20))
        #expect(store.state.dictation?.phase == .failed)
        #expect(store.state.dictation?.taskID == taskID)
        #expect(store.state.viewState.isEnabled(.retry))
        #expect(store.state.viewState.isEnabled(.discard))
    }
}
