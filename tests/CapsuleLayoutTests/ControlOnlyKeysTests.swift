import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

private func compactState(
    _ state: CapsuleState,
    phase: CapsulePhase,
    text: String = "Draft",
    canUndo: Bool = true,
    canRedo: Bool = true
) -> CapsuleViewState {
    CapsuleViewState(
        state: state,
        phase: phase,
        isVisible: true,
        elapsedMilliseconds: 1_000,
        totalMilliseconds: state == .compactPlayback ? 10_000 : 0,
        text: text,
        enabledControls: [.microphone, .paste, .speaker, .playPause, .stop, .expandCollapse, .cancel],
        canUndo: canUndo,
        canRedo: canRedo
    )
}

private let idleState = compactState(.idle, phase: .idle)
private let dictationState = compactState(.compactDictation, phase: .recording)
private let playbackState = compactState(.compactPlayback, phase: .playing)

private func route(
    _ key: String,
    _ modifiers: CapsuleModifiers,
    _ state: CapsuleViewState,
    editing: Bool = false,
    repeating: Bool = false
) -> CapsuleAction? {
    CapsuleKeyRouter.action(
        for: CapsuleKeyInput(key: key, modifiers: modifiers, isRepeat: repeating, isEditingText: editing),
        state: state,
        shortcuts: IsolatedDefaults().shortcuts
    )
}

@MainActor
@Test func commandKeysInTheSmallCapsuleGoToTheAppInFront() {
    for state in [idleState, dictationState, playbackState] {
        for key in ["a", "c", "v", "x", "z", "s", "d", "k", "t", "e"] {
            #expect(route(key, .command, state) == .passCommandKeyToFront(key: key, modifiers: .command))
        }
        #expect(route("z", [.command, .shift], state) == .passCommandKeyToFront(key: "z", modifiers: [.command, .shift]))
        #expect(route("v", .command, state, repeating: true) == nil)
    }
}

@MainActor
@Test func followAlongTakesOnlyCommandC() {
    let followAlong = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .followAlong,
        isVisible: true,
        text: "Read along",
        enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy]
    )
    #expect(route("c", .command, followAlong) == .copyDraft)
    #expect(route("z", .command, followAlong) == nil)
    #expect(route("v", .command, followAlong) == nil)
}

@MainActor
@Test func controlKeysKeepWorkingInTheSmallCapsule() {
    #expect(route("s", .control, idleState) == .readAloud)
    #expect(route("d", .control, idleState) == .startDictation)
    #expect(route("e", .control, idleState) == .editDraft)
    #expect(route("c", .control, idleState) == .copyDraft)
    #expect(route("k", .control, idleState) == .clearDraft)
    #expect(route("t", .control, idleState) == .toggleDraft)
    #expect(route("v", .control, idleState) == .pasteDraft)

    #expect(route(" ", [], playbackState) == .togglePlayback)
    #expect(route("\r", [], playbackState) == .stopPlayback)
    #expect(route("\u{1b}", [], playbackState) == .cancelSpeechTask)
    #expect(route("v", .control, playbackState) == .pasteDraft)

    #expect(route(" ", [], dictationState) == .toggleDictationPause)
    #expect(route("\r", [], dictationState) == .finishDictation)
    #expect(route("\u{1b}", [], dictationState) == .finishDictation)
    #expect(route("v", .control, dictationState) == .pasteAtCursor)
}

@MainActor
@Test func undoAndRedoInTheSmallCapsuleAreControlZAndControlShiftZ() {
    for state in [idleState, playbackState, dictationState] {
        #expect(route("z", .control, state) == .undoDraft)
        #expect(route("z", [.control, .shift], state) == .redoDraft)
        #expect(route("z", .command, state) == .passCommandKeyToFront(key: "z", modifiers: .command))
    }
}

@MainActor
@Test func textBoxKeepsMacEditingKeys() {
    let editing = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: "Hello",
        cursor: 5,
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor],
        canUndo: true,
        canRedo: true
    )
    #expect(route("c", .command, editing, editing: true) == nil)
    #expect(route("x", .command, editing, editing: true) == nil)
    #expect(route("a", .command, editing, editing: true) == nil)
    #expect(route("v", .command, editing, editing: true) == .pasteAtCursor)
    #expect(route("z", .command, editing, editing: true) == .undoDraft)
    #expect(route("z", [.command, .shift], editing, editing: true) == .redoDraft)
    #expect(route("v", .control, editing, editing: true) == .pasteAtCursor)
    #expect(route("z", .control, editing, editing: true) == .undoDraft)
}

@MainActor
@Test func pasteButtonAndControlVAgree() throws {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = { log.record($0) }
    view.shortcuts = IsolatedDefaults().shortcuts
    let state = compactState(.idle, phase: .idle)
    view.update(state)
    let mode = try #require(CapsulePasteRouting.mode(for: state))
    let expected: CapsuleAction = mode == .replaceDraft ? .pasteDraft : .pasteAtCursor
    view.buttons[.paste]?.performPress()
    #expect(log.last == expected)
    #expect(route("v", .control, state) == expected)
}

@MainActor
@Test func textBoxPasteAndControlVAgree() throws {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = { log.record($0) }
    view.shortcuts = IsolatedDefaults().shortcuts
    let state = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: "Hello",
        cursor: 5,
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    )
    view.update(state)
    let mode = try #require(CapsulePasteRouting.mode(for: state))
    let expected: CapsuleAction = mode == .replaceDraft ? .pasteDraft : .pasteAtCursor
    view.editor.onPasteAction?()
    #expect(log.last == expected)
    #expect(route("v", .control, state, editing: true) == expected)
}
