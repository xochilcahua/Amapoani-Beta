import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniUI

@MainActor
private func startEscapeDictation(
    _ store: InteractionStore,
    destination: DictationDestination = .none
) throws -> SpeechTaskID {
    let effects = store.apply(.startDictation(expanded: false, destination: destination))
    let start = try #require(
        effects.compactMap { effect -> DictationStart? in
            if case .startDictation(let start) = effect { return start }
            return nil
        }.first)
    return start.taskID
}

@MainActor
private func escapeAction(_ store: InteractionStore, shortcuts: CapsuleShortcuts) -> CapsuleAction? {
    CapsuleKeyRouter.action(
        for: CapsuleKeyInput(key: "\u{1b}"),
        state: store.state.viewState,
        shortcuts: shortcuts)
}

@MainActor
private func apply(_ action: CapsuleAction?, to store: InteractionStore) {
    switch action {
    case .finishDictation:
        store.apply(.finishDictation)
    case .cancelDictation:
        store.apply(.cancelDictation)
    case .discardDictation:
        if let taskID = store.state.activeTaskID {
            store.apply(.discardDictation(taskID: taskID))
        }
    case .retryDictation:
        if let taskID = store.state.activeTaskID {
            store.apply(.retryDictation(taskID: taskID))
        }
    case .hide:
        store.apply(.hide(now: 0))
    default:
        break
    }
}

@Suite("Escape after stop audit")
@MainActor
struct EscapeAfterStopAuditTests {
    @Test("Escape after Stop keeps the finishing words")
    func escapeWhileFinishingKeepsWords() throws {
        let defaults = IsolatedDefaults()
        let store = InteractionStore()
        let taskID = try startEscapeDictation(store)
        store.apply(.finishDictation)

        apply(escapeAction(store, shortcuts: defaults.shortcuts), to: store)

        #expect(store.state.dictation?.phase == .finishing)
        _ = store.apply(.dictationFinished(taskID: taskID, remainingText: "The words"))
        #expect(store.state.draft.contains("The words"))
    }

    @Test("Escape while delivering keeps the delivery")
    func escapeWhileDeliveringKeepsDelivery() throws {
        let defaults = IsolatedDefaults()
        let store = InteractionStore()
        let taskID = try startEscapeDictation(store, destination: .verified(label: "Notes"))
        store.apply(.finishDictation)
        _ = store.apply(.dictationFinished(taskID: taskID, remainingText: "Deliver me"))

        apply(escapeAction(store, shortcuts: defaults.shortcuts), to: store)

        #expect(store.state.dictation?.phase == .delivering)
        _ = store.apply(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
        #expect(store.state.activity == .none)
    }

    @Test("Escape while recording stops and keeps the words")
    func escapeWhileRecordingFinishes() throws {
        let defaults = IsolatedDefaults()
        let store = InteractionStore()
        _ = try startEscapeDictation(store)

        let action = escapeAction(store, shortcuts: defaults.shortcuts)
        #expect(action == .finishDictation)
        apply(action, to: store)

        #expect(store.state.dictation?.phase == .finishing)
    }

    @Test("Escape on a failed recording hides it and keeps it")
    func escapeOnFailedRecordingHides() throws {
        let defaults = IsolatedDefaults()
        let store = InteractionStore()
        _ = store.apply(.show(now: 0))
        let taskID = try startEscapeDictation(store)
        store.apply(.finishDictation)
        _ = store.apply(.dictationFailed(taskID: taskID, message: "First failure", recordingKept: true))
        _ = store.apply(.dictationFailed(taskID: taskID, message: "Second failure", recordingKept: true))
        #expect(store.state.dictation?.phase == .failed)

        let action = escapeAction(store, shortcuts: defaults.shortcuts)
        #expect(action == .hide)
        apply(action, to: store)

        #expect(store.state.isVisible == false)
        #expect(store.state.dictation?.phase == .failed)
        #expect(store.state.viewState.isEnabled(.retry))
        #expect(store.state.viewState.isEnabled(.discard))
    }
}
