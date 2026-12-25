import Foundation
import NaturalLanguage

enum ForeignLanguageGuard {
    static let minimumWords = 4
    static let dominantThreshold = 0.8
    static let supportedThreshold = 0.1
    static let supported: Set<NLLanguage> = [.english, .spanish, .german]

    static func isForeign(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard wordCount(trimmed) >= minimumWords else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        guard let dominant = recognizer.dominantLanguage else { return false }
        guard !supported.contains(dominant) else { return false }
        let hypotheses = recognizer.languageHypotheses(withMaximum: 20)
        guard (hypotheses[dominant] ?? 0) >= dominantThreshold else { return false }
        return supported.allSatisfy { (hypotheses[$0] ?? 0) < supportedThreshold }
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }
}
