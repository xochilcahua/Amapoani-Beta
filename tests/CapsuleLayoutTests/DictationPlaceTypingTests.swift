import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

@MainActor
private struct LiveEditor {
    let view = Fixtures.view()
    let store = InteractionStore()
    let taskID: SpeechTaskID

    var editor: CapsuleTextView { view.editor }

    init(text: String, place: Int) throws {
        store.apply(.show(now: 0))
        store.apply(.changeDraft(text: text, selection: TextRange(location: place, length: 0)))
        store.apply(.startDictation(expanded: true, destination: .none))
        taskID = try #require(store.state.activeTaskID)
        let store = store
        let view = view
        store.addObserver { [weak view] state in view?.update(state.viewState) }
        view.onAction = { action in
            switch action {
            case .changeDraft(let text, let selection):
                store.apply(.changeDraft(text: text, selection: selection))
            case .selectDraft(let selection):
                store.apply(.selectDraft(selection))
            case .undoDraft:
                store.apply(.undoDraft)
            default:
                return
            }
        }
        view.update(store.state.viewState)
    }

    func click(_ location: Int) {
        editor.setSelectedRange(NSRange(location: location, length: 0))
    }

    func type(_ text: String) {
        for character in text {
            editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    func compose(_ text: String) {
        editor.setMarkedText(
            text,
            selectedRange: NSRange(location: text.utf16.count, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
    }

    func dictate(_ text: String) {
        store.apply(.dictationSegment(taskID: taskID, text: text))
    }

    func expect(_ text: String, cursor: Int, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(store.state.draft == text, sourceLocation: sourceLocation)
        #expect(editor.string == text, sourceLocation: sourceLocation)
        #expect(store.state.selection == TextRange(location: cursor, length: 0), sourceLocation: sourceLocation)
        #expect(editor.selectedRange() == NSRange(location: cursor, length: 0), sourceLocation: sourceLocation)
        #expect(!editor.hasMarkedText(), sourceLocation: sourceLocation)
    }
}

@MainActor
@Test func charactersTypedAtThePlaceStayBeforeTheNextDictatedWords() throws {
    let live = try LiveEditor(text: "Base Tail", place: 4)
    live.dictate("one")
    live.click(0)
    live.type("A")
    live.click(9)
    live.type(" and")
    #expect(live.store.state.draft == "ABase one and Tail")
    live.dictate("two")
    live.expect("ABase one and two Tail", cursor: 17)
}

@MainActor
@Test func wordsArrivingBeforeTheTypedWordDoNotDisturbIt() throws {
    let live = try LiveEditor(text: "Base Tail ", place: 4)
    live.click(10)
    live.type("corr")
    live.dictate("one")
    live.expect("Base one Tail corr", cursor: 18)
    live.type("ect")
    live.expect("Base one Tail correct", cursor: 21)
    live.editor.deleteBackward(nil)
    live.expect("Base one Tail correc", cursor: 20)
}

@MainActor
@Test func wordsArrivingAfterTheTypedWordDoNotDisturbIt() throws {
    let live = try LiveEditor(text: "Base Tail", place: 9)
    live.click(4)
    live.type("corr")
    live.dictate("one")
    live.type("ect")
    live.expect("Basecorrect Tail one", cursor: 11)
}

@MainActor
@Test func selectionInTheEditorStaysOnItsTextWhenWordsArrive() throws {
    let live = try LiveEditor(text: "Base Tail", place: 4)
    live.editor.setSelectedRange(NSRange(location: 5, length: 4))
    live.dictate("one")
    #expect(live.editor.selectedRange() == NSRange(location: 9, length: 4))
    live.type("X")
    live.expect("Base one X", cursor: 10)
}

@MainActor
@Test(arguments: [true, false])
func wordsArrivingDuringAnAccentWaitUntilItIsCommitted(placeIsBefore: Bool) throws {
    let live = try LiveEditor(text: "Base Tail", place: placeIsBefore ? 4 : 9)
    live.click(placeIsBefore ? 9 : 4)
    live.type("caf")
    live.compose("´")
    let composing = live.editor.string
    live.dictate("one")
    live.dictate("two")
    #expect(live.editor.hasMarkedText())
    #expect(live.editor.string == composing)
    live.type("é")
    if placeIsBefore {
        live.expect("Base one two Tailcafé", cursor: 21)
        live.type("s")
        live.expect("Base one two Tailcafés", cursor: 22)
    } else {
        live.expect("Basecafé Tail one two", cursor: 8)
        live.type("s")
        live.expect("Basecafés Tail one two", cursor: 9)
    }
    live.dictate("three")
    #expect(live.store.state.draft.contains("one two three"))
    #expect(live.editor.string == live.store.state.draft)
}

@MainActor
@Test func wordsArrivingDuringAnAccentAtThePlaceKeepBoth() throws {
    let live = try LiveEditor(text: "", place: 0)
    live.type("caf")
    live.compose("´")
    live.dictate("one")
    live.type("é")
    live.expect("café one", cursor: 8)
}

@MainActor
@Test func aChangedAndAnAbandonedCompositionKeepArrivingWords() async throws {
    let live = try LiveEditor(text: "Base Tail", place: 4)
    live.click(9)
    live.compose("´")
    live.dictate("one")
    live.compose("´´")
    live.dictate("two")
    #expect(live.editor.hasMarkedText())
    live.editor.unmarkText()
    await Task.yield()
    try await Task.sleep(for: .milliseconds(20))
    live.expect("Base one two Tail´´", cursor: 19)
}

@MainActor
@Test func stoppingDuringAnAccentKeepsTheAccentAndTheFinalWords() throws {
    let live = try LiveEditor(text: "Base Tail", place: 4)
    live.click(9)
    live.compose("´")
    live.store.apply(.finishDictation)
    live.store.apply(.dictationFinished(taskID: live.taskID, remainingText: "one"))
    #expect(live.editor.hasMarkedText())
    live.type("é")
    live.expect("Base one Tailé", cursor: 14)
}

@MainActor
@Test func arrivingWordsKeepTheScrollPositionWhileTypingElsewhere() throws {
    let lines = (0..<60).map { "Line \($0)" }.joined(separator: "\n")
    let live = try LiveEditor(text: lines, place: lines.utf16.count)
    live.click(6)
    let clip = live.view.editorScrollView.contentView
    clip.scroll(to: NSPoint(x: 0, y: 30))
    live.type("X")
    let origin = clip.bounds.origin.y
    live.dictate("one")
    #expect(clip.bounds.origin.y == origin)
    #expect(live.editor.selectedRange() == NSRange(location: 7, length: 0))
}

@MainActor
@Test func aSelectionInTheEditorCollapsesWhenADictationStarts() throws {
    let live = try LiveEditor(text: "Base Tail", place: 9)
    live.store.apply(.finishDictation)
    live.store.apply(.dictationFinished(taskID: live.taskID, remainingText: ""))
    live.type("s")
    live.editor.setSelectedRange(NSRange(location: 0, length: 4))
    live.store.apply(.startDictation(expanded: true, destination: .none))
    live.expect("Base Tails", cursor: 4)
    live.type("X")
    live.expect("BaseX Tails", cursor: 5)
}
