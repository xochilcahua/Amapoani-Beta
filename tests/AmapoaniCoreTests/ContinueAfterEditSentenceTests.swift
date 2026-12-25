import Foundation
import Testing
import AmapoaniCore

@MainActor
@Test func withoutWordTimesResumeStartsAtCurrentSentence() throws {
    let text = "First sentence here. Second sentence follows. Third sentence ends."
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
            elapsedMilliseconds: 2_500,
            totalMilliseconds: 5_000,
            spokenWordRange: nil
        )
    ))
    store.apply(.clickFollowAlongText)
    let edited = "Intro. " + text
    store.apply(.changeDraft(text: edited, selection: TextRange(location: edited.utf16.count, length: 0)))
    _ = store.apply(.togglePlayback)
    let expected = (edited as NSString).range(of: "Second").location
    #expect(store.state.draftResumePoint == ReadingResumePoint(utf16Offset: expected, elapsedMilliseconds: 2_500))
}
