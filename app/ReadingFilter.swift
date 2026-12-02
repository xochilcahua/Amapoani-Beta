import Foundation

struct ReadingFilter {
    private static let charactersKey = "readingSkippedCharacters"
    private static let termsKey = "readingSkippedTerms"
    private let characters: Set<Character>
    private let terms: NSRegularExpression?

    init(characters: String, terms: String) {
        self.characters = Set(characters.filter { !$0.isWhitespace })
        let alternatives = Set(terms.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let words = line.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace)
            let term = words.map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: #"[\p{Zs}\t]+"#)
            return term.isEmpty ? nil : term
        })
        let ordered = alternatives.sorted { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }
        let wordCharacter = #"[\p{L}\p{M}\p{N}\p{Pc}]"#
        self.terms = ordered.isEmpty ? nil : try? NSRegularExpression(
            pattern: "(?<!\(wordCharacter))(?:\(ordered.joined(separator: "|")))(?!\(wordCharacter))",
            options: .caseInsensitive
        )
    }

    static func settings(in defaults: UserDefaults = .standard) -> (characters: String, terms: String) {
        (defaults.string(forKey: charactersKey) ?? "", defaults.string(forKey: termsKey) ?? "")
    }

    static func save(characters: String, terms: String, in defaults: UserDefaults = .standard) {
        defaults.set(characters, forKey: charactersKey)
        defaults.set(terms, forKey: termsKey)
    }

    func apply(to text: String) -> String {
        guard !characters.isEmpty || terms != nil else { return text }
        let normalized = text.replacingOccurrences(of: #"\x{0000}|\x{00AD}|\x{FEFF}"#, with: "", options: .regularExpression)
            .precomposedStringWithCanonicalMapping

        func removeTerms(in input: String) -> String {
            terms?.stringByReplacingMatches(in: input, range: NSRange(input.startIndex..., in: input), withTemplate: " ")
                ?? input
        }

        var filtered = removeTerms(in: normalized)
        if !characters.isEmpty {
            filtered = String(filtered.map { characters.contains($0) ? " " : $0 })
        }

        // Removing a character or another term can expose a matching phrase.
        while true {
            let next = removeTerms(in: filtered)
            if next == filtered { break }
            filtered = next
        }

        guard filtered != normalized else { return text }
        return filtered.replacingOccurrences(of: #"[\p{Zs}\t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
