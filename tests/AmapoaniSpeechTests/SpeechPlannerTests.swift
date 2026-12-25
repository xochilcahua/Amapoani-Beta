import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Speech text planning")
struct SpeechPlannerTests {
    static let englishParagraph =
        "The ferry was already pulling away when Clara reached the pier. She stood there for a moment, laughing at herself, and then sat down on her suitcase to wait for the next one."
    static let spanishParagraph =
        "Cuando Lucía llegó a la estación, el tren ya se había marchado. Se quedó mirando las vías un momento, sonrió, y fue a buscar un café para esperar el siguiente."
    static let germanParagraph =
        "Als Klara am Bahnhof ankam, war der Zug schon abgefahren. Sie musste lachen, setzte sich auf ihren Koffer und wartete auf den nächsten."

    @Test("Paragraphs detect English and Spanish and short paragraphs inherit")
    func paragraphsAndInheritance() throws {
        let text = "\(Self.englishParagraph)\n\nSí.\n\n\(Self.spanishParagraph)\n\nSí."
        let paragraphs = try SpeechTextPlanner.paragraphs(in: text)
        #expect(paragraphs.map(\.language) == [.english, .english, .spanish, .spanish])
        #expect(paragraphs[1].text == "Sí.")
        #expect(paragraphs.allSatisfy { $0.range.isValid(in: text) })
        #expect(paragraphs.map(\.range.location) == paragraphs.map(\.range.location).sorted())
        for paragraph in paragraphs {
            #expect(paragraph.range.substring(in: text) == paragraph.text)
        }
    }

    @Test("German and other unsupported languages are refused")
    func unsupportedLanguages() throws {
        do {
            _ = try SpeechTextPlanner.paragraphs(in: Self.germanParagraph)
            Issue.record("German should be unsupported")
        } catch let error as SpeechError {
            #expect(error == .unsupportedLanguage("de"))
        }
        let french =
            "Bonjour tout le monde, ceci est une phrase assez longue pour être reconnue facilement comme du français par le détecteur de langue."
        do {
            _ = try SpeechTextPlanner.paragraphs(in: french)
            Issue.record("French should be unsupported")
        } catch let error as SpeechError {
            guard case .unsupportedLanguage(let code) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(code == "fr")
        }
        do {
            _ = try SpeechTextPlanner.paragraphs(
                in: Self.englishParagraph, forcedLanguage: .german)
            Issue.record("Forced German should be unsupported")
        } catch let error as SpeechError {
            #expect(error == .unsupportedLanguage("de"))
        }
    }

    @Test("Empty, symbol-only and emoji-only text yields no paragraphs")
    func unspeakableInput() throws {
        for text in ["", "   ", "\n\n", "...", "—!?", "😀😃🎉", "😀\n\n…"] {
            let paragraphs = try SpeechTextPlanner.paragraphs(in: text)
            #expect(paragraphs.isEmpty, "Expected no paragraphs for \(text.debugDescription)")
        }
    }

    @Test("Forced language overrides detection")
    func forcedLanguage() throws {
        let paragraphs = try SpeechTextPlanner.paragraphs(
            in: "The quick brown fox jumps over the lazy dog.", forcedLanguage: .spanish)
        #expect(paragraphs.count == 1)
        #expect(paragraphs[0].language == .spanish)
    }

    @Test("Sentences carry UTF-16 ranges in the original text")
    func sentenceRanges() throws {
        let text = """
            The ferry was already pulling away when Clara reached the pier. She stood there for a moment, laughing at herself.

            ¿Puedes revisar otra vez el segundo párrafo? Creo que la idea es buena.
            """
        let paragraphs = try SpeechTextPlanner.paragraphs(in: text)
        #expect(paragraphs.count == 2)
        for paragraph in paragraphs {
            let sentences = SpeechTextPlanner.sentences(in: paragraph)
            #expect(sentences.count >= 2)
            for sentence in sentences {
                #expect(sentence.range.isValid(in: text))
                #expect(sentence.range.substring(in: text) == sentence.text)
                #expect(sentence.range.location >= paragraph.range.location)
                #expect(sentence.range.upperBound <= paragraph.range.upperBound)
            }
            for (first, second) in zip(sentences, sentences.dropFirst()) {
                #expect(first.range.upperBound <= second.range.location)
            }
        }
    }

    @Test("A 100,000-character input plans without crashing or truncating")
    func longInput() throws {
        let unit = "The quick brown fox jumps over the lazy dog. "
        var text = ""
        while text.utf16.count < 100_000 {
            text += unit
        }
        #expect(text.utf16.count >= 100_000)
        let paragraphs = try SpeechTextPlanner.paragraphs(in: text)
        #expect(paragraphs.count == 1)
        #expect(paragraphs[0].range.upperBound == text.utf16.count)
        let sentences = SpeechTextPlanner.sentences(in: paragraphs[0])
        #expect(sentences.count > 1000)
        #expect(sentences.first?.text == "The quick brown fox jumps over the lazy dog.")
        #expect(sentences.last?.range.upperBound == text.utf16.count)
    }
}
