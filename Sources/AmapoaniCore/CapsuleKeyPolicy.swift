import Foundation

public enum CapsuleToggleKey: String, CaseIterable, Sendable {
    case dictate
    case read
    case toggleDraft
    case escape

    public init?(command: CapsuleCommand) {
        switch command {
        case .dictate: self = .dictate
        case .read: self = .read
        case .toggleDraft: self = .toggleDraft
        case .editDraft, .copyDraft, .clearDraft: return nil
        }
    }
}

public enum CapsuleKeyActivity: String, CaseIterable, Sendable {
    case idle
    case starting
    case recording
    case finishing
    case reading
    case failed

    public init(_ state: CapsuleViewState) {
        switch state.state {
        case .compactDictation, .expandedDictation:
            switch state.phase {
            case .finishing, .delivering: self = .finishing
            case .failed: self = .failed
            default: self = .recording
            }
        case .compactPlayback:
            self = .reading
        case .idle:
            self = .idle
        case .expandedText:
            self = state.phase == .idle ? .idle : .reading
        }
    }

    public var ownsEscapeEverywhere: Bool {
        switch self {
        case .starting, .recording, .reading: true
        case .idle, .finishing, .failed: false
        }
    }
}

public enum CapsuleKeyDecision: Equatable, Sendable {
    case perform(CapsuleAction)
    case ignore(reason: String)

    public var action: CapsuleAction? {
        if case .perform(let action) = self { return action }
        return nil
    }
}

public enum CapsuleKeyPolicy {
    public static func decide(
        _ key: CapsuleToggleKey,
        activity: CapsuleKeyActivity,
        capsuleHasKeyboard: Bool
    ) -> CapsuleKeyDecision {
        switch (key, activity) {
        case (.toggleDraft, _):
            return .perform(.toggleDraft)
        case (.dictate, .idle):
            return .perform(.startDictation)
        case (.dictate, .reading):
            return .perform(.stopReadingAndStartDictation)
        case (.read, .idle):
            return .perform(.readAloud)
        case (.read, .reading):
            return .perform(.stopPlayback)
        case (.escape, .reading):
            return .perform(.cancelSpeechTask)
        case (.dictate, .starting), (.escape, .starting):
            return .perform(.cancelDictation)
        case (.dictate, .recording), (.escape, .recording):
            return .perform(.finishDictation)
        case (.dictate, .finishing), (.read, .finishing):
            return .ignore(reason: "text is being prepared or inserted")
        case (.read, .starting), (.read, .recording):
            return .ignore(reason: "recording")
        case (.dictate, .failed), (.read, .failed):
            return .ignore(reason: "a failed recording is kept")
        case (.escape, .idle), (.escape, .finishing), (.escape, .failed):
            return capsuleHasKeyboard
                ? .perform(.hide)
                : .ignore(reason: "the capsule does not have the keyboard")
        }
    }
}
