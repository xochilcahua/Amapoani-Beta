import Foundation
import Testing
import AmapoaniCore

@MainActor
private func beginDictation(
    _ store: InteractionStore = InteractionStore(),
    expanded: Bool,
    destination: DictationDestination
) throws -> SpeechTaskID {
    let effects = store.apply(.startDictation(expanded: expanded, destination: destination))
    let start = try #require(effects.compactMap { effect -> DictationStart? in
        if case .startDictation(let value) = effect { return value }
        return nil
    }.first)
    #expect(store.state.activeTaskID == start.taskID)
    return start.taskID
}

@MainActor
@Test func verifiedDestinationCompactDeliveryReturnsToIdle() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .verified(label: "Notes"))
    store.apply(.changeDraft(text: "Existing", selection: TextRange(location: 8, length: 0)))
    #expect(store.apply(.finishDictation).contains(.finishDictation(taskID: taskID)))
    let resultEffects = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello there"))
    #expect(resultEffects == [.deliverDictation(taskID: taskID, text: "Hello there")])
    #expect(store.state.phase == .delivering)
    #expect(store.state.draft == "Existing")
    #expect(store.state.viewState.destinationLabel == "Notes")
    let done = store.apply(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
    #expect(done.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.capsuleState == .idle)
    #expect(store.state.phase == .idle)
    #expect(store.state.draft == "Existing")
}

@MainActor
@Test func verifiedDestinationAlreadyPresentReturnsToIdle() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .verified(label: "Mail"))
    store.apply(.finishDictation)
    _ = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
    store.apply(.deliveryCompleted(taskID: taskID, outcome: .alreadyPresent))
    #expect(store.state.activity == .none)
    #expect(store.state.capsuleState == .idle)
    #expect(store.state.draft.isEmpty)
}

@MainActor
@Test func noDestinationLandsInExpandedDraft() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .none)
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
    #expect(effects.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.isExpanded)
    #expect(store.state.capsuleState == .expandedText)
    #expect(store.state.expandedTextMode == .draft)
    #expect(store.state.draft == "Hello")
    #expect(store.state.viewState.text == "Hello")
}

@MainActor
@Test func unverifiedDestinationLandsInExpandedDraft() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .unverified(label: "Chat"))
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
    #expect(effects.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.isExpanded)
    #expect(store.state.expandedTextMode == .draft)
    #expect(store.state.draft == "Hello")
}

@MainActor
@Test func expandedDictationLandsInDraftEvenWithVerifiedDestination() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: true, destination: .verified(label: "Notes"))
    #expect(store.state.capsuleState == .expandedDictation)
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
    #expect(effects.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.isExpanded)
    #expect(store.state.capsuleState == .expandedText)
    #expect(store.state.expandedTextMode == .draft)
    #expect(store.state.draft == "Hello")
}

@MainActor
@Test func expandingCompactDictationKeepsAutoInsert() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .verified(label: "Notes"))
    store.apply(.expand)
    #expect(store.state.capsuleState == .expandedDictation)
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
    #expect(effects == [.deliverDictation(taskID: taskID, text: "Hello")])
    _ = store.apply(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
    #expect(store.state.activity == .none)
    #expect(store.state.isExpanded)
    #expect(store.state.draft.isEmpty)
}

@MainActor
@Test(arguments: [
    DeliveryOutcome.unavailable,
    DeliveryOutcome.uncertain,
    DeliveryOutcome.failed(message: "Blocked")
])
func failedDeliveryLandsInExpandedDraft(outcome: DeliveryOutcome) throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .verified(label: "Notes"))
    store.apply(.finishDictation)
    _ = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
    let effects = store.apply(.deliveryCompleted(taskID: taskID, outcome: outcome))
    #expect(effects.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.isExpanded)
    #expect(store.state.capsuleState == .expandedText)
    #expect(store.state.expandedTextMode == .draft)
    #expect(store.state.draft == "Hello")
}

@MainActor
@Test func firstKeptFailureRetriesAutomaticallyWithoutMessage() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .none)
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFailed(taskID: taskID, message: "First failure", recordingKept: true))
    #expect(effects == [.retryDictation(taskID: taskID)])
    #expect(store.state.phase == .finishing)
    #expect(store.state.dictation?.attemptCount == 2)
    #expect(store.state.message.isEmpty)
    #expect(store.state.activeTaskID == taskID)
    let second = store.apply(.dictationFailed(taskID: taskID, message: "Second failure", recordingKept: true))
    #expect(second.isEmpty)
    #expect(store.state.phase == .failed)
    #expect(store.state.message == "Second failure")
    #expect(store.state.viewState.isEnabled(.retry))
    #expect(store.state.viewState.isEnabled(.discard))
}

@MainActor
@Test func manualRetryIsOneAttemptAndDiscardEndsFailure() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: true, destination: .none)
    store.apply(.finishDictation)
    _ = store.apply(.dictationFailed(taskID: taskID, message: "First", recordingKept: true))
    _ = store.apply(.dictationFailed(taskID: taskID, message: "Second", recordingKept: true))
    #expect(store.state.phase == .failed)
    let retryEffects = store.apply(.retryDictation(taskID: taskID))
    #expect(retryEffects == [.retryDictation(taskID: taskID)])
    #expect(store.state.phase != .failed)
    #expect(store.state.phase == .finishing)
    let failedAgain = store.apply(.dictationFailed(taskID: taskID, message: "Third", recordingKept: true))
    #expect(failedAgain.isEmpty)
    #expect(store.state.phase == .failed)
    #expect(store.state.message == "Third")
    let discardEffects = store.apply(.discardDictation(taskID: taskID))
    #expect(discardEffects == [.discardDictation(taskID: taskID)])
    #expect(store.state.activity == .none)
    #expect(store.state.phase == .idle)
    #expect(store.state.draft.isEmpty)
}

@MainActor
@Test func unkeptFailureReturnsToNoActivityAndRetryIsRefused() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .none)
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFailed(taskID: taskID, message: "No recording", recordingKept: false))
    #expect(effects.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.phase == .idle)
    #expect(store.state.message == "No recording")
    let before = store.state
    let retry = store.apply(.retryDictation(taskID: taskID))
    #expect(retry.isEmpty)
    #expect(store.state == before)
    let discard = store.apply(.discardDictation(taskID: taskID))
    #expect(discard.isEmpty)
    #expect(store.state == before)
}

@MainActor
@Test func emptySpeechResultIsNotAFailure() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .verified(label: "Notes"))
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFinished(taskID: taskID, remainingText: "  \n "))
    #expect(effects.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.phase == .idle)
    #expect(store.state.message.isEmpty)
    #expect(store.state.draft.isEmpty)
    let expandedStore = InteractionStore()
    let expandedTask = try beginDictation(expandedStore, expanded: true, destination: .none)
    expandedStore.apply(.finishDictation)
    let expandedEffects = expandedStore.apply(.dictationFinished(taskID: expandedTask, remainingText: ""))
    #expect(expandedEffects.isEmpty)
    #expect(expandedStore.state.activity == .none)
    #expect(expandedStore.state.phase == .idle)
    #expect(expandedStore.state.draft.isEmpty)
}

@MainActor
@Test func dictationTimeUpdatesWhileRecordingAndPausing() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .none)
    #expect(store.state.viewState.elapsedMilliseconds == 0)
    store.apply(.dictationElapsed(taskID: taskID, milliseconds: 1_234))
    #expect(store.state.dictation?.elapsedMilliseconds == 1_234)
    #expect(store.state.viewState.elapsedMilliseconds == 1_234)
    let pause = store.apply(.toggleDictationPause)
    #expect(pause == [.pauseDictation(taskID: taskID)])
    #expect(store.state.phase == .paused)
    store.apply(.dictationElapsed(taskID: taskID, milliseconds: 2_000))
    #expect(store.state.dictation?.elapsedMilliseconds == 2_000)
    #expect(store.state.viewState.elapsedMilliseconds == 2_000)
    let resume = store.apply(.toggleDictationPause)
    #expect(resume == [.resumeDictation(taskID: taskID)])
    #expect(store.state.phase == .recording)
    store.apply(.dictationElapsed(taskID: taskID, milliseconds: 2_500))
    #expect(store.state.viewState.elapsedMilliseconds == 2_500)
}

@MainActor
@Test func staleDictationEventsAreRefused() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .none)
    let stale = SpeechTaskID(rawValue: taskID.rawValue &+ 9_999)
    store.apply(.dictationElapsed(taskID: taskID, milliseconds: 50))
    let before = store.state
    let events: [InteractionEvent] = [
        .destinationResolved(taskID: stale, destination: .verified(label: "Elsewhere")),
        .dictationElapsed(taskID: stale, milliseconds: 9_999),
        .dictationPreview(taskID: stale, text: "old preview"),
        .dictationSegment(taskID: stale, text: "old segment"),
        .dictationFinished(taskID: stale, remainingText: "old result"),
        .dictationFailed(taskID: stale, message: "old", recordingKept: true),
        .retryDictation(taskID: stale),
        .discardDictation(taskID: stale)
    ]
    for event in events {
        #expect(store.apply(event).isEmpty)
        #expect(store.state == before)
    }
    store.apply(.finishDictation)
    let finishingBefore = store.state
    let staleDelivery: [InteractionEvent] = [
        .dictationFinished(taskID: stale, remainingText: "wrong"),
        .dictationFailed(taskID: stale, message: "wrong", recordingKept: false),
        .deliveryCompleted(taskID: stale, outcome: .confirmed)
    ]
    for event in staleDelivery {
        #expect(store.apply(event).isEmpty)
        #expect(store.state == finishingBefore)
    }
}

@MainActor
@Test func destinationResolvedUpdatesAnActiveDictation() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .unavailable)
    let effects = store.apply(.destinationResolved(taskID: taskID, destination: .verified(label: "Field")))
    #expect(effects.isEmpty)
    #expect(store.state.dictation?.destination == .verified(label: "Field"))
    #expect(store.state.viewState.destinationLabel == "Field")
}

@MainActor
@Test func compactDictationPreviewAndSegmentsShowWithoutTouchingDraft() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false, destination: .none)
    store.apply(.dictationPreview(taskID: taskID, text: "hel"))
    #expect(store.state.viewState.text.isEmpty)
    #expect(store.state.viewState.previewText == "hel")
    #expect(store.state.viewState.previewLocation == 0)
    #expect(store.state.draft.isEmpty)
    store.apply(.dictationSegment(taskID: taskID, text: "hello"))
    #expect(store.state.viewState.text.isEmpty)
    #expect(store.state.viewState.previewText.isEmpty)
    #expect(store.state.dictation?.pendingText == "hello")
    #expect(store.state.draft.isEmpty)
}
