import Foundation

public enum SpeechLanguage: UInt8, CaseIterable, Sendable, Codable {
    case automatic = 0
    case english = 1
    case spanish = 2

    public var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .english: return "English"
        case .spanish: return "Español"
        }
    }

    public var abbreviation: String {
        switch self {
        case .automatic: return "Auto"
        case .english: return "EN"
        case .spanish: return "ES"
        }
    }

    public var next: SpeechLanguage {
        switch self {
        case .automatic: return .english
        case .english: return .spanish
        case .spanish: return .automatic
        }
    }
}

public enum ReadingVoice: UInt8, CaseIterable, Hashable, Sendable, Codable {
    case heart = 3
    case bella = 2
    case michael = 16
    case emma = 21
    case dora = 28
    case alex = 29

    public var language: SpeechLanguage {
        self == .dora || self == .alex ? .spanish : .english
    }

    public var sample: String {
        language == .spanish
            ? "Cuando zarpa el último barco, el puerto se queda en silencio. ¿Alguien dejó la luz encendida?"
            : "When the last ferry pulls away, the harbor goes quiet. Did they leave the light on?"
    }

    public var filename: String {
        switch self {
        case .heart: return "af_heart"
        case .bella: return "af_bella"
        case .michael: return "am_michael"
        case .emma: return "bf_emma"
        case .dora: return "ef_dora"
        case .alex: return "em_alex"
        }
    }

    public var digest: String {
        switch self {
        case .heart: return "d583ccff3cdca2f7fae535cb998ac07e9fcb90f09737b9a41fa2734ec44a8f0b"
        case .bella: return "f69d836209b78eb8c66e75e3cda491e26ea838a3674257e9d4e5703cbaf55c8b"
        case .michael: return "1d1f21dd8da39c30705cd4c75d039d265e9bc4a2a93ed09bc9e1b1225eb95ba1"
        case .emma: return "669fe0647f9dd04fcab92f1439a40eeb4c8b4ab1f82e4996fe3d918ce4a63b73"
        case .dora: return "f66ec66bd295acb18372e37008533a9a3228483ccd294e7538d5d9294ac9a532"
        case .alex: return "27809e9eafdcbcfff90a3016c697568676531de2a2c39cee29c96c7bd6b83e95"
        }
    }

    public var label: String {
        switch self {
        case .heart: return "Heart (US English)"
        case .bella: return "Bella (US English)"
        case .michael: return "Michael (US English)"
        case .emma: return "Emma (UK English)"
        case .dora: return "Dora (Español)"
        case .alex: return "Alex (Español)"
        }
    }
}

public enum CapsulePosition: Int, CaseIterable, Sendable {
    case topLeft = 0
    case topCenter = 1
    case topRight = 2
    case bottomLeft = 3
    case bottomCenter = 4
    case bottomRight = 5

    public var label: String {
        switch self {
        case .topLeft: return "Top left"
        case .topCenter: return "Top center"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomCenter: return "Bottom center"
        case .bottomRight: return "Bottom right"
        }
    }
}

public enum CapsuleExpansion: Int, CaseIterable, Sendable {
    case automatic = 2
    case upward = 0
    case downward = 1
}

public enum AppearancePreference: Int, CaseIterable, Sendable {
    case system = 0
    case light = 1
    case dark = 2
}

public enum IconStyle: Int, CaseIterable, Sendable {
    case automatic = 0
    case rosa = 1
    case azul = 2
}

public enum ReadingPauseStyle: Int, CaseIterable, Sendable {
    case natural = 0
    case compressed = 1
}

public enum SummonShortcut: Int, CaseIterable, Sendable {
    case optionShiftSpace = 0
    case controlShiftSpace = 1
    case commandControlA = 2
}

public enum CapsuleCommand: String, CaseIterable, Sendable {
    case read
    case dictate
    case editDraft
    case copyDraft
    case clearDraft
    case toggleDraft

    public var label: String {
        switch self {
        case .read: return "Read Aloud or Stop"
        case .dictate: return "Start or Stop Dictation"
        case .editDraft: return "Edit Draft"
        case .copyDraft: return "Copy Draft"
        case .clearDraft: return "Clear Draft"
        case .toggleDraft: return "Expand or Collapse Draft"
        }
    }

    public var worksInEditor: Bool {
        self != .editDraft
    }

    public var defaultKey: String {
        switch self {
        case .read: return "s"
        case .dictate: return "d"
        case .editDraft: return "e"
        case .copyDraft: return "c"
        case .clearDraft: return "k"
        case .toggleDraft: return "t"
        }
    }
}

public enum CapsuleModifier: Int, CaseIterable, Sendable {
    case control = 0
    case option = 1

    public var title: String {
        self == .control ? "Control" : "Option"
    }

    public var symbol: String {
        self == .control ? "⌃" : "⌥"
    }
}

public struct CapsuleOrigin: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public enum Selection: Equatable, Sendable {
    case text(String)
    case unconfirmedPage(String)
    case empty
    case unavailable
    case permissionRequired
    case protectedField

    public var text: String? {
        switch self {
        case .text(let value), .unconfirmedPage(let value): return value
        case .empty, .unavailable, .permissionRequired, .protectedField: return nil
        }
    }
}

public enum DictationDestination: Equatable, Sendable {
    case none
    case draft
    case unavailable
    case verified(label: String)
    case unverified(label: String)

    public var isVerified: Bool {
        if case .verified = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .none: return ""
        case .draft: return "Into Draft"
        case .unavailable: return "Keep transcript in Amapoani"
        case .verified(let label), .unverified(let label): return label
        }
    }
}

public enum DeliveryOutcome: Equatable, Sendable {
    case confirmed
    case alreadyPresent
    case unavailable
    case uncertain
    case failed(message: String)
}
