import Foundation
import Testing
import AmapoaniCore

@MainActor
private func beginDictation(_ store: InteractionStore, expanded: Bool = true) throws -> SpeechTaskID {
    let effects = store.apply(.startDictation(expanded: expanded, destination: .none))
    let start = try #require(effects.compactMap { effect -> DictationStart? in
        if case .startDictation(let value) = effect { return value }
        return nil
    }.first)
    return start.taskID
}

@MainActor
private func dictate(_ store: InteractionStore, _ taskID: SpeechTaskID, _ text: String) {
    store.apply(.dictationSegment(taskID: taskID, text: text))
}

@MainActor
private func edit(_ store: InteractionStore, to text: String, cursor: Int) {
    store.apply(.changeDraft(text: text, selection: TextRange(location: cursor, length: 0)))
}

private func boundaries(_ text: String) -> [Int] {
    var result = [0]
    var offset = 0
    for character in text {
        offset += character.utf16.count
        result.append(offset)
    }
    return result
}

@MainActor
@Test func editBeforeTheDictatedWordsKeepsTheNextWordsAfterThem() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    #expect(store.state.draft == "Alpha. one Omega.")

    edit(store, to: "Alpha! one Omega.", cursor: 7)
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Alpha! one two Omega.")
}

@MainActor
@Test func editAfterTheDictatedWordsKeepsTheNextWordsAfterThem() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")

    edit(store, to: "Alpha. one Omega!", cursor: 18)
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Alpha. one two Omega!")
}

@MainActor
@Test func editInsideTheDictatedWordsKeepsTheNextWordsAfterTheirEnd() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")

    edit(store, to: "Alpha. oneX Omega.", cursor: 11)
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Alpha. oneX two Omega.")
}

@MainActor
@Test func deletingTheDictatedWordsKeepsTheNextWordsWhereTheyWere() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")

    edit(store, to: "Alpha. Omega.", cursor: 7)
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Alpha. two Omega.")
}

@MainActor
@Test func clicksSelectionsAndCursorMovesNeverMoveThePlace() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")

    store.apply(.selectDraft(TextRange(location: 0, length: 0)))
    store.apply(.selectDraft(TextRange(location: 8, length: 4)))
    store.apply(.selectDraft(TextRange(location: 13, length: 0)))
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Alpha. one two Omega.")
}

@MainActor
@Test func afterStoppingANewDictationStartsAtTheMovedCursor() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 0, length: 0)))
    let first = try beginDictation(store)
    dictate(store, first, "one")
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: first, remainingText: ""))
    #expect(store.state.activity == .none)

    store.apply(.selectDraft(TextRange(location: 11, length: 0)))
    let second = try beginDictation(store)
    dictate(store, second, "two")
    #expect(store.state.draft == "one Alpha. two Omega.")
}

@MainActor
@Test func liveWordsShowWhereTheFinalWordsWillGo() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base Tail", selection: TextRange(location: 5, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    #expect(store.state.draft == "Base one Tail")

    store.apply(.selectDraft(TextRange(location: 0, length: 0)))
    store.apply(.dictationPreview(taskID: taskID, text: "two"))
    #expect(store.state.viewState.previewText == "two")
    #expect(store.state.viewState.previewLocation == 9)

    edit(store, to: "B one Tail", cursor: 1)
    store.apply(.dictationPreview(taskID: taskID, text: "three"))
    #expect(store.state.viewState.previewLocation == 6)

    dictate(store, taskID, "three")
    #expect(store.state.draft == "B one three Tail")
}

@MainActor
@Test func undoDuringDictationKeepsThePlaceAfterTheDictatedWords() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base Tail", selection: TextRange(location: 5, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")

    edit(store, to: "Base oneX Tail", cursor: 9)
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base one Tail")
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Base one two Tail")
}

@MainActor
@Test func redoDuringDictationKeepsThePlaceAfterTheDictatedWords() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base Tail", selection: TextRange(location: 5, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")

    edit(store, to: "Base oneX Tail", cursor: 9)
    store.apply(.undoDraft)
    store.apply(.redoDraft)
    #expect(store.state.draft == "Base oneX Tail")
    dictate(store, taskID, "three")
    #expect(store.state.draft == "Base oneX three Tail")
}

@MainActor
@Test func pasteDuringDictationCountsAsAnEditAndKeepsThePlace() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base Tail", selection: TextRange(location: 5, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")

    store.apply(.selectDraft(TextRange(location: 13, length: 0)))
    store.apply(.pasteAtCursor(text: "X"))
    #expect(store.state.draft == "Base one TailX")
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Base one two TailX")
}

@MainActor
@Test func spacingAndCapitalsFollowTheCursorRulesAtThePlace() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    dictate(store, taskID, "Two")
    #expect(store.state.draft == "Alpha. one Two Omega.")
}

@MainActor
@Test func emojiAndCombinedCharactersKeepWholePlaces() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "😀", selection: TextRange(location: 0, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    #expect(store.state.draft == "one 😀")
    dictate(store, taskID, "e\u{0301}")
    #expect(store.state.draft == "one e\u{0301} 😀")
    dictate(store, taskID, "next")
    #expect(store.state.draft == "one e\u{0301} next 😀")
}

@MainActor
@Test func clicksBeforeTheFirstDictatedWordNeverMoveThePlace() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    store.apply(.selectDraft(TextRange(location: 0, length: 5)))
    store.apply(.dictationPreview(taskID: taskID, text: "one"))
    #expect(store.state.viewState.previewLocation == 7)
    dictate(store, taskID, "one")
    #expect(store.state.draft == "Alpha. one Omega.")
}

@MainActor
@Test func clicksWithoutAnEarlierCursorKeepTheFirstWordsAtTheEnd() throws {
    let store = InteractionStore()
    store.apply(.expand)
    #expect(store.state.cursor == nil)
    let taskID = try beginDictation(store)
    store.apply(.pasteAtCursor(text: "Note"))
    store.apply(.selectDraft(TextRange(location: 0, length: 0)))
    #expect(store.state.viewState.previewLocation == 4)
    dictate(store, taskID, "one")
    #expect(store.state.draft == "Note one")
}

@MainActor
@Test func editBeforeTheFirstDictatedWordKeepsThePlace() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    edit(store, to: "A. Omega.", cursor: 1)
    dictate(store, taskID, "one")
    #expect(store.state.draft == "A. one Omega.")
}

@MainActor
@Test func commaTypedAfterTheDictatedWordsStaysBeforeTheNextWords() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 7, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    edit(store, to: "Alpha. one, Omega.", cursor: 11)
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Alpha. one, two Omega.")

    let atEnd = InteractionStore()
    let endTask = try beginDictation(atEnd)
    dictate(atEnd, endTask, "one")
    edit(atEnd, to: "one,", cursor: 4)
    dictate(atEnd, endTask, "two")
    #expect(atEnd.state.draft == "one, two")
}

@MainActor
@Test func spaceTypedAtThePlaceBeforeAnotherSpaceStaysBeforeTheNextWords() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base Tail", selection: TextRange(location: 4, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    #expect(store.state.draft == "Base one Tail")
    edit(store, to: "Base one  Tail", cursor: 9)
    edit(store, to: "Base one and Tail", cursor: 12)
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Base one and two Tail")
    store.apply(.undoDraft)
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base one two Tail")
    dictate(store, taskID, "three")
    #expect(store.state.draft == "Base one two three Tail")
}

@MainActor
@Test func undoOfADeletionAcrossThePlaceBringsBackTheTextAndThePlace() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base Tail", selection: TextRange(location: 4, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    store.apply(.selectDraft(TextRange(location: 4, length: 5)))
    edit(store, to: "BaseTail", cursor: 4)
    dictate(store, taskID, "two")
    #expect(store.state.draft == "Base two Tail")
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base one two  Tail")
    store.apply(.redoDraft)
    #expect(store.state.draft == "Base two Tail")
    store.apply(.undoDraft)
    dictate(store, taskID, "three")
    #expect(store.state.draft == "Base one two three Tail")
}

@MainActor
@Test func undoAfterDeletingAndRestoringDictatedWordsStillRemovesThem() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base Tail", selection: TextRange(location: 4, length: 0)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    edit(store, to: "Base Tail!", cursor: 10)
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base one Tail")
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: "two"))
    #expect(store.state.draft == "Base one two Tail")
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base Tail")
}

private func caret(_ location: Int) -> TextRange {
    TextRange(location: location, length: 0)
}

@MainActor
@Test func arrivingWordsKeepTheCursorOnItsText() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: caret(7)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    #expect(store.state.selection == caret(11))
    dictate(store, taskID, "two")
    #expect(store.state.selection == caret(15))

    store.apply(.selectDraft(caret(3)))
    dictate(store, taskID, "three")
    #expect(store.state.draft == "Alpha. one two three Omega.")
    #expect(store.state.selection == caret(3))

    store.apply(.selectDraft(caret(27)))
    dictate(store, taskID, "four")
    #expect(store.state.selection == caret(32))
    #expect(store.state.cursor == 32)
}

@MainActor
@Test func arrivingWordsKeepBothEndsOfASelectionOnTheirText() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: caret(7)))
    let taskID = try beginDictation(store)
    store.apply(.selectDraft(TextRange(location: 5, length: 4)))
    dictate(store, taskID, "one")
    #expect(store.state.draft == "Alpha. one Omega.")
    #expect(store.state.selection == TextRange(location: 5, length: 8))
    #expect(store.state.cursor == 13)

    store.apply(.selectDraft(TextRange(location: 11, length: 5)))
    dictate(store, taskID, "two")
    #expect(store.state.selection == TextRange(location: 15, length: 5))

    store.apply(.selectDraft(TextRange(location: 11, length: 4)))
    dictate(store, taskID, "three")
    #expect(store.state.selection == TextRange(location: 11, length: 4))
}

@MainActor
@Test func finalWordsAfterStopKeepTheCursorOnItsText() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: caret(7)))
    let taskID = try beginDictation(store)
    store.apply(.selectDraft(caret(10)))
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: "one"))
    #expect(store.state.draft == "Alpha. one Omega.")
    #expect(store.state.selection == caret(14))

    store.apply(.undoDraft)
    #expect(store.state.draft == "Alpha. Omega.")
    #expect(store.state.selection == caret(10))
    store.apply(.redoDraft)
    #expect(store.state.draft == "Alpha. one Omega.")
    #expect(store.state.selection == caret(14))
}

@MainActor
@Test func undoAndRedoOfAnEditPutTheCursorAtThatEdit() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: caret(7)))
    let taskID = try beginDictation(store)
    dictate(store, taskID, "one")
    edit(store, to: "Alpha. one Omega.X", cursor: 18)
    dictate(store, taskID, "two")
    store.apply(.selectDraft(caret(0)))
    store.apply(.undoDraft)
    #expect(store.state.draft == "Alpha. one two Omega.")
    #expect(store.state.selection == caret(21))
    store.apply(.selectDraft(caret(0)))
    store.apply(.redoDraft)
    #expect(store.state.draft == "Alpha. one two Omega.X")
    #expect(store.state.selection == caret(22))

    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: ""))
    store.apply(.undoDraft)
    #expect(store.state.draft == "Alpha. Omega.X")
    #expect(store.state.selection == caret(14))
    store.apply(.selectDraft(caret(0)))
    store.apply(.undoDraft)
    #expect(store.state.draft == "Alpha. Omega.")
    #expect(store.state.selection == caret(13))
    store.apply(.redoDraft)
    #expect(store.state.draft == "Alpha. Omega.X")
    #expect(store.state.selection == caret(14))
}

@MainActor
@Test func aSelectionCollapsesToItsEndWhenADictationStarts() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Alpha. Omega.", selection: TextRange(location: 0, length: 6)))
    let first = try beginDictation(store)
    #expect(store.state.draft == "Alpha. Omega.")
    #expect(store.state.selection == caret(6))
    dictate(store, first, "one")
    #expect(store.state.selection == caret(10))
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: first, remainingText: ""))
    let second = try beginDictation(store)
    dictate(store, second, "two")
    #expect(store.state.draft == "Alpha. one two Omega.")
}

private struct PlaceRandom {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }

    mutating func bound(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        return Int(next() % UInt64(count))
    }
}

private struct PlaceModel {
    var text: String
    var place: Int

    mutating func dictate(_ word: String) {
        let result = TextEditing.insertDictation(word, into: text, cursor: place)
        text = result.text
        place = result.cursor
    }

    mutating func edit(_ newText: String, replacing range: NSRange, with insertedLength: Int) {
        guard newText != text else { return }
        text = newText
        if place >= range.location {
            place = max(place - range.length, range.location) + insertedLength
        }
    }
}

@MainActor
@Test func thousandRandomDictationsKeepSegmentsAtTheirPlace() throws {
    let bases = ["", "Alpha. Omega.", "a😀b", "Base Tail", "one two three"]
    let tokens = ["A", "é", "😀", "e\u{0301}", "🇺🇸", "👨‍👩‍👧‍👦", "word", " ", "x y"]
    let words = ["alpha", "beta", "ñ", "😀", "e\u{0301}", "done."]
    var random = PlaceRandom(seed: 0xD1C7_A7E4_0006)
    for run in 0..<1_000 {
        let base = bases[random.bound(bases.count)]
        let store = InteractionStore()
        let points = boundaries(base)
        let start = points[random.bound(points.count)]
        store.apply(.changeDraft(text: base, selection: TextRange(location: start, length: 0)))
        let taskID = try beginDictation(store)
        var model = PlaceModel(text: base, place: start)
        var history: [String] = []
        for step in 0..<20 {
            switch random.bound(100) {
            case 0..<45:
                let word = words[random.bound(words.count)]
                dictate(store, taskID, word)
                model.dictate(word)
                history.append("dictate \(word.debugDescription)")
            case 45..<70:
                let currentPoints = boundaries(model.text)
                let location = currentPoints[random.bound(currentPoints.count)]
                let end = location + random.bound(model.text.utf16.count - location + 1)
                store.apply(.selectDraft(TextRange(location: location, length: end - location)))
                history.append("select \(location) \(end - location)")
            default:
                let currentPoints = boundaries(model.text)
                let startIndex = random.bound(currentPoints.count)
                let endIndex = startIndex + random.bound(currentPoints.count - startIndex)
                let range = NSRange(
                    location: currentPoints[startIndex],
                    length: currentPoints[endIndex] - currentPoints[startIndex]
                )
                let token = tokens[random.bound(tokens.count)]
                let newText = (model.text as NSString).replacingCharacters(in: range, with: token)
                let cursor = min(range.location + token.utf16.count, newText.utf16.count)
                store.apply(.selectDraft(TextRange(location: range.location, length: range.length)))
                edit(store, to: newText, cursor: cursor)
                model.edit(newText, replacing: range, with: token.utf16.count)
                history.append("edit \(token.debugDescription) at \(range.location) \(range.length)")
            }
            let context = history.suffix(6).joined(separator: " | ")
            #expect(store.state.draft == model.text, "run \(run) step \(step): \(context)")
            #expect(store.state.isConsistent, "run \(run) step \(step): \(context)")
            if store.state.draft != model.text {
                return
            }
        }
    }
}
