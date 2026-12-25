import Foundation
import Testing
import AmapoaniCore

private func compactState(_ state: CapsuleState, phase: CapsulePhase) -> CapsuleViewState {
    CapsuleViewState(
        state: state,
        phase: phase,
        isVisible: true,
        enabledControls: [.microphone, .paste, .speaker, .playPause, .stop, .expandCollapse]
    )
}

@Test func pasteModeReplacesOnlyInTheSmallCapsuleWithoutDictation() {
    #expect(CapsulePasteRouting.mode(for: compactState(.idle, phase: .idle)) == .replaceDraft)
    #expect(CapsulePasteRouting.mode(for: compactState(.compactPlayback, phase: .playing)) == .replaceDraft)
    #expect(CapsulePasteRouting.mode(for: compactState(.compactDictation, phase: .recording)) == .insertAtCursor)
    #expect(CapsulePasteRouting.mode(for: CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        enabledControls: [.textEditor]
    )) == .insertAtCursor)
    #expect(CapsulePasteRouting.mode(for: CapsuleViewState(
        state: .expandedDictation,
        phase: .recording,
        isVisible: true,
        enabledControls: [.textEditor]
    )) == .insertAtCursor)
}

@MainActor
@Test func replacePasteSwapsTheWholeDraftAndOneUndoRestoresIt() {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Old draft", selection: TextRange(location: 4, length: 0)))
    store.apply(.pasteDraft(text: "New draft"))
    #expect(store.state.draft == "New draft")
    #expect(store.state.cursor == 9)
    store.apply(.undoDraft)
    #expect(store.state.draft == "Old draft")
}

@MainActor
@Test func insertPasteUsesTheCursorTheSelectionOrTheEnd() {
    let atCursor = InteractionStore()
    atCursor.apply(.changeDraft(text: "hello world", selection: TextRange(location: 5, length: 0)))
    atCursor.apply(.pasteAtCursor(text: " there"))
    #expect(atCursor.state.draft == "hello there world")

    let overSelection = InteractionStore()
    overSelection.apply(.changeDraft(text: "hello world", selection: TextRange(location: 6, length: 5)))
    overSelection.apply(.pasteAtCursor(text: "there"))
    #expect(overSelection.state.draft == "hello there")

    let atEnd = InteractionStore()
    atEnd.apply(.changeDraft(text: "hello", selection: TextRange(location: 5, length: 0)))
    atEnd.apply(.selectDraft(TextRange(location: 5, length: 0)))
    atEnd.apply(.pasteAtCursor(text: " world"))
    #expect(atEnd.state.draft == "hello world")

    for store in [atCursor, overSelection, atEnd] {
        store.apply(.undoDraft)
    }
    #expect(atCursor.state.draft == "hello world")
    #expect(overSelection.state.draft == "hello world")
    #expect(atEnd.state.draft == "hello")
}

@MainActor
@Test func pasteWhileDictatingInsertsAndKeepsEveryDictatedWord() throws {
    let store = InteractionStore()
    store.apply(.expand)
    let effects = store.apply(.startDictation(expanded: true, destination: .none))
    let start = try #require(effects.compactMap { effect -> DictationStart? in
        if case .startDictation(let value) = effect { return value }
        return nil
    }.first)
    store.apply(.dictationSegment(taskID: start.taskID, text: "alpha"))
    store.apply(.dictationSegment(taskID: start.taskID, text: "beta"))
    let mode = try #require(CapsulePasteRouting.mode(for: store.state.viewState))
    switch mode {
    case .replaceDraft:
        store.apply(.pasteDraft(text: "note"))
    case .insertAtCursor:
        store.apply(.pasteAtCursor(text: "note"))
    }
    #expect(store.state.draft.contains("alpha"))
    #expect(store.state.draft.contains("beta"))
    #expect(store.state.draft.contains("note"))
    store.apply(.undoDraft)
    #expect(store.state.draft.contains("alpha"))
    #expect(store.state.draft.contains("beta"))
    #expect(!store.state.draft.contains("note"))
}
