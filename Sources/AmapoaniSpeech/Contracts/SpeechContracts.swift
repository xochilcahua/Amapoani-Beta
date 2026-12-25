import Foundation

public enum SpeechLanguage: String, Codable, Sendable, CaseIterable, Hashable {
    case english = "en"
    case spanish = "es"
    case german = "de"
}

public struct UTF16Range: Codable, Sendable, Equatable, Hashable {
    public var location: Int
    public var length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }

    public init(_ range: NSRange) {
        self.location = range.location
        self.length = range.length
    }

    public var upperBound: Int {
        location + length
    }

    public var nsRange: NSRange {
        NSRange(location: location, length: length)
    }

    public func isValid(in text: String) -> Bool {
        location >= 0 && length >= 0 && location <= text.utf16.count && upperBound <= text.utf16.count
    }

    public func substring(in text: String) -> String? {
        guard isValid(in: text) else { return nil }
        let ns = text as NSString
        return ns.substring(with: nsRange)
    }
}

public struct SpeechWord: Codable, Sendable, Equatable, Hashable {
    public var text: String
    public var range: UTF16Range
    public var startTime: Double
    public var endTime: Double

    public init(text: String, range: UTF16Range, startTime: Double, endTime: Double) {
        self.text = text
        self.range = range
        self.startTime = startTime
        self.endTime = endTime
    }

    public var duration: Double {
        max(0, endTime - startTime)
    }
}

public struct SpeechAudioChunk: Codable, Sendable, Equatable {
    public var samples: [Float]
    public var sampleRate: Int
    public var startTime: Double
    public var words: [SpeechWord]

    public init(samples: [Float], sampleRate: Int, startTime: Double, words: [SpeechWord]) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.startTime = startTime
        self.words = words
    }

    public var duration: Double {
        guard sampleRate > 0 else { return 0 }
        return Double(samples.count) / Double(sampleRate)
    }
}

public enum KokoroVoiceCatalog {
    public static let englishVoices: [String] = [
        "af_alloy", "af_aoede", "af_bella", "af_heart", "af_jessica", "af_kore",
        "af_nicole", "af_nova", "af_river", "af_sarah", "af_sky", "am_adam",
        "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx",
        "am_puck", "am_santa", "bf_alice", "bf_emma", "bf_isabella", "bf_lily",
        "bm_daniel", "bm_fable", "bm_george", "bm_lewis",
    ]

    public static let spanishVoices: [String] = ["ef_dora", "em_alex", "em_santa"]

    public static let otherVoices: [String] = [
        "ff_siwis", "hf_alpha", "hf_beta", "hm_omega", "hm_psi",
        "if_sara", "im_nicola", "jf_alpha", "jf_gongitsune", "jf_nezumi",
        "jf_tebukuro", "jm_kumo", "pf_dora", "pm_alex", "pm_santa",
        "zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zf_xiaoyi",
        "zm_yunjian", "zm_yunxi", "zm_yunxia", "zm_yunyang",
    ]

    public static let knownVoices: Set<String> = Set(englishVoices + spanishVoices + otherVoices)

    public static let defaultEnglishVoice = "af_heart"
    public static let defaultSpanishVoice = "em_alex"

    public static func isKnown(_ voice: String) -> Bool {
        knownVoices.contains(voice)
    }

    public static func isCompatible(voice: String, with language: SpeechLanguage) -> Bool {
        switch language {
        case .english: return englishVoices.contains(voice)
        case .spanish: return spanishVoices.contains(voice)
        case .german: return false
        }
    }

    public static func language(for voice: String) -> SpeechLanguage? {
        if englishVoices.contains(voice) { return .english }
        if spanishVoices.contains(voice) { return .spanish }
        return nil
    }

    public static func defaultVoice(for language: SpeechLanguage) -> String? {
        switch language {
        case .english: return defaultEnglishVoice
        case .spanish: return defaultSpanishVoice
        case .german: return nil
        }
    }
}

public enum SpeechError: Error, Codable, Sendable, Equatable, LocalizedError {
    case missingAssets([String])
    case unsupportedLanguage(String)
    case unknownVoice(String)
    case voiceLanguageMismatch(voice: String, language: SpeechLanguage)
    case invalidSampleRate(expected: Int, actual: Int)
    case engineFailure(String)

    public var errorDescription: String? {
        switch self {
        case .missingAssets(let names):
            return "Missing speech assets: \(names.joined(separator: ", "))"
        case .unsupportedLanguage(let language):
            return "Language not supported: \(language)"
        case .unknownVoice(let voice):
            return "Unknown voice: \(voice)"
        case .voiceLanguageMismatch(let voice, let language):
            return "Voice \(voice) does not speak \(language.rawValue)"
        case .invalidSampleRate(let expected, let actual):
            return "Expected \(expected) Hz audio, got \(actual) Hz"
        case .engineFailure(let message):
            return message
        }
    }
}

public struct SynthesisRequest: Codable, Sendable, Equatable {
    public static let sampleRate = 24_000

    public var text: String
    public var voices: [SpeechLanguage: String]
    public var language: SpeechLanguage?
    public var speed: Float

    public init(
        text: String,
        voices: [SpeechLanguage: String] = [:],
        language: SpeechLanguage? = nil,
        speed: Float = 1.0
    ) {
        self.text = text
        self.voices = voices
        self.language = language
        self.speed = speed
    }

    public init(
        text: String,
        voice: String?,
        language: SpeechLanguage? = nil,
        speed: Float = 1.0
    ) {
        self.text = text
        self.language = language
        self.speed = speed
        if let voice {
            if let language {
                self.voices = [language: voice]
            } else if let inferred = KokoroVoiceCatalog.language(for: voice) {
                self.voices = [inferred: voice]
            } else {
                self.voices = [.english: voice]
            }
        } else {
            self.voices = [:]
        }
    }

    public func voice(for language: SpeechLanguage) -> String? {
        voices[language]
    }
}

public struct TranscriptionRequest: Codable, Sendable, Equatable {
    public static let sampleRate = 16_000

    public var samples: [Float]
    public var sampleRate: Int
    public var language: SpeechLanguage?

    public init(samples: [Float], sampleRate: Int = 16_000, language: SpeechLanguage? = nil) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.language = language
    }
}

public struct TranscriptionResult: Codable, Sendable, Equatable {
    public var text: String
    public var words: [SpeechWord]

    public init(text: String, words: [SpeechWord]) {
        self.text = text
        self.words = words
    }

    public static let empty = TranscriptionResult(text: "", words: [])
}

public protocol SpeechSynthesizer: Sendable {
    func prepare() async throws
    func synthesize(_ request: SynthesisRequest) -> AsyncThrowingStream<SpeechAudioChunk, Error>
}

public protocol SpeechTranscriber: Sendable {
    func prepare() async throws
    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult
}
