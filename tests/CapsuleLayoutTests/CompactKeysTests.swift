import AmapoaniCore
import AmapoaniUI
import Foundation
import Testing

private func compactState(
    _ state: CapsuleState,
    phase: CapsulePhase,
    text: String,
    canUndo: Bool = false,
    canRedo: Bool = false
) -> CapsuleViewState {
    let controls: Set<CapsuleControl>
    switch state {
    case .idle:
        controls = text.isEmpty ? [.microphone, .paste, .speaker] : [.microphone, .paste, .speaker, .copy, .clear]
    case .compactDictation:
        controls = text.isEmpty ? [.playPause, .stop, .cancel, .expandCollapse] : [.playPause, .stop, .cancel, .expandCollapse, .copy]
    case .compactPlayback:
        controls = text.isEmpty ? [.playPause, .stop, .expandCollapse, .seek] : [.playPause, .stop, .expandCollapse, .seek, .copy, .clear]
    case .expandedDictation, .expandedText:
        controls = [.expandCollapse]
    }
    return CapsuleViewState(
        state: state,
        phase: phase,
        isVisible: true,
        elapsedMilliseconds: 1_000,
        totalMilliseconds: state == .compactPlayback ? 10_000 : 0,
        text: text,
        enabledControls: controls,
        canUndo: canUndo,
        canRedo: canRedo
    )
}

@MainActor
@Test func compactStatesWithDraftRouteCopyClearUndoAndRedo() {
    let isolated = IsolatedDefaults()
    let shortcuts = isolated.shortcuts
    let idle = compactState(.idle, phase: .idle, text: "Draft", canUndo: true, canRedo: true)
    let playback = compactState(.compactPlayback, phase: .playing, text: "Draft", canUndo: true, canRedo: true)
    let dictation = compactState(.compactDictation, phase: .recording, text: "Draft", canUndo: true, canRedo: true)

    for state in [idle, playback, dictation] {
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "c", modifiers: .control), state: state, shortcuts: shortcuts) == .copyDraft)
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "c", modifiers: .command), state: state, shortcuts: shortcuts) == .passCommandKeyToFront(key: "c", modifiers: .command))
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "z", modifiers: .command), state: state, shortcuts: shortcuts) == .passCommandKeyToFront(key: "z", modifiers: .command))
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "z", modifiers: [.command, .shift]), state: state, shortcuts: shortcuts) == .passCommandKeyToFront(key: "z", modifiers: [.command, .shift]))
    }

    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "k", modifiers: .control), state: idle, shortcuts: shortcuts) == .clearDraft)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "k", modifiers: .control), state: playback, shortcuts: shortcuts) == .clearDraft)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "k", modifiers: .control), state: dictation, shortcuts: shortcuts) == nil)
}

@MainActor
@Test func compactStatesWithEmptyDraftDoNothing() {
    let isolated = IsolatedDefaults()
    let shortcuts = isolated.shortcuts
    let states = [
        compactState(.idle, phase: .idle, text: ""),
        compactState(.compactPlayback, phase: .playing, text: ""),
        compactState(.compactDictation, phase: .recording, text: ""),
    ]
    for state in states {
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "c", modifiers: .control), state: state, shortcuts: shortcuts) == nil)
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "c", modifiers: .command), state: state, shortcuts: shortcuts) == .passCommandKeyToFront(key: "c", modifiers: .command))
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "k", modifiers: .control), state: state, shortcuts: shortcuts) == nil)
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "z", modifiers: .command), state: state, shortcuts: shortcuts) == .passCommandKeyToFront(key: "z", modifiers: .command))
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "z", modifiers: [.command, .shift]), state: state, shortcuts: shortcuts) == .passCommandKeyToFront(key: "z", modifiers: [.command, .shift]))
    }
}

@MainActor
@Test func compactKeysFollowOptionSharedModifier() {
    let isolated = IsolatedDefaults()
    isolated.defaults.set(CapsuleModifier.option.rawValue, forKey: CapsuleShortcuts.modifierKey)
    let shortcuts = isolated.shortcuts
    let idle = compactState(.idle, phase: .idle, text: "Draft", canUndo: true, canRedo: true)
    let playback = compactState(.compactPlayback, phase: .playing, text: "Draft", canUndo: true, canRedo: true)
    let dictation = compactState(.compactDictation, phase: .recording, text: "Draft", canUndo: true, canRedo: true)

    for state in [idle, playback, dictation] {
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "c", modifiers: .option), state: state, shortcuts: shortcuts) == .copyDraft)
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "c", modifiers: .command), state: state, shortcuts: shortcuts) == .passCommandKeyToFront(key: "c", modifiers: .command))
        #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "c", modifiers: .control), state: state, shortcuts: shortcuts) == nil)
    }
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "k", modifiers: .option), state: idle, shortcuts: shortcuts) == .clearDraft)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "k", modifiers: .option), state: playback, shortcuts: shortcuts) == .clearDraft)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "k", modifiers: .option), state: dictation, shortcuts: shortcuts) == nil)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "k", modifiers: .control), state: idle, shortcuts: shortcuts) == nil)
}
