import Foundation
import Testing
import AmapoaniCore

@MainActor
private func startReadingTask(
    _ store: InteractionStore,
    source: ReadingSource,
    text: String
) throws -> SpeechTaskID {
    let effects = store.apply(.startReading(ReadingRequest(source: source, text: text)))
    let start = try #require(effects.compactMap { effect -> ReadingStart? in
        if case .startReading(let value) = effect { return value }
        return nil
    }.first)
    return start.taskID
}

@MainActor
private func startDictationTask(
    _ store: InteractionStore,
    expanded: Bool,
    destination: DictationDestination
) throws -> SpeechTaskID {
    let effects = store.apply(.startDictation(expanded: expanded, destination: destination))
    let start = try #require(effects.compactMap { effect -> DictationStart? in
        if case .startDictation(let value) = effect { return value }
        return nil
    }.first)
    return start.taskID
}

@MainActor
@Test func compactDictationDeliversPendingSegmentsAndRemainingOnce() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: false, destination: .verified(label: "Notes"))
    store.apply(.dictationSegment(taskID: taskID, text: "Hello"))
    store.apply(.dictationSegment(taskID: taskID, text: "there"))
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFinished(taskID: taskID, remainingText: "friend"))
    #expect(effects == [.deliverDictation(taskID: taskID, text: "Hello there friend")])
    #expect(store.state.draft.isEmpty)
    #expect(store.state.dictation?.phase == .delivering)
}

@MainActor
@Test func compactDictationKeepsPendingSegmentsAndRemainingInDraft() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base", selection: TextRange(location: 4, length: 0)))
    let taskID = try startDictationTask(store, expanded: false, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "Hello "))
    store.apply(.dictationSegment(taskID: taskID, text: " there"))
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: " friend"))
    #expect(store.state.draft == "Base Hello there friend")
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base")
}

@MainActor
@Test func compactDictationKeepsPendingSegmentsWhenRemainingTextIsEmpty() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: false, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "Hello"))
    store.apply(.finishDictation)
    let effects = store.apply(.dictationFinished(taskID: taskID, remainingText: ""))
    #expect(effects.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.draft == "Hello")
}

@MainActor
@Test func expandedDictationAddsOnlyRemainingTextOnce() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: true, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "Hello"))
    store.apply(.dictationSegment(taskID: taskID, text: "there"))
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: "friend"))
    #expect(store.state.draft == "Hello there friend")
    #expect(store.state.activity == .none)
    store.apply(.undoDraft)
    #expect(store.state.draft.isEmpty)
}

@MainActor
@Test func oneUndoRemovesWholeSegmentedDictation() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base", selection: TextRange(location: 4, length: 0)))
    let taskID = try startDictationTask(store, expanded: true, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "Hello"))
    store.apply(.dictationSegment(taskID: taskID, text: "there"))
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: "friend"))
    #expect(store.state.draft == "Base Hello there friend")
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base")
}

@MainActor
@Test func userEditBetweenDictationSegmentsIsItsOwnUndoStep() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: true, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "hello"))
    store.apply(.changeDraft(text: "edited hello", selection: TextRange(location: 12, length: 0)))
    store.apply(.dictationSegment(taskID: taskID, text: "world"))
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: ""))
    #expect(store.state.draft == "edited hello world")
    store.apply(.undoDraft)
    #expect(store.state.draft == "edited ")
    store.apply(.undoDraft)
    #expect(store.state.draft.isEmpty)
    store.apply(.redoDraft)
    #expect(store.state.draft == "edited ")
    store.apply(.redoDraft)
    #expect(store.state.draft == "edited hello world")
}

@MainActor
@Test func discardAfterSecondFailureKeepsDraftSegments() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: true, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "Hello"))
    store.apply(.finishDictation)
    store.apply(.dictationFailed(taskID: taskID, message: "first", recordingKept: true))
    store.apply(.dictationFailed(taskID: taskID, message: "second", recordingKept: true))
    #expect(store.state.phase == .failed)
    store.apply(.discardDictation(taskID: taskID))
    #expect(store.state.activity == .none)
    #expect(store.state.draft == "Hello")
}

@MainActor
@Test func changedDraftAfterButtonPauseRequestsFreshReading() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Hello there", selection: TextRange(location: 11, length: 0)))
    store.apply(.expand)
    let taskID = try startReadingTask(store, source: .draft, text: "Hello there")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 1_000, totalMilliseconds: 4_000)))
    store.apply(.changeDraft(text: "Changed text", selection: TextRange(location: 12, length: 0)))
    let pause = store.apply(.togglePlayback)
    #expect(pause == [.pauseReading(taskID: taskID)])
    #expect(store.state.reading?.isEditingDraft == false)
    let play = store.apply(.togglePlayback)
    #expect(play == [.stopReading(taskID: taskID), .requestDraftReading])
    #expect(store.state.activity == .none)
    #expect(store.state.draft == "Changed text")
}

@MainActor
@Test func clearedDraftAfterButtonPauseReportsNothingToRead() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Hello there", selection: TextRange(location: 11, length: 0)))
    store.apply(.expand)
    let taskID = try startReadingTask(store, source: .draft, text: "Hello there")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 800, totalMilliseconds: 3_000)))
    store.apply(.togglePlayback)
    store.apply(.clearDraft)
    let play = store.apply(.togglePlayback)
    #expect(play == [.stopReading(taskID: taskID)])
    #expect(store.state.activity == .none)
    #expect(store.state.draft.isEmpty)
    #expect(store.state.message == "Select text or type a draft.")
}

@MainActor
@Test func restoredDraftResumesSameReading() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Hello", selection: TextRange(location: 5, length: 0)))
    store.apply(.expand)
    let taskID = try startReadingTask(store, source: .draft, text: "Hello")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 700, totalMilliseconds: 3_000)))
    store.apply(.changeDraft(text: "Changed", selection: TextRange(location: 7, length: 0)))
    store.apply(.togglePlayback)
    store.apply(.changeDraft(text: "Hello", selection: TextRange(location: 5, length: 0)))
    let play = store.apply(.togglePlayback)
    #expect(play == [.resumeReading(taskID: taskID)])
    #expect(store.state.phase == .playing)
    #expect(store.state.reading?.taskID == taskID)
    #expect(store.state.reading?.elapsedMilliseconds == 700)
}

@MainActor
@Test func draftReadingComparesDraftNotFilteredReadingText() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Hello ★", selection: TextRange(location: 7, length: 0)))
    store.apply(.expand)
    let taskID = try startReadingTask(store, source: .draft, text: "Hello ")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 400, totalMilliseconds: 2_000)))
    store.apply(.togglePlayback)
    let play = store.apply(.togglePlayback)
    #expect(play == [.resumeReading(taskID: taskID)])
}

@Test func offsetsAndRangeEndsSnapToGraphemeBoundaries() {
    let accent = "e\u{0301}x"
    #expect(TextEditing.clampedOffset(0, in: accent) == 0)
    #expect(TextEditing.clampedOffset(2, in: accent) == 2)
    #expect(TextEditing.clampedOffset(3, in: accent) == 3)
    let insideAccent = TextEditing.clampedOffset(1, in: accent)
    #expect(insideAccent == 0 || insideAccent == 2)

    let crlf = "a\r\nb"
    #expect(TextEditing.clampedOffset(1, in: crlf) == 1)
    #expect(TextEditing.clampedOffset(3, in: crlf) == 3)
    let insideCRLF = TextEditing.clampedOffset(2, in: crlf)
    #expect(insideCRLF == 1 || insideCRLF == 3)

    let flag = "🇺🇸"
    let flagLength = flag.utf16.count
    for offset in 1..<flagLength {
        let clamped = TextEditing.clampedOffset(offset, in: flag)
        #expect(clamped == 0 || clamped == flagLength)
    }

    let family = "👨‍👩‍👧‍👦"
    let familyLength = family.utf16.count
    for offset in 1..<familyLength {
        let clamped = TextEditing.clampedOffset(offset, in: family)
        #expect(clamped == 0 || clamped == familyLength)
    }

    #expect(TextEditing.clampedRange(TextRange(location: 0, length: 1), in: accent) == TextRange(location: 0, length: 2))
    #expect(TextEditing.clampedRange(TextRange(location: 1, length: 1), in: crlf) == TextRange(location: 1, length: 2))
    #expect(TextEditing.clampedRange(TextRange(location: 1, length: 1), in: flag) == TextRange(location: 0, length: flagLength))
    #expect(TextEditing.clampedRange(TextRange(location: 1, length: 1), in: family) == TextRange(location: 0, length: familyLength))
}

@Test func insertDictationAvoidsDoubleSpaces() {
    #expect(TextEditing.insertDictation("world", into: "Hello ", cursor: 6).text == "Hello world")
    #expect(TextEditing.insertDictation(" world", into: "Hello ", cursor: 6).text == "Hello world")
    #expect(TextEditing.insertDictation("world", into: "Hello\t", cursor: 6).text == "Hello\tworld")
}

@MainActor
@Test func movingCursorEndsTypingCoalescing() {
    let store = InteractionStore()
    store.apply(.expand)
    store.apply(.changeDraft(text: "a", selection: TextRange(location: 1, length: 0)))
    store.apply(.changeDraft(text: "ab", selection: TextRange(location: 2, length: 0)))
    store.apply(.selectDraft(TextRange(location: 0, length: 0)))
    store.apply(.changeDraft(text: "abX", selection: TextRange(location: 3, length: 0)))
    store.apply(.undoDraft)
    #expect(store.state.draft == "ab")
    store.apply(.undoDraft)
    #expect(store.state.draft.isEmpty)

    let second = InteractionStore()
    second.apply(.expand)
    second.apply(.changeDraft(text: "a", selection: TextRange(location: 1, length: 0)))
    second.apply(.changeDraft(text: "ab", selection: TextRange(location: 2, length: 0)))
    second.apply(.changeDraft(text: "ab", selection: TextRange(location: 1, length: 0)))
    second.apply(.changeDraft(text: "abZ", selection: TextRange(location: 3, length: 0)))
    second.apply(.undoDraft)
    #expect(second.state.draft == "ab")
    second.apply(.undoDraft)
    #expect(second.state.draft.isEmpty)
}

@MainActor
@Test func cancelIsDisabledWhileFinishingAndDelivering() throws {
    let finishing = InteractionStore()
    _ = try startDictationTask(finishing, expanded: false, destination: .none)
    finishing.apply(.finishDictation)
    #expect(finishing.viewState.isEnabled(.stop))
    #expect(!finishing.viewState.isEnabled(.cancel))

    let delivering = InteractionStore()
    let taskID = try startDictationTask(delivering, expanded: false, destination: .verified(label: "Notes"))
    delivering.apply(.finishDictation)
    delivering.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
    #expect(delivering.state.phase == .delivering)
    #expect(delivering.viewState.isEnabled(.stop))
    #expect(!delivering.viewState.isEnabled(.cancel))
}

@MainActor
@Test func expandingCompactDictationMovesPendingTextIntoDraftInOrder() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: false, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "First"))
    let expanded = store.apply(.expand)
    #expect(expanded.isEmpty)
    #expect(store.state.capsuleState == .expandedDictation)
    #expect(store.state.draft == "First")
    store.apply(.dictationSegment(taskID: taskID, text: "Second"))
    #expect(store.state.draft == "First Second")
    store.apply(.collapse)
    store.apply(.expand)
    #expect(store.state.draft == "First Second")
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: "Third"))
    #expect(store.state.draft == "First Second Third")
    #expect(store.state.activity == .none)
}

@MainActor
@Test func expandingCompactDictationUsesItsInsertionPoint() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base tail", selection: TextRange(location: 4, length: 0)))
    let taskID = try startDictationTask(store, expanded: false, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "First"))
    store.apply(.expand)
    #expect(store.state.draft == "Base First tail")
    store.apply(.dictationSegment(taskID: taskID, text: "Second"))
    #expect(store.state.draft == "Base First Second tail")
    store.apply(.collapse)
    store.apply(.expand)
    store.apply(.dictationSegment(taskID: taskID, text: "Third"))
    #expect(store.state.draft == "Base First Second Third tail")
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: "Fourth"))
    #expect(store.state.draft == "Base First Second Third Fourth tail")
}

@MainActor
@Test func cancelWhileRecordingDiscardsAsToday() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base", selection: TextRange(location: 4, length: 0)))
    let taskID = try startDictationTask(store, expanded: false, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "First"))
    let effects = store.apply(.cancelDictation)
    #expect(effects == [.cancelDictation(taskID: taskID)])
    #expect(store.state.activity == .none)
    #expect(store.state.draft == "Base")
}

@MainActor
@Test func cancelWhileFinishingDoesNothingAndWordsStillArrive() throws {
    let expanded = InteractionStore()
    let expandedTask = try startDictationTask(expanded, expanded: true, destination: .none)
    expanded.apply(.dictationSegment(taskID: expandedTask, text: "First"))
    expanded.apply(.finishDictation)
    let beforeExpandedCancel = expanded.state
    #expect(expanded.apply(.cancelDictation).isEmpty)
    #expect(expanded.state == beforeExpandedCancel)
    expanded.apply(.dictationFinished(taskID: expandedTask, remainingText: "Second"))
    #expect(expanded.state.activity == .none)
    #expect(expanded.state.draft == "First Second")
    let stale = expanded.state
    #expect(expanded.apply(.dictationFailed(taskID: expandedTask, message: "late", recordingKept: true)).isEmpty)
    #expect(expanded.state == stale)

    let compact = InteractionStore()
    let compactTask = try startDictationTask(compact, expanded: false, destination: .none)
    compact.apply(.dictationSegment(taskID: compactTask, text: "First"))
    compact.apply(.finishDictation)
    let beforeCompactCancel = compact.state
    #expect(compact.apply(.cancelDictation).isEmpty)
    #expect(compact.state == beforeCompactCancel)
    compact.apply(.dictationFinished(taskID: compactTask, remainingText: "Second"))
    #expect(compact.state.activity == .none)
    #expect(compact.state.draft == "First Second")
}

@MainActor
@Test func cancelWhileDeliveringDoesNothingAndDeliveryCompletes() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: false, destination: .verified(label: "Notes"))
    store.apply(.dictationSegment(taskID: taskID, text: "First"))
    store.apply(.dictationSegment(taskID: taskID, text: "Second"))
    store.apply(.finishDictation)
    let delivered = store.apply(.dictationFinished(taskID: taskID, remainingText: "Third"))
    #expect(delivered == [.deliverDictation(taskID: taskID, text: "First Second Third")])
    #expect(store.state.phase == .delivering)
    let beforeCancel = store.state
    #expect(store.apply(.cancelDictation).isEmpty)
    #expect(store.state == beforeCancel)
    #expect(store.apply(.deliveryCompleted(taskID: taskID, outcome: .confirmed)).isEmpty)
    #expect(store.state.activity == .none)
}

@MainActor
@Test func expandAndCollapseDuringDeliveryLeaveDraftCorrect() throws {
    let outcomes: [DeliveryOutcome] = [
        .confirmed,
        .alreadyPresent,
        .unavailable,
        .uncertain,
        .failed(message: "Blocked")
    ]
    for expand in [true, false] {
        for outcome in outcomes {
            let store = InteractionStore()
            store.apply(.changeDraft(text: "Existing", selection: TextRange(location: 8, length: 0)))
            let taskID = try startDictationTask(store, expanded: false, destination: .verified(label: "Notes"))
            store.apply(.finishDictation)
            let delivered = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
            #expect(delivered == [.deliverDictation(taskID: taskID, text: "Hello")])
            #expect(store.state.phase == .delivering)
            store.apply(expand ? .expand : .collapse)
            #expect(store.state.draft == "Existing")
            let effects = store.apply(.deliveryCompleted(taskID: taskID, outcome: outcome))
            #expect(effects.isEmpty)
            switch outcome {
            case .confirmed, .alreadyPresent:
                #expect(store.state.draft == "Existing")
            case .unavailable, .uncertain, .failed:
                #expect(store.state.draft == "Existing Hello")
            }
            let settled = store.state
            #expect(store.apply(.deliveryCompleted(taskID: taskID, outcome: outcome)).isEmpty)
            #expect(store.state == settled)
        }
    }
}

@MainActor
@Test func cancelDuringDeliveryAfterExpandOrCollapseDoesNothingAndDeliveryCompletes() throws {
    for expand in [true, false] {
        let store = InteractionStore()
        store.apply(.changeDraft(text: "Existing", selection: TextRange(location: 8, length: 0)))
        let taskID = try startDictationTask(store, expanded: false, destination: .verified(label: "Notes"))
        store.apply(.finishDictation)
        _ = store.apply(.dictationFinished(taskID: taskID, remainingText: "Hello"))
        store.apply(expand ? .expand : .collapse)
        #expect(store.state.draft == "Existing")
        let beforeCancel = store.state
        #expect(store.apply(.cancelDictation).isEmpty)
        #expect(store.state == beforeCancel)
        #expect(store.apply(.deliveryCompleted(taskID: taskID, outcome: .unavailable)).isEmpty)
        #expect(store.state.activity == .none)
        #expect(store.state.draft == "Existing Hello")
        let settled = store.state
        #expect(store.apply(.deliveryCompleted(taskID: taskID, outcome: .confirmed)).isEmpty)
        #expect(store.state == settled)
        #expect(store.apply(.deliveryCompleted(taskID: taskID, outcome: .unavailable)).isEmpty)
        #expect(store.state == settled)
    }
}

@MainActor
@Test func previewTextIsSeparateFromDraftThroughEditsCopyAndUndo() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: true, destination: .none)
    store.apply(.dictationPreview(taskID: taskID, text: "hel"))
    #expect(store.state.viewState.text.isEmpty)
    #expect(store.state.viewState.previewText == "hel")
    #expect(store.state.viewState.previewLocation == 0)
    store.apply(.changeDraft(text: "My note", selection: TextRange(location: 7, length: 0)))
    #expect(store.state.viewState.text == "My note")
    #expect(store.state.viewState.previewText == "hel")
    #expect(store.state.viewState.previewLocation == 7)
    #expect(store.apply(.copyDraft).contains(.copyToPasteboard(text: "My note")))
    store.apply(.dictationSegment(taskID: taskID, text: "hello"))
    #expect(store.state.draft == "My note hello")
    #expect(store.state.viewState.text == "My note hello")
    #expect(store.state.viewState.previewText.isEmpty)
    store.apply(.undoDraft)
    #expect(store.state.draft == " hello")

    let existing = InteractionStore()
    existing.apply(.changeDraft(text: "Hello world", selection: TextRange(location: 5, length: 0)))
    let existingTask = try startDictationTask(existing, expanded: true, destination: .none)
    existing.apply(.dictationPreview(taskID: existingTask, text: "there"))
    #expect(existing.state.viewState.text == "Hello world")
    #expect(existing.state.viewState.previewText == "there")
    #expect(existing.state.viewState.previewLocation == 5)
}

@MainActor
@Test func dictationFailureWhileRecordingKeepsPendingTextOrOffersRetry() throws {
    let kept = InteractionStore()
    let keptTask = try startDictationTask(kept, expanded: true, destination: .none)
    kept.apply(.dictationSegment(taskID: keptTask, text: "Hello"))
    let keptEffects = kept.apply(.dictationFailed(taskID: keptTask, message: "microphone", recordingKept: true))
    #expect(keptEffects.isEmpty)
    #expect(kept.state.phase == .failed)
    #expect(kept.state.message == "microphone")
    #expect(kept.state.viewState.isEnabled(.retry))
    #expect(kept.state.viewState.isEnabled(.discard))
    #expect(kept.state.dictation?.attemptCount == 1)
    let retry = kept.apply(.retryDictation(taskID: keptTask))
    #expect(retry == [.retryDictation(taskID: keptTask)])
    #expect(kept.state.phase == .finishing)

    let paused = InteractionStore()
    let pausedTask = try startDictationTask(paused, expanded: false, destination: .none)
    paused.apply(.dictationSegment(taskID: pausedTask, text: "Pending"))
    paused.apply(.toggleDictationPause)
    let pausedEffects = paused.apply(.dictationFailed(taskID: pausedTask, message: "worker", recordingKept: true))
    #expect(pausedEffects.isEmpty)
    #expect(paused.state.phase == .failed)
    #expect(paused.state.viewState.isEnabled(.retry))
    #expect(paused.state.viewState.isEnabled(.discard))
    #expect(paused.state.dictation?.attemptCount == 1)

    let lost = InteractionStore()
    lost.apply(.changeDraft(text: "Base", selection: TextRange(location: 4, length: 0)))
    let lostTask = try startDictationTask(lost, expanded: false, destination: .none)
    lost.apply(.dictationSegment(taskID: lostTask, text: "Pending"))
    let lostEffects = lost.apply(.dictationFailed(taskID: lostTask, message: "model", recordingKept: false))
    #expect(lostEffects.isEmpty)
    #expect(lost.state.activity == .none)
    #expect(lost.state.message == "model")
    #expect(lost.state.draft == "Base Pending")

    let expandedLost = InteractionStore()
    let expandedTask = try startDictationTask(expandedLost, expanded: true, destination: .none)
    expandedLost.apply(.dictationSegment(taskID: expandedTask, text: "Hello"))
    let expandedEffects = expandedLost.apply(.dictationFailed(taskID: expandedTask, message: "model", recordingKept: false))
    #expect(expandedEffects.isEmpty)
    #expect(expandedLost.state.activity == .none)
    #expect(expandedLost.state.message == "model")
    #expect(expandedLost.state.draft == "Hello")

    let delivering = InteractionStore()
    let deliveringTask = try startDictationTask(delivering, expanded: false, destination: .verified(label: "Notes"))
    delivering.apply(.finishDictation)
    _ = delivering.apply(.dictationFinished(taskID: deliveringTask, remainingText: "Hello"))
    let before = delivering.state
    #expect(delivering.apply(.dictationFailed(taskID: deliveringTask, message: "late", recordingKept: false)).isEmpty)
    #expect(delivering.state == before)
}

@MainActor
@Test func capsuleActionsAndViewStateExposeManualReadingViewAndSource() throws {
    #expect(CapsuleAction.showFollowAlong == .showFollowAlong)
    #expect(CapsuleAction.showDraft == .showDraft)
    let store = InteractionStore()
    let selectionTask = try startReadingTask(store, source: .selection, text: "Selected")
    #expect(store.viewState.readingSource == .selection)
    store.apply(.stopReading)
    let draftTask = try startReadingTask(store, source: .draft, text: "Draft")
    #expect(store.viewState.readingSource == .draft)
    _ = selectionTask
    _ = draftTask
    store.apply(.stopReading)
    #expect(store.viewState.readingSource == nil)
}

@MainActor
@Test func disappearingActivitiesAlwaysStopOrCancelCoordinatorWork() throws {
    let terminal: Set<EventKind> = [.readingFinished, .readingFailed, .dictationFinished, .dictationFailed, .deliveryCompleted]
    for kind in FixtureKind.allCases {
        let fixture = try makeFixture(kind)
        let taskID = fixture.before.activeTaskID ?? SpeechTaskID(rawValue: 1)
        for eventKind in EventKind.allCases {
            let store = try makeFixture(kind).store
            let before = store.state
            let effects = store.apply(tableEvent(eventKind, taskID: taskID))
            let after = store.state
            guard let oldTask = before.activeTaskID else { continue }
            let disappeared = after.activeTaskID == nil
            let replaced = after.activeTaskID != nil && after.activeTaskID != oldTask
            guard disappeared || replaced else { continue }
            if terminal.contains(eventKind) { continue }
            let stopped = effects.contains(.stopReading(taskID: oldTask))
                || effects.contains(.cancelDictation(taskID: oldTask))
                || effects.contains(.discardDictation(taskID: oldTask))
            #expect(stopped, "\(kind.rawValue).\(eventKind.rawValue) dropped activity without stopping coordinator")
        }
    }
    for clear in [false, true] {
        let store = InteractionStore()
        store.apply(.changeDraft(text: "Hello", selection: TextRange(location: 5, length: 0)))
        store.apply(.expand)
        let taskID = try startReadingTask(store, source: .draft, text: "Hello")
        store.apply(.readingPlaying(taskID: taskID))
        store.apply(.togglePlayback)
        if clear {
            store.apply(.clearDraft)
        } else {
            store.apply(.changeDraft(text: "Changed", selection: TextRange(location: 7, length: 0)))
        }
        let effects = store.apply(.togglePlayback)
        #expect(effects.contains(.stopReading(taskID: taskID)))
    }
}

@Test func decomposedAccentsMapToWholeSourceRange() {
    let source = "cancio\u{0301}n ★"
    let filtered = ReadingFilter(characters: "★", terms: "").filter(source)
    #expect(filtered.text == "canción")
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 0, length: 7)) == [TextRange(location: 0, length: 8)])
    let word = "cafe\u{0301} ★"
    let wordFiltered = ReadingFilter(characters: "★", terms: "").filter(word)
    #expect(wordFiltered.text == "café")
    #expect(wordFiltered.originalRanges(forOutputRange: TextRange(location: 0, length: 4)) == [TextRange(location: 0, length: 5)])
    #expect(wordFiltered.originalRanges(forOutputRange: TextRange(location: 1, length: 2)) == [TextRange(location: 1, length: 2)])
    #expect(wordFiltered.originalRanges(forOutputRange: TextRange(location: 3, length: 1)) == [TextRange(location: 3, length: 2)])
}

@Test func durationRangesMatchSettings() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    defaults.set(999, forKey: "idleMinutes")
    defaults.set(999, forKey: "readingMinutes")
    defaults.set(999, forKey: "dictationMinutes")
    let high = Preferences(defaults: defaults)
    #expect(high.idleMinutes == 60)
    #expect(high.readingMinutes == 120)
    #expect(high.dictationMinutes == 60)
    defaults.set(-1, forKey: "idleMinutes")
    defaults.set(-1, forKey: "readingMinutes")
    defaults.set(-1, forKey: "dictationMinutes")
    let low = Preferences(defaults: defaults)
    #expect(low.idleMinutes == 1)
    #expect(low.readingMinutes == 1)
    #expect(low.dictationMinutes == 1)
}
