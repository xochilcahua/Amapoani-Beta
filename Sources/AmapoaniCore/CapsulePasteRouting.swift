import Foundation

public enum CapsulePasteMode: Equatable, Sendable {
    case replaceDraft
    case insertAtCursor
}

public enum CapsulePasteRouting {
    public static func mode(for state: CapsuleViewState) -> CapsulePasteMode? {
        switch state.state {
        case .idle, .compactPlayback:
            return .replaceDraft
        case .compactDictation, .expandedDictation, .expandedText:
            return .insertAtCursor
        }
    }
}
