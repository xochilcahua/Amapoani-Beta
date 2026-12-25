import Foundation
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop

@MainActor
public protocol ReadingClock: AnyObject {
    var nowMilliseconds: UInt64 { get }
    func sleep(milliseconds: UInt64) async
}

@MainActor
public final class SystemReadingClock: ReadingClock {
    public init() {}

    public var nowMilliseconds: UInt64 {
        DispatchTime.now().uptimeNanoseconds / 1_000_000
    }

    public func sleep(milliseconds: UInt64) async {
        guard milliseconds > 0 else { return }
        try? await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }
}

public struct ReadingSettings: Equatable, Sendable {
    public var skippedCharacters: String
    public var skippedTerms: String
    public var pauses: ReadingPauseStyle
    public var englishVoice: ReadingVoice
    public var spanishVoice: ReadingVoice
    public var readingMinutes: Int
    public var speedPercent: Int
    public var language: CoreSpeechLanguage

    public init(
        skippedCharacters: String = "",
        skippedTerms: String = "",
        pauses: ReadingPauseStyle = .natural,
        englishVoice: ReadingVoice = .heart,
        spanishVoice: ReadingVoice = .alex,
        readingMinutes: Int = 30,
        speedPercent: Int = 100,
        language: CoreSpeechLanguage = .automatic
    ) {
        self.skippedCharacters = skippedCharacters
        self.skippedTerms = skippedTerms
        self.pauses = pauses
        self.englishVoice = englishVoice
        self.spanishVoice = spanishVoice
        self.readingMinutes = readingMinutes
        self.speedPercent = speedPercent
        self.language = language
    }

    public var filter: ReadingFilter {
        ReadingFilter(characters: skippedCharacters, terms: skippedTerms)
    }

    public func voice(for language: CoreSpeechLanguage) -> ReadingVoice {
        language == .spanish ? spanishVoice : englishVoice
    }

    @MainActor
    public static func load(from defaults: UserDefaults = .standard) -> ReadingSettings {
        let preferences = Preferences(defaults: defaults)
        let rules = ReadingFilter.settings(in: defaults)
        return ReadingSettings(
            skippedCharacters: rules.characters,
            skippedTerms: rules.terms,
            pauses: preferences.readingPauses,
            englishVoice: preferences.readingVoice,
            spanishVoice: preferences.spanishReadingVoice,
            readingMinutes: preferences.readingMinutes,
            speedPercent: preferences.readingSpeedPercent,
            language: preferences.speechLanguage
        )
    }
}

public typealias CoreSpeechLanguage = AmapoaniCore.SpeechLanguage
public typealias EngineSpeechLanguage = AmapoaniSpeech.SpeechLanguage

@MainActor
public protocol ReadingSoundPlaying: AnyObject {
    func playNothingToReadSound()
}

public enum ReadingPreparation: Equatable, Sendable {
    case ready(ReadingRequest)
    case message(String)
}

public enum ReadingMessages {
    public static let nothingSelected = "Select text or type a draft."
    public static let permissionRequired = "Allow Amapoani in Privacy & Security to read selected text."
    public static let nothingAfterFilter = "There’s no text to read after applying your skip list."
    public static let germanUnavailable = "German reading is not available yet."

    public static func languageUnavailable(_ code: String) -> String {
        if code == "de" { return germanUnavailable }
        return "\(code) reading is not available yet."
    }
}

@MainActor
public protocol ReadingPlayback: AnyObject {
    var onEnd: (() -> Void)? { get set }
    var onError: ((AudioError) -> Void)? { get set }
    var duration: Double { get }
    var position: Double { get }
    var speed: Float { get set }
    var isFinishedAppending: Bool { get }
    var isPlaying: Bool { get }
    func append(_ chunk: SpeechAudioChunk) throws
    func finish()
    func play() throws
    func pause()
    func seek(to time: Double, resume: Bool) throws
    func stop()
}

extension AudioPlayback: ReadingPlayback {}
