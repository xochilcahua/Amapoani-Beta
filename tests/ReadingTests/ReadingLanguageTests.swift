import Foundation
import Testing
import AmapoaniCore
import AmapoaniSpeech
@testable import AmapoaniFeatures

@Suite("Reading text and language")
struct ReadingLanguageTests {
    @Test("Spanish is detected and German is refused with its code")
    func detectsSpanishAndRefusesGerman() throws {
        let spanish =
            "Cuando Lucía llegó a la estación, el tren ya se había marchado. Se quedó mirando las vías un momento."
        #expect(try ReadingLanguageDetector.primary(in: spanish) == .spanish)
        let english =
            "The ferry was already pulling away when Clara reached the pier. She stood there for a moment."
        #expect(try ReadingLanguageDetector.primary(in: english) == .english)
        let german =
            "Als Klara am Bahnhof ankam, war der Zug schon abgefahren. Sie musste lachen, setzte sich auf ihren Koffer."
        do {
            _ = try ReadingLanguageDetector.primary(in: german)
            Issue.record("German should be refused")
        } catch let failure as ReadingLanguageFailure {
            #expect(failure.code == "de")
        }
        let french =
            "Bonjour tout le monde, ceci est une phrase assez longue pour être reconnue facilement comme du français."
        do {
            _ = try ReadingLanguageDetector.primary(in: french)
            Issue.record("French should be refused")
        } catch let failure as ReadingLanguageFailure {
            #expect(failure.code == "fr")
        }
    }

    @Test("A short phrase inherits the previous language")
    func shortPhraseInherits() {
        #expect(ReadingLanguageDetector.phrase("Sí.", previous: .spanish, primary: .english) == .spanish)
        #expect(ReadingLanguageDetector.phrase("Yes.", previous: .english, primary: .spanish) == .english)
        let long = "The ferry was already pulling away when Clara reached the pier."
        #expect(ReadingLanguageDetector.phrase(long, previous: .spanish, primary: .english) == .english)
        #expect(ReadingLanguageDetector.phrase(long, previous: nil, primary: .english) == .english)
    }

    @Test("Phrases carry exact source ranges and paragraph endings")
    func phraseRangesAndParagraphs() {
        let source = "First sentence here. Second one.\n\nThird paragraph starts now."
        let phrases = ReadingPhraseSplitter.split(source, language: .english)
        #expect(phrases.count == 3)
        let ns = source as NSString
        for phrase in phrases {
            let substring = ns.substring(
                with: NSRange(location: phrase.range.location, length: phrase.range.length))
            #expect(substring == phrase.text)
            #expect(phrase.offsets.count == phrase.text.utf16.count + 1)
        }
        #expect(phrases.map(\.endsParagraph) == [false, true, false])
        #expect(phrases[0].text == "First sentence here.")
        #expect(phrases[1].text == "Second one.")
        #expect(phrases[2].text == "Third paragraph starts now.")
    }

    @Test("Long sentences split into phrases of at most 280 characters")
    func longSentenceSplits() {
        let clause = "This clause keeps going for a while, "
        var source = ""
        while source.utf16.count < 900 {
            source += clause
        }
        source += "and it ends here."
        let phrases = ReadingPhraseSplitter.split(source, language: .english)
        #expect(phrases.count >= 4)
        for phrase in phrases {
            #expect(phrase.text.count <= 280)
        }
        let joined = phrases.map(\.text).joined(separator: " ")
        let normalizedSource = source
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(joined.split(whereSeparator: \.isWhitespace).map(String.init)
            == normalizedSource.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    @Test("Ranges account for surrogate pairs and removed soft hyphens")
    func unicodeOffsets() {
        let source = "😀 Hello\u{00AD} world with a \u{FEFF}mark and a \u{0000}null."
        let phrases = ReadingPhraseSplitter.split(source, language: .english)
        #expect(!phrases.isEmpty)
        let ns = source as NSString
        for phrase in phrases {
            #expect(!phrase.text.contains("\u{00AD}"))
            #expect(!phrase.text.contains("\u{FEFF}"))
            #expect(!phrase.text.contains("\u{0000}"))
            let substring = ns.substring(
                with: NSRange(location: phrase.range.location, length: phrase.range.length))
            #expect(substring.utf16.count >= phrase.text.utf16.count)
            #expect(phrase.offsets.last == phrase.range.location + phrase.range.length)
        }
        let first = phrases[0]
        if let mapped = first.mapRange(UTF16Range(location: 0, length: 1)) {
            #expect(mapped.location == 0)
        }
    }

    @Test("Empty and whitespace-only text produce no phrases")
    func emptyPhrases() {
        #expect(ReadingPhraseSplitter.split("", language: .english).isEmpty)
        #expect(ReadingPhraseSplitter.split("   \n\t ", language: .english).isEmpty)
    }

    @MainActor
    @Test("Settings load from the stored preference keys")
    func settingsFromPreferences() throws {
        let suite = "reading-settings-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(140, forKey: PreferenceKey.readingSpeedPercent)
        defaults.set(ReadingPauseStyle.compressed.rawValue, forKey: PreferenceKey.readingPauses)
        defaults.set(Int(ReadingVoice.bella.rawValue), forKey: PreferenceKey.readingVoice)
        defaults.set(Int(ReadingVoice.dora.rawValue), forKey: PreferenceKey.spanishReadingVoice)
        defaults.set(12, forKey: PreferenceKey.readingMinutes)
        ReadingFilter.save(characters: "★", terms: "sponsor", in: defaults)
        let settings = ReadingSettings.load(from: defaults)
        #expect(settings.speedPercent == 140)
        #expect(settings.pauses == .compressed)
        #expect(settings.englishVoice == .bella)
        #expect(settings.spanishVoice == .dora)
        #expect(settings.readingMinutes == 12)
        #expect(settings.skippedCharacters == "★")
        #expect(settings.skippedTerms == "sponsor")
        #expect(settings.voice(for: .spanish) == .dora)
        #expect(settings.voice(for: .english) == .bella)
        #expect(settings.filter.apply(to: "Hi ★ sponsor") == "Hi")
    }
}
