import Foundation
import AmapoaniCore

@MainActor
public protocol ReadingRequestPreparing: AnyObject {
    func prepareRequest(text: String, source: ReadingSource) -> ReadingPreparation
}

@MainActor
public final class ReadingRequestPreparer: ReadingRequestPreparing {
    private let settings: @MainActor () -> ReadingSettings

    public init(
        settings: @escaping @MainActor () -> ReadingSettings = { ReadingSettings.load() }
    ) {
        self.settings = settings
    }

    public func prepareRequest(text: String, source: ReadingSource) -> ReadingPreparation {
        prepareRequest(
            text: text,
            source: source,
            language: .automatic,
            voice: nil,
            speedPercent: nil,
            maxDurationMilliseconds: nil
        )
    }

    public func prepareRequest(
        text: String,
        source: ReadingSource,
        language: CoreSpeechLanguage,
        voice: ReadingVoice?,
        speedPercent: Int?,
        maxDurationMilliseconds: UInt64?
    ) -> ReadingPreparation {
        let current = settings()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .message(ReadingMessages.nothingSelected)
        }
        let filtered = current.filter.filter(text).text
        guard !filtered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .message(ReadingMessages.nothingAfterFilter)
        }
        let forcedLanguage: CoreSpeechLanguage?
        if let voice {
            forcedLanguage = voice.language
        } else if language != .automatic {
            forcedLanguage = language
        } else {
            forcedLanguage = nil
        }
        let spokenLanguage: CoreSpeechLanguage
        if let forcedLanguage {
            spokenLanguage = forcedLanguage
        } else {
            do {
                spokenLanguage = try ReadingLanguageDetector.primary(in: filtered)
            } catch let failure as ReadingLanguageFailure {
                return .message(ReadingMessages.languageUnavailable(failure.code))
            } catch {
                return .message(error.localizedDescription)
            }
        }
        let chosenVoice = voice ?? current.voice(for: spokenLanguage)
        let speed = min(max(speedPercent ?? current.speedPercent, 50), 200)
        let duration = maxDurationMilliseconds
            ?? UInt64(max(0, current.readingMinutes)) * 60_000
        return .ready(
            ReadingRequest(
                source: source,
                text: filtered,
                language: language,
                voice: chosenVoice,
                speedPercent: speed,
                maxDurationMilliseconds: duration
            )
        )
    }
}
