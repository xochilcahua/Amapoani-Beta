import Foundation
import Testing
@testable import AmapoaniCore

@MainActor
@Test func cancelDuringFinishingAndDeliveringIsIgnoredAndWordsArrive() throws {
    let finishingStore = InteractionStore()
    finishingStore.apply(.show(now: 0))
    let effects1 = finishingStore.apply(.startDictation(expanded: false, destination: .none))
    let task1 = try #require(effects1.compactMap { effect -> SpeechTaskID? in
        if case .startDictation(let start) = effect { return start.taskID }
        return nil
    }.first)
    finishingStore.apply(.finishDictation)
    #expect(!finishingStore.viewState.isEnabled(.cancel))
    let beforeCancel1 = finishingStore.state
    #expect(finishingStore.apply(.cancelDictation).isEmpty)
    #expect(finishingStore.state == beforeCancel1)
    finishingStore.apply(.dictationFinished(taskID: task1, remainingText: "Final words"))
    #expect(finishingStore.state.activity == .none)
    #expect(finishingStore.state.draft == "Final words")

    let deliveringStore = InteractionStore()
    deliveringStore.apply(.show(now: 0))
    let effects2 = deliveringStore.apply(.startDictation(expanded: false, destination: .verified(label: "Notes")))
    let task2 = try #require(effects2.compactMap { effect -> SpeechTaskID? in
        if case .startDictation(let start) = effect { return start.taskID }
        return nil
    }.first)
    deliveringStore.apply(.finishDictation)
    let deliverEffects = deliveringStore.apply(.dictationFinished(taskID: task2, remainingText: "Delivered words"))
    #expect(deliverEffects == [.deliverDictation(taskID: task2, text: "Delivered words")])
    #expect(!deliveringStore.viewState.isEnabled(.cancel))
    let beforeCancel2 = deliveringStore.state
    #expect(deliveringStore.apply(.cancelDictation).isEmpty)
    #expect(deliveringStore.state == beforeCancel2)
    deliveringStore.apply(.deliveryCompleted(taskID: task2, outcome: .confirmed))
    #expect(deliveringStore.state.activity == .none)
}

@MainActor
@Test func cancelWhileRecordingAndDiscardFailedStillWork() throws {
    let store = InteractionStore()
    store.apply(.show(now: 0))
    let startEffects = store.apply(.startDictation(expanded: false, destination: .none))
    let taskID = try #require(startEffects.compactMap { effect -> SpeechTaskID? in
        if case .startDictation(let start) = effect { return start.taskID }
        return nil
    }.first)
    #expect(store.viewState.isEnabled(.cancel))
    #expect(store.apply(.cancelDictation) == [.cancelDictation(taskID: taskID)])
    #expect(store.state.activity == .none)

    let failedEffects = store.apply(.startDictation(expanded: false, destination: .none))
    let failedTask = try #require(failedEffects.compactMap { effect -> SpeechTaskID? in
        if case .startDictation(let start) = effect { return start.taskID }
        return nil
    }.first)
    store.apply(.finishDictation)
    store.apply(.dictationFailed(taskID: failedTask, message: "retry 1", recordingKept: true))
    store.apply(.dictationFailed(taskID: failedTask, message: "still failed", recordingKept: true))
    #expect(store.state.phase == .failed)
    #expect(store.viewState.isEnabled(.discard))
    #expect(store.apply(.discardDictation(taskID: failedTask)) == [.discardDictation(taskID: failedTask)])
    #expect(store.state.activity == .none)
}

@MainActor
@Test func hideClearsMessageInReducer() {
    let store = InteractionStore()
    store.apply(.show(now: 0))
    store.apply(.setMessage("Old message"))
    #expect(store.state.message == "Old message")
    store.apply(.hide(now: 100))
    #expect(!store.state.isVisible)
    #expect(store.state.message.isEmpty)
    store.apply(.show(now: 200))
    #expect(store.state.message.isEmpty)
}
