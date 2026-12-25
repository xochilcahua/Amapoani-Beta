import Foundation
import Testing
import AmapoaniCore

typealias TextRange = AmapoaniCore.TextRange

private func wordRange(_ word: String, in text: String) -> TextRange {
    let range = (text as NSString).range(of: word)
    return TextRange(location: range.location, length: range.length)
}

@MainActor
private func pausedDraftReading(
    text: String,
    spokenWord: String,
    elapsedMilliseconds: UInt64 = 1_000
) throws -> (store: InteractionStore, taskID: SpeechTaskID) {
    let store = InteractionStore()
    store.apply(.changeDraft(text: text, selection: TextRange(location: text.utf16.count, length: 0)))
    store.apply(.expand)
    let effects = store.apply(.startReading(ReadingRequest(source: .draft, text: text)))
    let start = try #require(effects.compactMap { effect -> ReadingStart? in
        if case .startReading(let value) = effect { return value }
        return nil
    }.first)
    store.apply(.readingPlaying(taskID: start.taskID))
    store.apply(.readingProgress(
        taskID: start.taskID,
        progress: ReadingProgress(
            elapsedMilliseconds: elapsedMilliseconds,
            totalMilliseconds: 5_000,
            spokenWordRange: wordRange(spokenWord, in: text)
        )
    ))
    store.apply(.clickFollowAlongText)
    return (store, start.taskID)
}

@MainActor
@Test func uneditedDraftResumesTheSameReading() throws {
    let (store, taskID) = try pausedDraftReading(text: "one two three four", spokenWord: "three")
    let effects = store.apply(.togglePlayback)
    #expect(effects == [.resumeReading(taskID: taskID)])
    #expect(store.state.draftResumePoint == nil)
    #expect(store.state.phase == .playing)
}

@MainActor
@Test func editAfterThePlaceKeepsTheSameWord() throws {
    let (store, _) = try pausedDraftReading(text: "one two three four", spokenWord: "three")
    store.apply(.changeDraft(text: "one two three FOUR", selection: TextRange(location: 18, length: 0)))
    _ = store.apply(.togglePlayback)
    #expect(store.state.draftResumePoint == ReadingResumePoint(utf16Offset: 8, elapsedMilliseconds: 1_000))
}

@MainActor
@Test func editBeforeThePlaceMovesTheSameWord() throws {
    let (store, _) = try pausedDraftReading(text: "one two three four", spokenWord: "three")
    store.apply(.changeDraft(text: "zero one two three four", selection: TextRange(location: 23, length: 0)))
    _ = store.apply(.togglePlayback)
    #expect(store.state.draftResumePoint == ReadingResumePoint(utf16Offset: 13, elapsedMilliseconds: 1_000))
}

@MainActor
@Test func editAcrossThePlaceStartsAtTheChangedPart() throws {
    let (store, _) = try pausedDraftReading(text: "one two three four", spokenWord: "three")
    store.apply(.changeDraft(text: "one TWO four", selection: TextRange(location: 12, length: 0)))
    _ = store.apply(.togglePlayback)
    #expect(store.state.draftResumePoint == ReadingResumePoint(utf16Offset: 4, elapsedMilliseconds: 1_000))
}

@MainActor
@Test func deletingTheRestEndsQuietly() throws {
    let (store, taskID) = try pausedDraftReading(text: "one two three four", spokenWord: "three")
    store.apply(.changeDraft(text: "one two ", selection: TextRange(location: 8, length: 0)))
    let effects = store.apply(.togglePlayback)
    #expect(effects == [.stopReading(taskID: taskID)])
    #expect(store.state.activity == .none)
    #expect(store.state.message.isEmpty)
    #expect(store.state.draftResumePoint == nil)
}

@MainActor
@Test func emptyingTheDraftReportsNothingToRead() throws {
    let (store, taskID) = try pausedDraftReading(text: "one two three four", spokenWord: "three")
    store.apply(.clearDraft)
    let effects = store.apply(.togglePlayback)
    #expect(effects == [.stopReading(taskID: taskID)])
    #expect(store.state.activity == .none)
    #expect(store.state.message == "Select text or type a draft.")
    #expect(store.state.draftResumePoint == nil)
}

@MainActor
@Test func followAlongShowsTheWholeEditedTextFromThePlace() throws {
    let (store, _) = try pausedDraftReading(text: "one two three four", spokenWord: "three")
    let edited = "one two three four five"
    store.apply(.changeDraft(text: edited, selection: TextRange(location: 23, length: 0)))
    _ = store.apply(.togglePlayback)
    let point = try #require(store.state.draftResumePoint)
    store.apply(.startReading(ReadingRequest(
        source: .draft,
        text: edited,
        resumeFromUTF16: point.utf16Offset,
        resumeElapsedMilliseconds: point.elapsedMilliseconds
    )))
    #expect(store.state.viewState.text == edited)
    #expect(store.state.viewState.spokenWordRange?.location == point.utf16Offset)
    #expect(store.state.reading?.elapsedMilliseconds == 1_000)
}

@MainActor
@Test func thePlaceIsMappedInTheFilteredTextTheReaderUses() throws {
    let filter = ReadingFilter(characters: "", terms: "skip")
    let original = "one skip two three four"
    let filtered = filter.filter(original).text
    let (store, _) = try pausedDraftReading(text: filtered, spokenWord: "three")
    let editedOriginal = "zero one skip two three four"
    let editedFiltered = filter.filter(editedOriginal).text
    store.apply(.changeDraft(text: editedFiltered, selection: TextRange(location: editedFiltered.utf16.count, length: 0)))
    _ = store.apply(.togglePlayback)
    let expected = wordRange("three", in: editedFiltered).location
    #expect(store.state.draftResumePoint?.utf16Offset == expected)
}

@MainActor
@Test func emojiAndCombinedCharactersKeepTheWordBoundary() throws {
    let (store, _) = try pausedDraftReading(text: "a 😀 b c d", spokenWord: "c")
    let edited = "a 😀 b 😀😀 e\u{0301} c d"
    store.apply(.changeDraft(text: edited, selection: TextRange(location: edited.utf16.count, length: 0)))
    _ = store.apply(.togglePlayback)
    let expected = wordRange("c", in: edited).location
    #expect(store.state.draftResumePoint?.utf16Offset == expected)
}

@MainActor
@Test func secondEditAndPlayMapsAgainFromTheNewPlace() throws {
    let (store, _) = try pausedDraftReading(text: "one two three four", spokenWord: "three")
    store.apply(.changeDraft(text: "one two three FOUR", selection: TextRange(location: 18, length: 0)))
    _ = store.apply(.togglePlayback)
    let first = try #require(store.state.draftResumePoint)
    store.apply(.startReading(ReadingRequest(
        source: .draft,
        text: "one two three FOUR",
        resumeFromUTF16: first.utf16Offset,
        resumeElapsedMilliseconds: first.elapsedMilliseconds
    )))
    let taskID = try #require(store.state.activeTaskID)
    store.apply(.readingPlaying(taskID: taskID))
    store.apply(.readingProgress(
        taskID: taskID,
        progress: ReadingProgress(
            elapsedMilliseconds: 1_500,
            totalMilliseconds: 6_000,
            spokenWordRange: wordRange("three", in: "one two three FOUR")
        )
    ))
    store.apply(.clickFollowAlongText)
    store.apply(.changeDraft(text: "intro one two three FOUR", selection: TextRange(location: 24, length: 0)))
    _ = store.apply(.togglePlayback)
    #expect(store.state.draftResumePoint == ReadingResumePoint(utf16Offset: 14, elapsedMilliseconds: 1_500))
}
