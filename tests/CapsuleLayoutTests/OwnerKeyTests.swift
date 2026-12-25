import AmapoaniCore
import AmapoaniUI
import Foundation
import Testing

private let idleState = CapsuleViewState(
    state: .idle, phase: .idle, isVisible: true,
    enabledControls: [.microphone, .paste, .speaker]
)
private let compactDictationState = CapsuleViewState(
    state: .compactDictation, phase: .recording, isVisible: true,
    enabledControls: [.playPause, .stop, .cancel, .expandCollapse]
)
private let compactPlaybackState = CapsuleViewState(
    state: .compactPlayback, phase: .playing, isVisible: true,
    totalMilliseconds: 20_000,
    enabledControls: [.playPause, .stop, .expandCollapse, .seek]
)
private let expandedDraftState = CapsuleViewState(
    state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true,
    text: "Hello", cursor: 5,
    enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
)

private func pasteAction(_ key: String, modifiers: CapsuleModifiers, state: CapsuleViewState, shortcuts: CapsuleShortcuts) -> CapsuleAction? {
    CapsuleKeyRouter.action(for: CapsuleKeyInput(key: key, modifiers: modifiers), state: state, shortcuts: shortcuts)
}

@MainActor
@Test func commandAndControlVPasteInEveryStateThatTakesTheKeyboard() {
    let isolated = IsolatedDefaults()
    let shortcuts = isolated.shortcuts
    let cases: [(CapsuleViewState, CapsuleAction, CapsuleAction)] = [
        (idleState, .passCommandKeyToFront(key: "v", modifiers: .command), .pasteDraft),
        (compactDictationState, .passCommandKeyToFront(key: "v", modifiers: .command), .pasteAtCursor),
        (compactPlaybackState, .passCommandKeyToFront(key: "v", modifiers: .command), .pasteDraft),
        (expandedDraftState, .pasteAtCursor, .pasteAtCursor),
    ]
    for (state, expectedCommand, expectedControl) in cases {
        #expect(pasteAction("v", modifiers: .command, state: state, shortcuts: shortcuts) == expectedCommand)
        #expect(pasteAction("v", modifiers: .control, state: state, shortcuts: shortcuts) == expectedControl)
    }
}

@MainActor
@Test func actionLettersFollowTheSharedShortcutModifier() {
    let optionDefaults = IsolatedDefaults()
    optionDefaults.defaults.set(CapsuleModifier.option.rawValue, forKey: CapsuleShortcuts.modifierKey)
    let optionShortcuts = optionDefaults.shortcuts
    #expect(optionShortcuts.modifier == .option)
    #expect(pasteAction("d", modifiers: .option, state: idleState, shortcuts: optionShortcuts) == .startDictation)
    #expect(pasteAction("s", modifiers: .option, state: idleState, shortcuts: optionShortcuts) == .readAloud)
    #expect(pasteAction("d", modifiers: .control, state: idleState, shortcuts: optionShortcuts) == nil)
    #expect(pasteAction("s", modifiers: .control, state: idleState, shortcuts: optionShortcuts) == nil)

    let controlDefaults = IsolatedDefaults()
    let controlShortcuts = controlDefaults.shortcuts
    #expect(controlShortcuts.modifier == .control)
    #expect(pasteAction("d", modifiers: .control, state: idleState, shortcuts: controlShortcuts) == .startDictation)
    #expect(pasteAction("d", modifiers: .option, state: idleState, shortcuts: controlShortcuts) == nil)
    #expect(pasteAction("s", modifiers: .option, state: idleState, shortcuts: controlShortcuts) == nil)
}

@MainActor
@Test func controlVInTheTextBoxPastesWithoutStealingPlainTyping() {
    let isolated = IsolatedDefaults()
    let shortcuts = isolated.shortcuts
    let editing = CapsuleKeyInput(key: "v", modifiers: .control, isEditingText: true)
    #expect(CapsuleKeyRouter.action(for: editing, state: expandedDraftState, shortcuts: shortcuts) == .pasteAtCursor)
    let plain = CapsuleKeyInput(key: "v", modifiers: [], isEditingText: true)
    #expect(CapsuleKeyRouter.action(for: plain, state: expandedDraftState, shortcuts: shortcuts) == nil)
    let plainLetter = CapsuleKeyInput(key: "a", modifiers: [], isEditingText: true)
    #expect(CapsuleKeyRouter.action(for: plainLetter, state: expandedDraftState, shortcuts: shortcuts) == nil)
    let command = CapsuleKeyInput(key: "v", modifiers: .command, isEditingText: true)
    #expect(CapsuleKeyRouter.action(for: command, state: expandedDraftState, shortcuts: shortcuts) == .pasteAtCursor)
}
