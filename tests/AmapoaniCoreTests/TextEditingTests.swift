import Foundation
import Testing
import AmapoaniCore

@Test func clampedOffsetsAndRangesStayInTheUTF16Bounds() {
    #expect(TextEditing.clampedOffset(-4, in: "abc") == 0)
    #expect(TextEditing.clampedOffset(99, in: "abc") == 3)
    #expect(TextEditing.clampedOffset(0, in: "") == 0)
    #expect(TextEditing.clampedOffset(8, in: "") == 0)
    #expect(TextEditing.clampedOffset(1, in: "a😀b") == 1)
    #expect(TextEditing.clampedOffset(3, in: "a😀b") == 3)
    let inside = TextEditing.clampedOffset(2, in: "a😀b")
    #expect(inside == 1 || inside == 3)
    #expect(TextEditing.clampedOffset(99, in: "a😀b") == 4)
    #expect(TextEditing.clampedRange(TextRange(location: 1, length: 10), in: "abc") == TextRange(location: 1, length: 2))
    #expect(TextEditing.clampedRange(TextRange(location: 3, length: 10), in: "abc") == TextRange(location: 3, length: 0))
    #expect(TextEditing.clampedRange(TextRange(location: -2, length: 3), in: "abc") == TextRange(location: 0, length: 3))
    #expect(TextEditing.clampedRange(TextRange(location: 1, length: -5), in: "abc") == TextRange(location: 1, length: 0))
    #expect(TextEditing.clampedRange(TextRange(location: 1, length: 2), in: "a😀b") == TextRange(location: 1, length: 2))
    let partial = TextEditing.clampedRange(TextRange(location: 2, length: 1), in: "a😀b")
    #expect(partial.location >= 0)
    #expect(partial.length >= 0)
    #expect(TextEditing.clampedOffset(partial.location, in: "a😀b") == partial.location)
    #expect(TextEditing.clampedOffset(partial.location + partial.length, in: "a😀b") == partial.location + partial.length)
}

@Test func insertDictationUsesCursorOrEnd() {
    let atEnd = TextEditing.insertDictation("world", into: "Hello", cursor: 5)
    #expect(atEnd.text == "Hello world")
    let noCursor = TextEditing.insertDictation("world", into: "Hello", cursor: nil)
    #expect(noCursor.text == "Hello\nworld")
    let empty = TextEditing.insertDictation("world", into: "", cursor: nil)
    #expect(empty.text == "world")
    let beforeWord = TextEditing.insertDictation("world", into: "Hello ", cursor: 6)
    #expect(beforeWord.text == "Hello world")
    let afterNewline = TextEditing.insertDictation("world", into: "Hello\n", cursor: nil)
    #expect(afterNewline.text == "Hello\nworld")
}

@Test func insertDictationHandlesEmojiAndPastEndOffsets() {
    let inside = TextEditing.insertDictation("word", into: "a😀b", cursor: 2)
    #expect(inside.text == "a word 😀b" || inside.text == "a😀 word b")
    #expect(inside.text.contains("😀"))
    #expect(inside.text.contains("word"))
    let pastEnd = TextEditing.insertDictation("word", into: "a😀b", cursor: 99)
    #expect(pastEnd.text == "a😀b word")
}

@Test(arguments: [".", ",", ";", ":", "!", "?", ")", "]", "}", "”", "’", "»", "…", "—"])
func insertDictationAddsNoSpaceBeforeClosingPunctuation(closing: String) {
    let result = TextEditing.insertDictation("word", into: "A\(closing)B", cursor: 1)
    #expect(result.text == "A word\(closing)B")
}

@Test func insertDictationAddsOneSpaceBeforeFollowingWord() {
    #expect(TextEditing.insertDictation("word", into: "AB", cursor: 1).text == "A word B")
    #expect(TextEditing.insertDictation("word", into: "A B", cursor: 2).text == "A word B")
    #expect(TextEditing.insertDictation("word.", into: "AB", cursor: 1).text == "A word. B")
    #expect(TextEditing.insertDictation("word", into: "AB", cursor: 0).text == "word AB")
}

@Test func insertReplacingSelectionInsertsAndReplaces() {
    let atCursor = TextEditing.insertReplacingSelection("X", into: "abc", selection: TextRange(location: 1, length: 0))
    #expect(atCursor.text == "aXbc")
    let replace = TextEditing.insertReplacingSelection("there", into: "hello world", selection: TextRange(location: 6, length: 5))
    #expect(replace.text == "hello there")
    let nilSelection = TextEditing.insertReplacingSelection("Z", into: "abc", selection: nil)
    #expect(nilSelection.text == "abcZ")
    let pastEnd = TextEditing.insertReplacingSelection("Z", into: "abc", selection: TextRange(location: 100, length: 5))
    #expect(pastEnd.text == "abcZ")
    let negative = TextEditing.insertReplacingSelection("Z", into: "abc", selection: TextRange(location: -4, length: -2))
    #expect(negative.text == "Zabc")
    let emoji = TextEditing.insertReplacingSelection("X", into: "a😀b", selection: TextRange(location: 2, length: 0))
    #expect(emoji.text.contains("😀"))
    #expect(emoji.text == "a X😀b" || emoji.text == "a😀 Xb" || emoji.text == "aX😀b" || emoji.text == "a😀Xb")
    #expect(emoji.text.contains("X"))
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
@Test func pasteDraftReplacesAllAndOneUndoRestores() {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "old text", selection: TextRange(location: 3, length: 2)))
    store.apply(.pasteDraft(text: "new"))
    #expect(store.state.draft == "new")
    #expect(store.state.isConsistent)
    store.apply(.undoDraft)
    #expect(store.state.draft == "old text")
    store.apply(.redoDraft)
    #expect(store.state.draft == "new")
}

@MainActor
@Test func pasteAtCursorInsertsAndOneUndoRestores() {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "abc", selection: TextRange(location: 1, length: 0)))
    store.apply(.pasteAtCursor(text: "X"))
    #expect(store.state.draft == "aXbc")
    store.apply(.undoDraft)
    #expect(store.state.draft == "abc")
    store.apply(.redoDraft)
    #expect(store.state.draft == "aXbc")
}

@MainActor
@Test func pasteOverSelectionReplacesItAndOneUndoRestores() {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "hello world", selection: TextRange(location: 6, length: 5)))
    store.apply(.pasteAtCursor(text: "there"))
    #expect(store.state.draft == "hello there")
    store.apply(.undoDraft)
    #expect(store.state.draft == "hello world")
    store.apply(.redoDraft)
    #expect(store.state.draft == "hello there")
}

@MainActor
@Test func dictationResultIntoDraftCanBeUndoneOnce() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base", selection: TextRange(location: 4, length: 0)))
    let taskID = try startDictationTask(store, expanded: false, destination: .none)
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: "Spoken"))
    #expect(store.state.draft == "Base Spoken")
    #expect(store.state.capsuleState == .expandedText)
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base")
}

@MainActor
@Test func dictationInsertsAtCursorAndAtEnd() throws {
    let cursorStore = InteractionStore()
    cursorStore.apply(.changeDraft(text: "Hello world", selection: TextRange(location: 5, length: 0)))
    let cursorTask = try startDictationTask(cursorStore, expanded: true, destination: .none)
    cursorStore.apply(.finishDictation)
    cursorStore.apply(.dictationFinished(taskID: cursorTask, remainingText: "there"))
    #expect(cursorStore.state.draft == "Hello there world")
    let endStore = InteractionStore()
    endStore.apply(.changeDraft(text: "Hello", selection: TextRange(location: 5, length: 0)))
    let endTask = try startDictationTask(endStore, expanded: true, destination: .none)
    endStore.apply(.finishDictation)
    endStore.apply(.dictationFinished(taskID: endTask, remainingText: "world"))
    #expect(endStore.state.draft == "Hello world")
    let direct = TextEditing.insertDictation("world", into: "Hello", cursor: nil)
    #expect(direct.text == "Hello\nworld")
}

@MainActor
@Test func editsDuringDictationAreNeverOverwritten() throws {
    let store = InteractionStore()
    let taskID = try startDictationTask(store, expanded: true, destination: .none)
    store.apply(.dictationSegment(taskID: taskID, text: "hello"))
    #expect(store.state.draft.contains("hello"))
    store.apply(.changeDraft(text: "edited hello", selection: TextRange(location: 12, length: 0)))
    #expect(store.state.draft == "edited hello")
    store.apply(.dictationSegment(taskID: taskID, text: "world"))
    #expect(store.state.draft.contains("edited hello"))
    #expect(store.state.draft.contains("world"))
    #expect(store.state.draft != "hello world")
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: "hello world"))
    #expect(store.state.draft.contains("edited hello"))
    #expect(store.state.draft != "hello world")
    #expect(store.state.isConsistent)
}

@MainActor
@Test func editingOffsetsInsideEmojiAndPastEndStayConsistent() {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "a😀b", selection: TextRange(location: 2, length: 0)))
    #expect(store.state.isConsistent)
    #expect(store.state.cursor == nil || store.state.cursor == 1 || store.state.cursor == 3)
    store.apply(.changeDraft(text: "abc", selection: TextRange(location: 100, length: 5)))
    #expect(store.state.isConsistent)
    store.apply(.pasteAtCursor(text: "Z"))
    #expect(store.state.draft == "abcZ")
    store.apply(.selectDraft(TextRange(location: 99, length: 99)))
    #expect(store.state.isConsistent)
    #expect(store.state.selection == TextRange(location: 4, length: 0))
    store.apply(.selectDraft(TextRange(location: 1, length: 2)))
    #expect(store.state.viewState.selection == TextRange(location: 1, length: 2))
}

@MainActor
@Test func copyDraftCopiesTheDraftText() {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "copy me", selection: TextRange(location: 7, length: 0)))
    let effects = store.apply(.copyDraft)
    #expect(effects == [.copyToPasteboard(text: "copy me")])
}
