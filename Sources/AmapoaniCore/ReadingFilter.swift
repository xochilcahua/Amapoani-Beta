import Foundation

public struct ReadingFilterPart: Equatable, Sendable {
    public let text: String
    public let outputRange: TextRange
    public let originalRanges: [TextRange]

    public init(text: String, outputRange: TextRange, originalRanges: [TextRange]) {
        self.text = text
        self.outputRange = outputRange
        self.originalRanges = originalRanges
    }
}

public struct FilteredReadingText: Equatable, Sendable {
    public let text: String
    public let parts: [ReadingFilterPart]

    public init(text: String, parts: [ReadingFilterPart]) {
        self.text = text
        self.parts = parts
    }

    public func originalRanges(forOutputRange outputRange: TextRange) -> [TextRange] {
        let total = text.utf16.count
        guard outputRange.location >= 0, outputRange.length > 0,
              outputRange.location <= total,
              outputRange.length <= total - outputRange.location else {
            return []
        }
        let queryStart = outputRange.location
        let queryEnd = queryStart + outputRange.length
        var result: [TextRange] = []
        for part in parts {
            let partStart = part.outputRange.location
            let partEnd = part.outputRange.length <= Int.max - partStart
                ? partStart + part.outputRange.length
                : Int.max
            let start = max(queryStart, partStart)
            let end = min(queryEnd, partEnd)
            guard end > start, let sourceRange = part.originalRanges.first else { continue }
            guard part.originalRanges.count == 1,
                  part.outputRange.length == part.text.utf16.count else {
                continue
            }
            let mapped: TextRange
            if sourceRange.length == part.outputRange.length {
                let offset = start - partStart
                let length = end - start
                mapped = TextRange(location: sourceRange.location + offset, length: length)
            } else {
                mapped = sourceRange
            }
            if let last = result.last, last.location <= mapped.location, mapped.location <= last.end {
                let mergedEnd = max(last.end, mapped.end)
                result[result.count - 1] = TextRange(location: last.location, length: mergedEnd - last.location)
            } else {
                result.append(mapped)
            }
        }
        return result
    }
}

public struct ReadingFilter: Equatable, Sendable {
    public static let charactersKey = "readingSkippedCharacters"
    public static let termsKey = "readingSkippedTerms"

    private struct MappedCharacter {
        var character: Character
        var origin: TextRange?
        var utf16Length: Int { character.utf16.count }
    }

    private let characters: Set<Character>
    private let termsPattern: String?
    private let terms: NSRegularExpression?
    private static let collapseSpaces = try! NSRegularExpression(pattern: #"[\p{Zs}\t]{2,}"#)

    public init(characters: String, terms: String) {
        self.characters = Set(characters.filter { !$0.isWhitespace })
        let alternatives = Set(terms.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let words = line.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace)
            let term = words.map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: #"[\p{Zs}\t]+"#)
            return term.isEmpty ? nil : term
        })
        let ordered = alternatives.sorted { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }
        let wordCharacter = #"[\p{L}\p{M}\p{N}\p{Pc}]"#
        let pattern = ordered.isEmpty ? nil : "(?<!\(wordCharacter))(?:\(ordered.joined(separator: "|")))(?!\(wordCharacter))"
        self.termsPattern = pattern
        self.terms = pattern.flatMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }
    }

    public static func == (lhs: ReadingFilter, rhs: ReadingFilter) -> Bool {
        lhs.characters == rhs.characters && lhs.termsPattern == rhs.termsPattern
    }

    public static func settings(in defaults: UserDefaults = .standard) -> (characters: String, terms: String) {
        (defaults.string(forKey: charactersKey) ?? "", defaults.string(forKey: termsKey) ?? "")
    }

    public static func save(characters: String, terms: String, in defaults: UserDefaults = .standard) {
        defaults.set(characters, forKey: charactersKey)
        defaults.set(terms, forKey: termsKey)
    }

    public func apply(to text: String) -> String {
        guard !characters.isEmpty || terms != nil else { return text }
        let normalized = text.replacingOccurrences(of: #"\x{0000}|\x{00AD}|\x{FEFF}"#, with: "", options: .regularExpression)
            .precomposedStringWithCanonicalMapping
        let filtered = finalString(from: normalized)
        guard filtered != normalized else { return text }
        return filtered.replacingOccurrences(of: #"[\p{Zs}\t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func filter(_ text: String) -> FilteredReadingText {
        guard !characters.isEmpty || terms != nil else {
            return FilteredReadingText(text: text, parts: identityParts(text))
        }
        let normalized = text.replacingOccurrences(of: #"\x{0000}|\x{00AD}|\x{FEFF}"#, with: "", options: .regularExpression)
            .precomposedStringWithCanonicalMapping
        let mappedNormalized = normalizeMapped(text)
        var mapped = removeTerms(mappedNormalized)
        if !characters.isEmpty {
            mapped = mapped.map { entry in
                characters.contains(entry.character)
                    ? MappedCharacter(character: " ", origin: nil)
                    : entry
            }
        }
        while true {
            let next = removeTerms(mapped)
            if String(next.map(\.character)) == String(mapped.map(\.character)) { break }
            mapped = next
        }
        let filteredString = String(mapped.map(\.character))
        if filteredString == normalized && mappedNormalizedMatches(mappedNormalized, normalized) {
            return FilteredReadingText(text: text, parts: identityParts(text))
        }
        mapped = collapseSpaces(mapped)
        mapped = trimWhitespace(mapped)
        let mappedText = String(mapped.map(\.character))
        let exact = apply(to: text)
        let finalText = mappedText == exact ? mappedText : exact
        let parts = mappedText == exact ? buildParts(mapped) : fallbackParts(exact, original: text)
        return FilteredReadingText(text: finalText, parts: parts)
    }

    private func finalString(from normalized: String) -> String {
        func removeTerms(in input: String) -> String {
            terms?.stringByReplacingMatches(in: input, range: NSRange(input.startIndex..., in: input), withTemplate: " ") ?? input
        }
        var filtered = removeTerms(in: normalized)
        if !characters.isEmpty {
            filtered = String(filtered.map { characters.contains($0) ? " " : $0 })
        }
        while true {
            let next = removeTerms(in: filtered)
            if next == filtered { break }
            filtered = next
        }
        return filtered
    }

    private func normalizeMapped(_ source: String) -> [MappedCharacter] {
        var result: [MappedCharacter] = []
        var offset = 0
        var index = source.startIndex
        while index < source.endIndex {
            let next = source.index(after: index)
            let original = String(source[index..<next])
            let length = original.utf16.count
            let scalars = original.unicodeScalars.filter { scalar in
                let value = scalar.value
                return value != 0 && value != 0x00AD && value != 0xFEFF
            }
            if !scalars.isEmpty {
                let cleaned = String(String.UnicodeScalarView(scalars)).precomposedStringWithCanonicalMapping
                for character in cleaned {
                    result.append(MappedCharacter(character: character, origin: TextRange(location: offset, length: length)))
                }
            }
            offset += length
            index = next
        }
        return result
    }

    private func mappedNormalizedMatches(_ mapped: [MappedCharacter], _ normalized: String) -> Bool {
        String(mapped.map(\.character)) == normalized
    }

    private func removeTerms(_ input: [MappedCharacter]) -> [MappedCharacter] {
        guard let terms else { return input }
        let string = String(input.map(\.character))
        let matches = terms.matches(in: string, range: NSRange(location: 0, length: (string as NSString).length))
        guard !matches.isEmpty else { return input }
        var result: [MappedCharacter] = []
        var characterIndex = 0
        var utf16Offset = 0
        for match in matches {
            let start = match.range.location
            let end = start + match.range.length
            while characterIndex < input.count {
                let next = input[characterIndex]
                if utf16Offset + next.utf16Length <= start {
                    result.append(next)
                    utf16Offset += next.utf16Length
                    characterIndex += 1
                } else {
                    break
                }
            }
            while characterIndex < input.count, utf16Offset < end {
                utf16Offset += input[characterIndex].utf16Length
                characterIndex += 1
            }
            result.append(MappedCharacter(character: " ", origin: nil))
        }
        while characterIndex < input.count {
            result.append(input[characterIndex])
            characterIndex += 1
        }
        return result
    }

    private func collapseSpaces(_ input: [MappedCharacter]) -> [MappedCharacter] {
        let string = String(input.map(\.character))
        let matches = Self.collapseSpaces.matches(in: string, range: NSRange(location: 0, length: (string as NSString).length))
        guard !matches.isEmpty else { return input }
        var result: [MappedCharacter] = []
        var characterIndex = 0
        var utf16Offset = 0
        for match in matches {
            let start = match.range.location
            let end = start + match.range.length
            while characterIndex < input.count {
                let next = input[characterIndex]
                if utf16Offset + next.utf16Length <= start {
                    result.append(next)
                    utf16Offset += next.utf16Length
                    characterIndex += 1
                } else {
                    break
                }
            }
            var origins: [TextRange] = []
            while characterIndex < input.count, utf16Offset < end {
                if let origin = input[characterIndex].origin {
                    origins.append(origin)
                }
                utf16Offset += input[characterIndex].utf16Length
                characterIndex += 1
            }
            result.append(MappedCharacter(character: " ", origin: origins.count == 1 ? origins[0] : nil))
        }
        while characterIndex < input.count {
            result.append(input[characterIndex])
            characterIndex += 1
        }
        return result
    }

    private func trimWhitespace(_ input: [MappedCharacter]) -> [MappedCharacter] {
        var start = 0
        var end = input.count
        while start < end, isWhitespace(input[start].character) { start += 1 }
        while end > start, isWhitespace(input[end - 1].character) { end -= 1 }
        return Array(input[start..<end])
    }

    private func isWhitespace(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
    }

    private func identityParts(_ text: String) -> [ReadingFilterPart] {
        guard !text.isEmpty else { return [] }
        let range = TextRange(location: 0, length: text.utf16.count)
        return [ReadingFilterPart(text: text, outputRange: range, originalRanges: [range])]
    }

    private func fallbackParts(_ output: String, original: String) -> [ReadingFilterPart] {
        let outputCharacters = Array(output)
        guard !outputCharacters.isEmpty else { return [] }
        let normalized = normalizeMapped(original)
        var aligned: [MappedCharacter] = []
        aligned.reserveCapacity(outputCharacters.count)
        var searchIndex = 0
        for character in outputCharacters {
            if searchIndex < normalized.count,
               let found = normalized[searchIndex...].firstIndex(where: { $0.character == character }) {
                aligned.append(MappedCharacter(character: character, origin: normalized[found].origin))
                searchIndex = found + 1
            } else {
                aligned.append(MappedCharacter(character: character, origin: nil))
            }
        }
        return buildParts(aligned)
    }

    private func buildParts(_ input: [MappedCharacter]) -> [ReadingFilterPart] {
        var parts: [ReadingFilterPart] = []
        var outputOffset = 0
        var index = 0
        while index < input.count {
            let first = input[index]
            if let origin = first.origin, origin.length != first.utf16Length {
                let length = first.utf16Length
                let outputRange = TextRange(location: outputOffset, length: length)
                parts.append(ReadingFilterPart(
                    text: String(first.character),
                    outputRange: outputRange,
                    originalRanges: [origin]
                ))
                outputOffset += length
                index += 1
                continue
            }
            let startOutput = outputOffset
            var text = String(first.character)
            var length = first.utf16Length
            var origin = first.origin
            outputOffset += length
            index += 1
            if origin != nil {
                while index < input.count {
                    let next = input[index]
                    guard let currentOrigin = origin, let nextOrigin = next.origin,
                          nextOrigin.length == next.utf16Length,
                          currentOrigin.length == length,
                          currentOrigin.location + currentOrigin.length == nextOrigin.location else {
                        break
                    }
                    text.append(next.character)
                    length += next.utf16Length
                    outputOffset += next.utf16Length
                    origin = TextRange(location: currentOrigin.location, length: currentOrigin.length + nextOrigin.length)
                    index += 1
                }
            }
            let outputRange = TextRange(location: startOutput, length: length)
            let origins = origin.map { [TextRange(location: $0.location, length: $0.length)] } ?? []
            parts.append(ReadingFilterPart(text: text, outputRange: outputRange, originalRanges: origins))
        }
        return parts
    }
}
