import Foundation
import AmapoaniCore

public struct CapsuleKeyRoute: Equatable, Sendable {
    public let key: String
    public let modifiers: CapsuleModifiers
    public let display: String

    public init(key: String, modifiers: CapsuleModifiers = [], display: String) {
        self.key = key
        self.modifiers = modifiers
        self.display = display
    }
}

public struct CapsuleKeyInput: Equatable, Sendable {
    public let key: String
    public let keyCode: UInt16
    public let modifiers: CapsuleModifiers
    public let isRepeat: Bool
    public let isComposing: Bool
    public let isEditingText: Bool

    public init(key: String, keyCode: UInt16 = 0, modifiers: CapsuleModifiers = [], isRepeat: Bool = false, isComposing: Bool = false, isEditingText: Bool = false) {
        self.key = key
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isRepeat = isRepeat
        self.isComposing = isComposing
        self.isEditingText = isEditingText
    }
}

public enum CapsuleKeyRouter {
    public static func route(for control: CapsuleControl, shortcuts: CapsuleShortcuts = CapsuleShortcuts()) -> CapsuleKeyRoute {
        switch control {
        case .microphone:
            return commandRoute(.dictate, shortcuts: shortcuts)
        case .paste:
            return CapsuleKeyRoute(key: "v", modifiers: .control, display: "⌃V")
        case .speaker:
            return commandRoute(.read, shortcuts: shortcuts)
        case .playPause:
            return CapsuleKeyRoute(key: " ", modifiers: [], display: "Space")
        case .stop:
            return CapsuleKeyRoute(key: "\r", modifiers: [], display: "↩ Stop")
        case .expandCollapse:
            return commandRoute(.toggleDraft, shortcuts: shortcuts)
        case .copy:
            return commandRoute(.copyDraft, shortcuts: shortcuts)
        case .clear:
            return commandRoute(.clearDraft, shortcuts: shortcuts)
        case .textEditor:
            return commandRoute(.editDraft, shortcuts: shortcuts)
        case .seek:
            return CapsuleKeyRoute(key: "left", modifiers: [], display: "←/→")
        case .retry:
            return CapsuleKeyRoute(key: "\r", modifiers: [], display: "↩ Retry")
        case .discard:
            return CapsuleKeyRoute(key: "discard", modifiers: [], display: "Discard")
        case .cancel:
            return CapsuleKeyRoute(key: "\u{1b}", modifiers: [], display: "⎋ Stop")
        }
    }

    public static func toggleKey(
        for input: CapsuleKeyInput,
        shortcuts: CapsuleShortcuts = CapsuleShortcuts()
    ) -> CapsuleToggleKey? {
        if input.key == "\u{1b}", input.modifiers.isEmpty { return .escape }
        let event = CapsuleShortcutEvent(key: input.key, modifiers: input.modifiers, isRepeat: input.isRepeat)
        return shortcuts.command(for: event).flatMap(CapsuleToggleKey.init(command:))
    }

    private static func commandRoute(_ command: CapsuleCommand, shortcuts: CapsuleShortcuts) -> CapsuleKeyRoute {
        CapsuleKeyRoute(
            key: shortcuts.key(for: command),
            modifiers: shortcuts.modifier.flag,
            display: shortcuts.hint(for: command)
        )
    }

    public static func action(for input: CapsuleKeyInput, state: CapsuleViewState, shortcuts: CapsuleShortcuts = CapsuleShortcuts()) -> CapsuleAction? {
        guard !input.isComposing else { return nil }
        let key = input.key.lowercased()
        let isSeekKey = key == "left" || key == "right"
        if input.isRepeat && !isSeekKey {
            return nil
        }

        if isCompact(state), input.modifiers.contains(.command) {
            return .passCommandKeyToFront(
                key: key,
                keyCode: input.keyCode,
                modifiers: input.modifiers
            )
        }

        if let toggle = toggleKey(for: input, shortcuts: shortcuts) {
            return CapsuleKeyPolicy.decide(
                toggle,
                activity: CapsuleKeyActivity(state),
                capsuleHasKeyboard: state.isVisible
            ).action
        }

        if key == "left" || key == "right" {
            guard !input.isEditingText, input.modifiers.isEmpty, state.isEnabled(.seek), state.totalMilliseconds > 0 else { return nil }
            let current = min(state.elapsedMilliseconds, state.totalMilliseconds)
            let target: UInt64
            if key == "left" {
                target = current > 5_000 ? current - 5_000 : 0
            } else {
                target = current >= state.totalMilliseconds - min(5_000, state.totalMilliseconds)
                    ? state.totalMilliseconds
                    : current + 5_000
            }
            return .seek(toMilliseconds: target)
        }

        if input.modifiers == .command,
           state.state == .expandedText,
           state.expandedTextMode == .followAlong {
            return key == "c" ? copyAction(for: state) : nil
        }

        let shortcutEvent = CapsuleShortcutEvent(key: key, modifiers: input.modifiers, isRepeat: input.isRepeat)
        if let command = shortcuts.command(for: shortcutEvent) {
            return action(for: command, state: state)
        }

        if input.modifiers == [.control, .shift], key == "z" {
            if CapsuleFocusPolicy.textEditorIsEditable(state) { return .redoDraft }
            if isCompact(state), state.canRedo { return .redoDraft }
            return nil
        }
        if input.modifiers == .control, key == "z" {
            if CapsuleFocusPolicy.textEditorIsEditable(state) { return .undoDraft }
            if isCompact(state), state.canUndo { return .undoDraft }
            return nil
        }
        if input.modifiers == [.command, .shift], key == "z" {
            if CapsuleFocusPolicy.textEditorIsEditable(state) { return .redoDraft }
            return nil
        }
        if input.modifiers == .control, key == "v" {
            return pasteAction(for: state)
        }
        if input.modifiers == .command {
            switch key {
            case "z":
                if CapsuleFocusPolicy.textEditorIsEditable(state) { return .undoDraft }
                return nil
            case "c":
                guard !input.isEditingText else { return nil }
                return copyAction(for: state)
            case "v":
                return pasteAction(for: state)
            default:
                return nil
            }
        }
        guard input.modifiers.isEmpty else { return nil }
        if input.isEditingText, key == "\r" || key == " " || key == "left" || key == "right" {
            return nil
        }
        switch key {
        case "\r":
            if state.phase == .failed, state.isEnabled(.retry) {
                return .retryDictation
            }
            if state.state == .compactDictation || state.state == .expandedDictation, state.isEnabled(.stop) {
                return .finishDictation
            }
            if state.state == .compactPlayback || state.state == .expandedText, state.isEnabled(.stop) {
                switch state.phase {
                case .loading, .playing, .paused:
                    return .stopPlayback
                default:
                    break
                }
            }
            return nil
        case " ":
            guard state.isEnabled(.playPause) else { return nil }
            if state.state == .compactDictation || state.state == .expandedDictation {
                return .toggleDictationPause
            }
            if state.state == .compactPlayback || state.state == .expandedText {
                return state.phase == .idle ? .readAloud : .togglePlayback
            }
            return nil
        default:
            return nil
        }
    }

    private static func isCompact(_ state: CapsuleViewState) -> Bool {
        state.state == .idle || state.state == .compactDictation || state.state == .compactPlayback
    }

    private static func copyAction(for state: CapsuleViewState) -> CapsuleAction? {
        if isCompact(state) {
            return state.text.isEmpty ? nil : .copyDraft
        }
        return state.isEnabled(.copy) ? .copyDraft : nil
    }

    private static func pasteAction(for state: CapsuleViewState) -> CapsuleAction? {
        guard let mode = CapsulePasteRouting.mode(for: state) else { return nil }
        let action: CapsuleAction = mode == .replaceDraft ? .pasteDraft : .pasteAtCursor
        if state.state == .idle {
            return state.isEnabled(.paste) ? action : nil
        }
        if state.state == .expandedText || state.state == .expandedDictation {
            guard state.isEnabled(.textEditor), CapsuleFocusPolicy.textEditorIsEditable(state) else { return nil }
            return action
        }
        return action
    }

    private static func action(for command: CapsuleCommand, state: CapsuleViewState) -> CapsuleAction? {
        switch command {
        case .read, .dictate, .toggleDraft:
            return nil
        case .editDraft:
            guard state.state == .idle || state.state == .expandedText || state.state == .compactPlayback else { return nil }
            return .editDraft
        case .copyDraft:
            return copyAction(for: state)
        case .clearDraft:
            if state.state == .compactDictation || state.state == .expandedDictation {
                return nil
            }
            if isCompact(state) {
                return state.text.isEmpty ? nil : .clearDraft
            }
            return state.isEnabled(.clear) ? .clearDraft : nil
        }
    }
}
