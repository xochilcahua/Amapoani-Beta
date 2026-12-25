import Foundation
import AmapoaniCore

public enum CapsuleCommandKeyDecision: Equatable, Sendable {
    case intercept(CapsuleAction)
    case leaveForMenu
}

public enum CapsuleCommandKeyInterception {
    public static func decide(
        key: String,
        keyCode: UInt16,
        modifiers: CapsuleModifiers,
        state: CapsuleViewState,
        shortcuts: CapsuleShortcuts = CapsuleShortcuts()
    ) -> CapsuleCommandKeyDecision {
        guard modifiers.contains(.command) else { return .leaveForMenu }
        guard isCompact(state) else { return .leaveForMenu }
        if modifiers.contains(.control), key.lowercased() == "a" { return .leaveForMenu }
        guard let action = CapsuleKeyRouter.action(
            for: CapsuleKeyInput(key: key, keyCode: keyCode, modifiers: modifiers),
            state: state,
            shortcuts: shortcuts
        ) else {
            return .leaveForMenu
        }
        return .intercept(action)
    }

    private static func isCompact(_ state: CapsuleViewState) -> Bool {
        state.state == .idle || state.state == .compactDictation || state.state == .compactPlayback
    }
}
