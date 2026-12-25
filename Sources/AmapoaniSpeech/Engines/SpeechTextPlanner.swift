import Foundation
import NaturalLanguage

struct PlannedParagraph: Sendable, Equatable {
    let range: UTF16Range
    let text: String
    let language: SpeechLanguage
}

struct PlannedSentence: Sendable, Equatable {
    let range: UTF16Range
    let text: String
    let language: SpeechLanguage
}

enum SpeechTextPlanner {
    static func paragraphs(in text: String, forcedLanguage: SpeechLanguage? = nil) throws -> [PlannedParagraph] {
        guard !text.isEmpty else { return [] }
        if forcedLanguage == .german {
            throw SpeechError.unsupportedLanguage(SpeechLanguage.german.rawValue)
        }
        let ns = text as NSString
        var result: [PlannedParagraph] = []
        var previous: SpeechLanguage?
        var index = 0
        let length = ns.length
        while index < length {
            let start = index
            while index < length {
                let unit = ns.character(at: index)
                if unit == 10 || unit == 13 {
                    break
                }
                index += 1
            }
            let rawRange = NSRange(location: start, length: index - start)
            if index < length {
                let unit = ns.character(at: index)
                index += 1
                if unit == 13 && index < length && ns.character(at: index) == 10 {
                    index += 1
                }
            }
            guard let trimmed = trim(ns, rawRange) else {
                continue
            }
            let effectiveRange: NSRange
            if trimmed.location + trimmed.length < rawRange.location + rawRange.length,
                rawRange.location + rawRange.length == ns.length
            {
                effectiveRange = NSRange(
                    location: trimmed.location,
                    length: rawRange.location + rawRange.length - trimmed.location)
            } else {
                effectiveRange = trimmed
            }
            guard let paragraphText = substring(ns, effectiveRange) else {
                continue
            }
            guard isSpeakable(paragraphText) else {
                continue
            }
            let language: SpeechLanguage
            if let forcedLanguage {
                language = forcedLanguage
            } else if paragraphText.count < 20, let previous {
                language = previous
            } else {
                language = try detectLanguage(paragraphText)
            }
            let range = UTF16Range(
                location: effectiveRange.location, length: effectiveRange.length)
            result.append(PlannedParagraph(range: range, text: paragraphText, language: language))
            previous = language
        }
        return result
    }

    static func sentences(in paragraph: PlannedParagraph) -> [PlannedSentence] {
        let text = paragraph.text
        let ns = text as NSString
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var ranges: [NSRange] = []
        for tokenRange in tokenizer.tokens(for: text.startIndex..<text.endIndex) {
            let nsRange = NSRange(tokenRange, in: text)
            guard let trimmed = trim(ns, nsRange) else { continue }
            if let last = ranges.last,
                last.location + last.length == trimmed.location
                    || endsWithURLQuestionMark(substring(ns, last) ?? "")
            {
                ranges[ranges.count - 1] = NSRange(
                    location: last.location, length: trimmed.location + trimmed.length - last.location)
            } else {
                ranges.append(trimmed)
            }
        }
        var result: [PlannedSentence] = []
        for trimmed in ranges {
            guard let sentenceText = substring(ns, trimmed), isSpeakable(sentenceText) else {
                continue
            }
            let range = UTF16Range(
                location: paragraph.range.location + trimmed.location, length: trimmed.length)
            result.append(
                PlannedSentence(range: range, text: sentenceText, language: paragraph.language))
        }
        if result.isEmpty {
            result.append(
                PlannedSentence(range: paragraph.range, text: paragraph.text, language: paragraph.language))
        } else if let last = result.last, paragraph.range.upperBound > last.range.upperBound {
            let trailing = substring(
                paragraph.text as NSString,
                NSRange(
                    location: last.range.upperBound - paragraph.range.location,
                    length: paragraph.range.upperBound - last.range.upperBound))
            if trailing?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                result[result.count - 1] = PlannedSentence(
                    range: UTF16Range(
                        location: last.range.location,
                        length: paragraph.range.upperBound - last.range.location),
                    text: last.text,
                    language: last.language)
            }
        }
        return result
    }

    static func clauses(in sentence: PlannedSentence) -> [PlannedSentence] {
        let text = sentence.text
        guard text.count >= 80 else { return [sentence] }
        let ns = text as NSString
        var cuts: [Int] = []
        var index = 0
        let length = ns.length
        while index < length {
            let unit = ns.character(at: index)
            let isPunctuation = unit == 44 || unit == 59 || unit == 58
            if isPunctuation {
                let next = index + 1
                if next < length, let scalar = UnicodeScalar(ns.character(at: next)),
                    CharacterSet.whitespacesAndNewlines.contains(scalar)
                {
                    cuts.append(next)
                }
            }
            index += 1
        }
        guard !cuts.isEmpty else { return [sentence] }
        var starts: [Int] = []
        for cut in cuts where cut > 0 {
            if let last = starts.last, cut <= last { continue }
            starts.append(cut)
        }
        guard !starts.isEmpty else { return [sentence] }
        var result: [PlannedSentence] = []
        var cursor = 0
        for cut in starts {
            let range = NSRange(location: cursor, length: cut - cursor)
            if let trimmed = trim(ns, range), let piece = substring(ns, trimmed), isSpeakable(piece) {
                result.append(
                    PlannedSentence(
                        range: UTF16Range(
                            location: sentence.range.location + trimmed.location,
                            length: trimmed.length),
                        text: piece,
                        language: sentence.language))
            }
            cursor = cut
        }
        let tailRange = NSRange(location: cursor, length: length - cursor)
        if let trimmed = trim(ns, tailRange), let piece = substring(ns, trimmed), isSpeakable(piece) {
            result.append(
                PlannedSentence(
                    range: UTF16Range(
                        location: sentence.range.location + trimmed.location,
                        length: trimmed.length),
                    text: piece,
                    language: sentence.language))
        }
        return result.isEmpty ? [sentence] : result
    }

    private static func endsWithURLQuestionMark(_ text: String) -> Bool {
        guard let token = text.split(whereSeparator: { $0.isWhitespace }).last else { return false }
        let lower = token.lowercased()
        return (lower.contains("://") || lower.hasPrefix("www.")) && lower.hasSuffix("?")
    }

    static func detectLanguage(_ text: String) throws -> SpeechLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let raw = recognizer.dominantLanguage?.rawValue ?? bestHypothesis(recognizer) else {
            return .english
        }
        return try mapLanguage(raw)
    }

    private static func bestHypothesis(_ recognizer: NLLanguageRecognizer) -> String? {
        recognizer.languageHypotheses(withMaximum: 3).max { first, second in
            first.value < second.value
        }?.key.rawValue
    }

    private static func mapLanguage(_ raw: String) throws -> SpeechLanguage {
        let code = raw.split(separator: "-").first.map(String.init)?.lowercased() ?? raw.lowercased()
        switch code {
        case "en": return .english
        case "es": return .spanish
        case "de": throw SpeechError.unsupportedLanguage("de")
        default: throw SpeechError.unsupportedLanguage(code)
        }
    }

    static func isSpeakable(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
        }
    }

    private static func trim(_ ns: NSString, _ range: NSRange) -> NSRange? {
        var start = range.location
        var end = range.location + range.length
        while start < end {
            let unit = ns.character(at: start)
            guard let scalar = UnicodeScalar(unit),
                CharacterSet.whitespacesAndNewlines.contains(scalar)
            else { break }
            start += 1
        }
        while end > start {
            let unit = ns.character(at: end - 1)
            guard let scalar = UnicodeScalar(unit),
                CharacterSet.whitespacesAndNewlines.contains(scalar)
            else { break }
            end -= 1
        }
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    private static func substring(_ ns: NSString, _ range: NSRange) -> String? {
        guard range.location >= 0, range.length > 0, range.location + range.length <= ns.length else {
            return nil
        }
        return ns.substring(with: range)
    }
}
