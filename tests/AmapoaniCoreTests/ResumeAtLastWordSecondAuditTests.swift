import Foundation
import Testing
import AmapoaniCore

private func secondAuditWordRange(_ word: String, in text: String) -> AmapoaniCore.TextRange {
    let range = (text as NSString).range(of: word)
    return AmapoaniCore.TextRange(location: range.location, length: range.length)
}

@MainActor
private func secondAuditStartReading(
    _ store: InteractionStore,
    text: String
) throws -> SpeechTaskID {
    store.apply(.changeDraft(text: text, selection: AmapoaniCore.TextRange(location: text.utf16.count, length: 0)))
    store.apply(.expand)
    let effects = store.apply(.startReading(ReadingRequest(source: .draft, text: text)))
    let start = try #require(
        effects.compactMap { effect -> ReadingStart? in
            if case .startReading(let start) = effect { return start }
            return nil
        }.first)
    store.apply(.readingPlaying(taskID: start.taskID))
    return start.taskID
}

@Suite("Resume at last word second audit")
@MainActor
struct ResumeAtLastWordSecondAuditTests {
    @Test("A pause between sentences resumes at the last known word")
    func pauseBetweenSentencesKeepsTheLastWord() throws {
        let text = "First sentence. Second sentence."
        let store = InteractionStore()
        let taskID = try secondAuditStartReading(store, text: text)
        store.apply(.readingProgress(
            taskID: taskID,
            progress: ReadingProgress(
                elapsedMilliseconds: 500,
                totalMilliseconds: 5_000,
                spokenWordRange: secondAuditWordRange("First", in: text))))
        store.apply(.readingProgress(
            taskID: taskID,
            progress: ReadingProgress(
                elapsedMilliseconds: 2_500,
                totalMilliseconds: 5_000,
                spokenWordRange: nil)))

        store.apply(.clickFollowAlongText)
        let edited = "Intro. " + text
        store.apply(.changeDraft(text: edited, selection: AmapoaniCore.TextRange(location: edited.utf16.count, length: 0)))
        _ = store.apply(.togglePlayback)

        let expected = secondAuditWordRange("First", in: edited).location
        #expect(
            store.state.draftResumePoint
                == ReadingResumePoint(utf16Offset: expected, elapsedMilliseconds: 2_500))
    }

    @Test("The elapsed guess is still used when no word was ever spoken")
    func noWordEverSpokenUsesTheGuess() throws {
        let text = "First sentence. Second sentence."
        let store = InteractionStore()
        let taskID = try secondAuditStartReading(store, text: text)
        store.apply(.readingProgress(
            taskID: taskID,
            progress: ReadingProgress(
                elapsedMilliseconds: 2_500,
                totalMilliseconds: 5_000,
                spokenWordRange: nil)))

        store.apply(.clickFollowAlongText)
        let edited = "Intro. " + text
        store.apply(.changeDraft(text: edited, selection: AmapoaniCore.TextRange(location: edited.utf16.count, length: 0)))
        _ = store.apply(.togglePlayback)

        let guessed = (edited as NSString).range(of: "Second").location
        #expect(
            store.state.draftResumePoint
                == ReadingResumePoint(utf16Offset: guessed, elapsedMilliseconds: 2_500))
    }
}
