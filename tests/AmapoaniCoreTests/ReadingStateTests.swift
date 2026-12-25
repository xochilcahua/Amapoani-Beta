import Foundation
import Testing
import AmapoaniCore

@MainActor
private func beginReading(
    _ store: InteractionStore,
    source: ReadingSource,
    text: String
) throws -> SpeechTaskID {
    let request = ReadingRequest(source: source, text: text)
    let effects = store.apply(.startReading(request))
    let start = try #require(effects.compactMap { effect -> ReadingStart? in
        if case .startReading(let value) = effect { return value }
        return nil
    }.first)
    #expect(start.request == request)
    #expect(store.state.activeTaskID == start.taskID)
    return start.taskID
}

@MainActor
@Test func selectionReadingExpandsIntoDraftAndKeepsDraftSeparate() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "My notes", selection: TextRange(location: 8, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .selection, text: "Selected text")
    store.apply(.readingPlaying(taskID: taskID))
    #expect(store.state.capsuleState == .expandedText)
    #expect(store.state.expandedTextMode == .draft)
    #expect(store.state.viewState.text == "My notes")
    #expect(store.state.draft == "My notes")
    #expect(store.state.reading?.text == "Selected text")
    #expect(store.state.snapshot == "Selected text")
    #expect(store.state.phase == .playing)
}

@MainActor
@Test func editingDraftDuringSelectionReadingNeverDisturbsIt() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "My notes", selection: TextRange(location: 8, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .selection, text: "Selected text")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 1_200, totalMilliseconds: 5_000, spokenWordRange: TextRange(location: 0, length: 8))))
    let before = store.state.reading
    let editEffects = store.apply(.changeDraft(text: "My notes edited", selection: TextRange(location: 15, length: 0)))
    #expect(editEffects.isEmpty)
    #expect(store.state.phase == .playing)
    #expect(store.state.reading == before)
    #expect(store.state.draft == "My notes edited")
    let pasteEffects = store.apply(.pasteDraft(text: "Replacement notes"))
    #expect(pasteEffects.isEmpty)
    #expect(store.state.phase == .playing)
    #expect(store.state.reading == before)
    #expect(store.state.draft == "Replacement notes")
    let clearEffects = store.apply(.clearDraft)
    #expect(clearEffects.isEmpty)
    #expect(store.state.phase == .playing)
    #expect(store.state.reading == before)
    #expect(store.state.draft.isEmpty)
    #expect(store.state.reading?.text == "Selected text")
    #expect(store.state.reading?.elapsedMilliseconds == 1_200)
}

@MainActor
@Test func clickingSelectionReadingTextNeverPausesOrCopiesTextIntoDraft() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "My notes", selection: TextRange(location: 8, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .selection, text: "Selected text")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.clickFollowAlongText)
    #expect(store.state.phase == .playing)
    #expect(store.state.draft == "My notes")
    #expect(store.state.reading?.text == "Selected text")
    #expect(store.state.reading?.taskID == taskID)
}

@MainActor
@Test func showFollowAlongAndShowDraftSwitchSelectionViewsByHand() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "My notes", selection: TextRange(location: 8, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .selection, text: "Selected text")
    store.apply(.readingPlaying(taskID: taskID))
    let reading = store.state.reading
    #expect(store.state.expandedTextMode == .draft)
    let toFollow = store.apply(.showFollowAlong)
    #expect(toFollow.isEmpty)
    #expect(store.state.expandedTextMode == .followAlong)
    #expect(store.state.viewState.text == "Selected text")
    #expect(store.state.draft == "My notes")
    #expect(store.state.reading == reading)
    let toDraft = store.apply(.showDraft)
    #expect(toDraft.isEmpty)
    #expect(store.state.expandedTextMode == .draft)
    #expect(store.state.viewState.text == "My notes")
    #expect(store.state.reading == reading)
}

@MainActor
@Test func selectionReadingPauseAndPlayResumeTheSameReadingAfterEdits() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "My notes", selection: TextRange(location: 8, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .selection, text: "Selected text")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 900, totalMilliseconds: 4_000)))
    store.apply(.changeDraft(text: "Different notes", selection: TextRange(location: 15, length: 0)))
    let pause = store.apply(.togglePlayback)
    #expect(pause == [.pauseReading(taskID: taskID)])
    #expect(store.state.phase == .paused)
    store.apply(.changeDraft(text: "More notes", selection: TextRange(location: 10, length: 0)))
    let resume = store.apply(.togglePlayback)
    #expect(resume.contains(.resumeReading(taskID: taskID)))
    #expect(!resume.contains(.requestDraftReading))
    #expect(store.state.phase == .playing)
    #expect(store.state.reading?.taskID == taskID)
    #expect(store.state.reading?.elapsedMilliseconds == 900)
    #expect(store.state.reading?.text == "Selected text")
    #expect(store.state.draft == "More notes")
}

@MainActor
@Test func draftReadingStartsInFollowAlongAndClickPausesIntoDraftEditing() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Hello there", selection: TextRange(location: 11, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .draft, text: "Hello there")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 1_200, totalMilliseconds: 5_000, spokenWordRange: TextRange(location: 0, length: 5))))
    #expect(store.state.expandedTextMode == .followAlong)
    #expect(store.state.viewState.text == "Hello there")
    let clickEffects = store.apply(.clickFollowAlongText)
    #expect(clickEffects == [.pauseReading(taskID: taskID)])
    #expect(store.state.phase == .paused)
    #expect(store.state.expandedTextMode == .draft)
    #expect(store.state.draft == "Hello there")
    #expect(store.state.reading?.elapsedMilliseconds == 1_200)
    let resume = store.apply(.togglePlayback)
    #expect(resume == [.resumeReading(taskID: taskID)])
    #expect(store.state.phase == .playing)
    #expect(store.state.reading?.taskID == taskID)
    #expect(store.state.reading?.elapsedMilliseconds == 1_200)
}

@MainActor
@Test func draftReadingClickThenEditThenPlayRequestsFreshDraftReading() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Hello there", selection: TextRange(location: 11, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .draft, text: "Hello there")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 700, totalMilliseconds: 3_000)))
    _ = store.apply(.clickFollowAlongText)
    #expect(store.state.phase == .paused)
    store.apply(.changeDraft(text: "Hello edited", selection: TextRange(location: 12, length: 0)))
    let play = store.apply(.togglePlayback)
    #expect(play.contains(.requestDraftReading))
    #expect(!play.contains(.resumeReading(taskID: taskID)))
    #expect(store.state.draft == "Hello edited")
}

@MainActor
@Test func pauseButtonKeepsFollowAlongOnScreenAndResumesAnywhere() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Hello there", selection: TextRange(location: 11, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .draft, text: "Hello there")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 2_300, totalMilliseconds: 6_000)))
    let pause = store.apply(.togglePlayback)
    #expect(pause == [.pauseReading(taskID: taskID)])
    #expect(store.state.phase == .paused)
    #expect(store.state.expandedTextMode == .followAlong)
    #expect(store.state.viewState.text == "Hello there")
    #expect(store.state.reading?.elapsedMilliseconds == 2_300)
    let resume = store.apply(.togglePlayback)
    #expect(resume == [.resumeReading(taskID: taskID)])
    #expect(store.state.phase == .playing)
    #expect(store.state.expandedTextMode == .followAlong)
    #expect(store.state.reading?.elapsedMilliseconds == 2_300)
    #expect(store.state.reading?.taskID == taskID)
}

@MainActor
@Test func manualViewSwitchDoesNotPauseDraftReading() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Draft text", selection: TextRange(location: 10, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .draft, text: "Draft text")
    store.apply(.readingPlaying(taskID: taskID))
    let toDraft = store.apply(.showDraft)
    #expect(toDraft.isEmpty)
    #expect(store.state.phase == .playing)
    #expect(store.state.expandedTextMode == .draft)
    let toFollow = store.apply(.showFollowAlong)
    #expect(toFollow.isEmpty)
    #expect(store.state.phase == .playing)
    #expect(store.state.expandedTextMode == .followAlong)
    #expect(store.state.draft == "Draft text")
}

@MainActor
@Test func readingProgressSeekSpeedFinishFailStopAndRestart() throws {
    let store = InteractionStore()
    let taskID = try beginReading(store, source: .draft, text: "Hello world")
    #expect(store.state.phase == .loading)
    #expect(store.state.capsuleState == .compactPlayback)
    store.apply(.readingPlaying(taskID: taskID))
    #expect(store.state.phase == .playing)
    let progress = ReadingProgress(elapsedMilliseconds: 1_000, totalMilliseconds: 4_000, spokenWordRange: TextRange(location: 0, length: 5))
    store.apply(.readingProgress(taskID: taskID, progress: progress))
    #expect(store.state.reading?.elapsedMilliseconds == 1_000)
    #expect(store.state.reading?.totalMilliseconds == 4_000)
    #expect(store.state.reading?.spokenWordRange == TextRange(location: 0, length: 5))
    #expect(store.state.viewState.progress == 0.25)
    #expect(store.state.isConsistent)
    let seek = store.apply(.seek(toMilliseconds: 2_500))
    #expect(seek == [.seekReading(taskID: taskID, toMilliseconds: 2_500)])
    #expect(store.state.reading?.elapsedMilliseconds == 2_500)
    let speed = store.apply(.setReadingSpeed(percent: 150))
    #expect(speed == [.setReadingSpeed(taskID: taskID, percent: 150)])
    #expect(store.state.reading?.speedPercent == 150)
    let stop = store.apply(.stopReading)
    #expect(stop == [.stopReading(taskID: taskID)])
    #expect(store.state.activity == .none)
    #expect(store.state.phase == .idle)
    let secondTask = try beginReading(store, source: .selection, text: "Second")
    store.apply(.readingPlaying(taskID: secondTask))
    store.apply(.readingFinished(taskID: secondTask))
    #expect(store.state.activity == .none)
    #expect(store.state.phase == .idle)
    let thirdTask = try beginReading(store, source: .draft, text: "Third")
    store.apply(.readingPlaying(taskID: thirdTask))
    let failed = store.apply(.readingFailed(taskID: thirdTask, message: "engine failed"))
    #expect(failed.isEmpty)
    #expect(store.state.activity == .none)
    #expect(store.state.message == "engine failed")
}

@MainActor
@Test func readingFinishedLeavesExpandedDraftViewWhenItStartedExpanded() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Draft body", selection: TextRange(location: 10, length: 0)))
    store.apply(.expand)
    let taskID = try beginReading(store, source: .draft, text: "Draft body")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingFinished(taskID: taskID))
    #expect(store.state.activity == .none)
    #expect(store.state.isExpanded)
    #expect(store.state.capsuleState == .expandedText)
    #expect(store.state.expandedTextMode == .draft)
    #expect(store.state.viewState.text == "Draft body")
}

@MainActor
@Test func emptyReadingRequestIsRefused() {
    let store = InteractionStore()
    let before = store.state
    let effects = store.apply(.startReading(ReadingRequest(source: .draft, text: "   \n ")))
    #expect(effects.isEmpty)
    #expect(store.state == before)
}

@MainActor
@Test func staleReadingEventsAreRefused() throws {
    let store = InteractionStore()
    let taskID = try beginReading(store, source: .draft, text: "Current")
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 300, totalMilliseconds: 1_000)))
    let stale = SpeechTaskID(rawValue: taskID.rawValue &+ 7_777)
    let before = store.state
    let events: [InteractionEvent] = [
        .readingPlaying(taskID: stale),
        .readingProgress(taskID: stale, progress: ReadingProgress(elapsedMilliseconds: 999, totalMilliseconds: 1_000)),
        .readingFinished(taskID: stale),
        .readingFailed(taskID: stale, message: "old")
    ]
    for event in events {
        #expect(store.apply(event).isEmpty)
        #expect(store.state == before)
    }
}
