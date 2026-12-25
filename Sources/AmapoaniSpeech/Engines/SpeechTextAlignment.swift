import Foundation

struct AlignedSourceWord: Sendable, Equatable {
    let text: String
    let range: UTF16Range
    let normalizedRange: Range<Int>
}

struct SourceTextToken: Sendable, Equatable {
    let text: String
    let range: UTF16Range
    let key: String
}

enum SourceTextAligner {
    private static let keepEdgeCharacters: Set<Character> = ["$", "€", "£", "¥", "%"]

    static func normalizedTokens(in text: String) -> [SourceTextToken] {
        tokens(in: text, baseOffset: 0)
    }

    static func align(
        source: String,
        baseOffset: Int = 0,
        normalized: String
    ) -> [AlignedSourceWord] {
        let sourceTokens = tokens(in: source, baseOffset: baseOffset)
        let normalizedTokens = tokens(in: normalized, baseOffset: 0)
        guard !sourceTokens.isEmpty, !normalizedTokens.isEmpty else { return [] }
        let matches = lcsMatches(sourceTokens, normalizedTokens)
        var groups: [(source: Range<Int>, normalized: Range<Int>)] = []
        var previousSource = 0
        var previousNormalized = 0

        for (sourceIndex, normalizedIndex) in matches {
            let sourceRun = previousSource..<sourceIndex
            let normalizedRun = previousNormalized..<normalizedIndex
            if sourceRun.isEmpty {
                groups.append(
                    (sourceIndex..<(sourceIndex + 1), previousNormalized..<(normalizedIndex + 1)))
            } else if normalizedRun.isEmpty {
                groups.append(
                    (sourceRun.lowerBound..<(sourceIndex + 1), normalizedIndex..<(normalizedIndex + 1)))
            } else {
                appendRun(
                    sourceRun: sourceRun,
                    normalizedRun: normalizedRun,
                    sourceCount: sourceTokens.count,
                    normalizedCount: normalizedTokens.count,
                    groups: &groups)
                groups.append(
                    (sourceIndex..<(sourceIndex + 1), normalizedIndex..<(normalizedIndex + 1)))
            }
            previousSource = sourceIndex + 1
            previousNormalized = normalizedIndex + 1
        }

        let trailingSource = previousSource..<sourceTokens.count
        let trailingNormalized = previousNormalized..<normalizedTokens.count
        if trailingSource.isEmpty && !trailingNormalized.isEmpty {
            if let last = groups.last {
                groups[groups.count - 1] = (
                    last.source.lowerBound..<last.source.upperBound,
                    last.normalized.lowerBound..<normalizedTokens.count
                )
            }
        } else if !trailingSource.isEmpty && trailingNormalized.isEmpty {
            if let last = groups.last {
                groups[groups.count - 1] = (
                    last.source.lowerBound..<sourceTokens.count,
                    last.normalized.lowerBound..<last.normalized.upperBound
                )
            }
        } else if !trailingSource.isEmpty && !trailingNormalized.isEmpty {
            appendRun(
                sourceRun: trailingSource,
                normalizedRun: trailingNormalized,
                sourceCount: sourceTokens.count,
                normalizedCount: normalizedTokens.count,
                groups: &groups)
        }

        let ns = source as NSString
        return groups.compactMap { group in
            guard group.source.lowerBound < group.source.upperBound,
                group.normalized.lowerBound < group.normalized.upperBound
            else { return nil }
            let first = sourceTokens[group.source.lowerBound]
            let last = sourceTokens[group.source.upperBound - 1]
            let range = UTF16Range(
                location: first.range.location,
                length: last.range.upperBound - first.range.location)
            let localLocation = range.location - baseOffset
            guard localLocation >= 0, localLocation + range.length <= ns.length else { return nil }
            return AlignedSourceWord(
                text: ns.substring(with: NSRange(location: localLocation, length: range.length)),
                range: range,
                normalizedRange: group.normalized)
        }
    }

    private static func appendRun(
        sourceRun: Range<Int>,
        normalizedRun: Range<Int>,
        sourceCount: Int,
        normalizedCount: Int,
        groups: inout [(source: Range<Int>, normalized: Range<Int>)]
    ) {
        let sourceSize = sourceRun.count
        let normalizedSize = normalizedRun.count
        if sourceSize == 0 {
            if normalizedSize > 0 {
                if let last = groups.last {
                    groups[groups.count - 1] = (
                        last.source.lowerBound..<last.source.upperBound,
                        last.normalized.lowerBound..<normalizedRun.upperBound
                    )
                } else if sourceCount > 0 {
                    groups.append((0..<1, normalizedRun.lowerBound..<normalizedRun.upperBound))
                }
            }
            return
        }
        if normalizedSize == 0 {
            return
        }
        if sourceSize == 1 || normalizedSize == sourceSize {
            if sourceSize == 1 {
                groups.append((sourceRun, normalizedRun))
                return
            }
            for offset in 0..<sourceSize {
                let sourceRange = (sourceRun.lowerBound + offset)..<(sourceRun.lowerBound + offset + 1)
                let normalizedRange =
                    (normalizedRun.lowerBound + offset)..<(normalizedRun.lowerBound + offset + 1)
                groups.append((sourceRange, normalizedRange))
            }
            return
        }
        if normalizedSize > sourceSize {
            var cursor = normalizedRun.lowerBound
            var remainingSource = sourceSize
            var remainingNormalized = normalizedSize
            for offset in 0..<sourceSize {
                let count = max(
                    1,
                    min(
                        remainingNormalized - (remainingSource - 1),
                        Int((Double(remainingNormalized) / Double(remainingSource)).rounded())))
                let sourceRange = (sourceRun.lowerBound + offset)..<(sourceRun.lowerBound + offset + 1)
                let normalizedRange = cursor..<(cursor + count)
                groups.append((sourceRange, normalizedRange))
                cursor += count
                remainingSource -= 1
                remainingNormalized -= count
            }
            return
        }
        groups.append((sourceRun, normalizedRun))
    }

    private static func lcsMatches(
        _ source: [SourceTextToken],
        _ normalized: [SourceTextToken]
    ) -> [(Int, Int)] {
        let n = source.count
        let m = normalized.count
        guard n > 0, m > 0 else { return [] }
        if n * m > 4_000_000 {
            return greedyMatches(source, normalized)
        }
        var table = [Int](repeating: 0, count: (n + 1) * (m + 1))
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                let index = i * (m + 1) + j
                if source[i].key == normalized[j].key && !source[i].key.isEmpty {
                    table[index] = table[(i + 1) * (m + 1) + j + 1] + 1
                } else {
                    table[index] = max(table[(i + 1) * (m + 1) + j], table[i * (m + 1) + j + 1])
                }
            }
        }
        var matches: [(Int, Int)] = []
        var i = 0
        var j = 0
        while i < n && j < m {
            if source[i].key == normalized[j].key && !source[i].key.isEmpty {
                matches.append((i, j))
                i += 1
                j += 1
            } else if table[(i + 1) * (m + 1) + j] >= table[i * (m + 1) + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return matches
    }

    private static func greedyMatches(
        _ source: [SourceTextToken],
        _ normalized: [SourceTextToken]
    ) -> [(Int, Int)] {
        var matches: [(Int, Int)] = []
        var j = 0
        for i in 0..<source.count {
            var cursor = j
            let limit = min(normalized.count, j + 32)
            while cursor < limit {
                if source[i].key == normalized[cursor].key && !source[i].key.isEmpty {
                    matches.append((i, cursor))
                    j = cursor + 1
                    break
                }
                cursor += 1
            }
        }
        return matches
    }

    private static func tokens(in text: String, baseOffset: Int) -> [SourceTextToken] {
        let ns = text as NSString
        var result: [SourceTextToken] = []
        var index = 0
        let length = ns.length
        while index < length {
            while index < length, isWhitespace(ns.character(at: index)) {
                index += 1
            }
            let start = index
            while index < length, !isWhitespace(ns.character(at: index)) {
                index += 1
            }
            guard index > start else { continue }
            let whole = ns.substring(with: NSRange(location: start, length: index - start))
            let urlToken = isURLToken(whole)
            func trimmable(_ unit: unichar) -> Bool {
                if urlToken, let scalar = UnicodeScalar(unit), "?#&=+~_/".unicodeScalars.contains(scalar) {
                    return false
                }
                return isTrimmedEdge(unit)
            }
            var lower = start
            var upper = index
            while lower < upper, trimmable(ns.character(at: lower)) {
                lower += 1
            }
            while upper > lower, trimmable(ns.character(at: upper - 1)) {
                upper -= 1
            }
            guard upper > lower else { continue }
            let raw = ns.substring(with: NSRange(location: lower, length: upper - lower))
            if !urlToken, ns.character(at: index - 1) == 46, shouldKeepTrailingPeriod(raw) {
                upper = index
            }
            let range = NSRange(location: lower, length: upper - lower)
            let tokenText = ns.substring(with: range)
            let key = key(for: tokenText)
            guard !key.isEmpty else { continue }
            result.append(
                SourceTextToken(
                    text: tokenText,
                    range: UTF16Range(location: baseOffset + lower, length: upper - lower),
                    key: key))
        }
        return result
    }

    private static func isWhitespace(_ unit: unichar) -> Bool {
        guard let scalar = UnicodeScalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func isTrimmedEdge(_ unit: unichar) -> Bool {
        guard let scalar = UnicodeScalar(unit) else { return false }
        let character = Character(scalar)
        guard CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar)
        else { return false }
        return !keepEdgeCharacters.contains(character)
    }

    private static func isURLToken(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("://") || lower.hasPrefix("www.") || (lower.contains("/") && lower.contains("."))
    }

    private static func shouldKeepTrailingPeriod(_ token: String) -> Bool {
        let hasLetter = token.unicodeScalars.contains { CharacterSet.letters.contains($0) }
        let hasDigit = token.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
        let hasLowercase = token.unicodeScalars.contains { CharacterSet.lowercaseLetters.contains($0) }
        return hasLetter && !hasDigit && hasLowercase
    }

    private static func key(for text: String) -> String {
        let folded = text.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: Locale(identifier: "en_US_POSIX"))
        return String(
            folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}
