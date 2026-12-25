import Foundation

public struct DictationReplacement: Equatable, Sendable {
    public var say: String
    public var write: String

    public init(say: String, write: String) {
        self.say = say
        self.write = write
    }
}

public struct DictationReplacements: Equatable, Sendable {
    public static let defaultsKey = "dictationReplacements"

    public let pairs: [DictationReplacement]
    private let ordered: [DictationReplacement]
    private let expression: NSRegularExpression?

    public init(_ pairs: [DictationReplacement]) {
        var seen = Set<String>()
        self.pairs = pairs.compactMap { pair in
            let say = pair.say.precomposedStringWithCanonicalMapping
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let write = pair.write.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !say.isEmpty, !write.isEmpty, seen.insert(say.lowercased()).inserted else { return nil }
            return DictationReplacement(say: say, write: write)
        }
        ordered = self.pairs.sorted { $0.say.count > $1.say.count }
        let alternatives = ordered.map { pair in
            let words = pair.say.split(separator: " ").map { word in
                word.split(omittingEmptySubsequences: false) { $0 == "'" || $0 == "’" }
                    .map { NSRegularExpression.escapedPattern(for: String($0)) }
                    .joined(separator: "['’]")
            }
            return "(" + words.joined(separator: #"\s+"#) + ")"
        }
        let word = #"[\p{L}\p{M}\p{N}\p{Pc}]"#
        let pattern = "(?<!\(word))(?<!\(word)['’])(?:\(alternatives.joined(separator: "|")))(?!\(word))(?!['’]\(word))"
        expression = alternatives.isEmpty
            ? nil
            : try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    public static func == (lhs: DictationReplacements, rhs: DictationReplacements) -> Bool {
        lhs.pairs == rhs.pairs
    }

    public static func load(from defaults: UserDefaults = .standard) -> DictationReplacements {
        let stored = defaults.array(forKey: defaultsKey) as? [[String: String]] ?? []
        return DictationReplacements(stored.map {
            DictationReplacement(say: $0["say"] ?? "", write: $0["write"] ?? "")
        })
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(pairs.map { ["say": $0.say, "write": $0.write] }, forKey: Self.defaultsKey)
    }

    public func apply(to text: String) -> String {
        guard let expression, !text.isEmpty else { return text }
        let source = text.precomposedStringWithCanonicalMapping as NSString
        let matches = expression.matches(
            in: source as String, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        var result = ""
        var position = 0
        for match in matches {
            guard let index = ordered.indices.first(where: {
                match.range(at: $0 + 1).location != NSNotFound
            }) else { continue }
            let before = source.substring(to: match.range.location)
            result += source.substring(
                with: NSRange(location: position, length: match.range.location - position))
            result += Self.cased(
                ordered[index].write,
                like: source.substring(with: match.range),
                startsSentence: Self.endsSentence(before))
            position = match.range.location + match.range.length
        }
        return result + source.substring(from: position)
    }

    private static func cased(_ write: String, like spoken: String, startsSentence: Bool) -> String {
        guard startsSentence, spoken.first?.isUppercase == true,
              !write.contains(where: \.isUppercase),
              let first = write.first else { return write }
        return first.uppercased() + write.dropFirst()
    }

    private static func endsSentence(_ text: String) -> Bool {
        let openers = CharacterSet(charactersIn: "¿¡\"'“‘«([")
        let trimmed = text.trimmingCharacters(in: .whitespaces.union(openers))
        guard let last = trimmed.last else { return true }
        return last.isNewline || ".!?…".contains(last)
    }
}
