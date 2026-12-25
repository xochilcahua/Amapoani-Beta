import Foundation
import NaturalLanguage
import AmapoaniCore
import AmapoaniSpeech

enum ReadingLanguageFailure: Error, Equatable {
    case unsupported(String)

    var code: String {
        switch self {
        case .unsupported(let value): return value
        }
    }
}

enum ReadingLanguageDetector {
    static func primary(in text: String) throws -> CoreSpeechLanguage {
        if let code = clearUnsupportedCode(in: text) {
            if let language = clearSentenceLanguage(in: text) {
                return language
            }
            throw ReadingLanguageFailure.unsupported(code)
        }
        return spokenLanguage(in: text, previous: nil)
    }

    static func phrase(
        _ text: String,
        previous: CoreSpeechLanguage?,
        primary: CoreSpeechLanguage
    ) -> CoreSpeechLanguage {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 20, let previous {
            return previous
        }
        let sample = String(text.prefix(4_096))
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 8)
        let topCode = hypotheses.max { $0.value < $1.value }?.key.rawValue
            .split(separator: "-")
            .first
            .map { String($0).lowercased() } ?? ""
        if !topCode.isEmpty, topCode != "en", topCode != "es", topCode != "und" {
            return previous ?? primary
        }
        return spokenLanguage(in: text, previous: previous)
    }

    static func clearUnsupportedCode(in text: String) -> String? {
        let sample = String(text.prefix(4_096))
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 8)
        let top = hypotheses.max { $0.value < $1.value }
        let topCode = top?.key.rawValue
            .split(separator: "-")
            .first
            .map { String($0).lowercased() } ?? ""
        guard !topCode.isEmpty, topCode != "en", topCode != "es", topCode != "und" else {
            return nil
        }
        let topValue = top?.value ?? 0
        let english = hypotheses[.english] ?? 0
        let spanish = hypotheses[.spanish] ?? 0
        let clear = letterWordCount(in: text) >= 4
            && topValue >= 0.85
            && english < 0.10
            && spanish < 0.10
            && !looksLikeNamesOrAddress(text)
        return clear ? topCode : nil
    }

    static func clearSentenceLanguage(in text: String) -> CoreSpeechLanguage? {
        let sample = String(text.prefix(4_096))
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = sample
        let recognizer = NLLanguageRecognizer()
        var english = 0
        var spanish = 0
        tokenizer.enumerateTokens(in: sample.startIndex..<sample.endIndex) { range, _ in
            let sentence = String(sample[range])
            let words = letterWordCount(in: sentence)
            guard words >= 4, !looksLikeNamesOrAddress(sentence, share: 0.5) else { return true }
            recognizer.reset()
            recognizer.processString(sentence)
            let hypotheses = recognizer.languageHypotheses(withMaximum: 8)
            if hypotheses[.english] ?? 0 >= 0.85 {
                english += words
            } else if hypotheses[.spanish] ?? 0 >= 0.85 {
                spanish += words
            }
            return true
        }
        let supported = english + spanish
        guard supported > 0, supported * 2 >= letterWordCount(in: sample) else { return nil }
        return spanish > english ? .spanish : .english
    }

    static func spokenLanguage(
        in text: String,
        previous: CoreSpeechLanguage?
    ) -> CoreSpeechLanguage {
        let sample = String(text.prefix(4_096))
        let trimmed = sample
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .lowercased()
        if [
            "hola", "gracias", "buenos días", "buenas tardes", "buenas noches",
        ].contains(trimmed) {
            return .spanish
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 8)
        let top = hypotheses.max { $0.value < $1.value }
        let topCode = top?.key.rawValue
            .split(separator: "-")
            .first
            .map { String($0).lowercased() } ?? ""
        if !topCode.isEmpty, topCode != "en", topCode != "es", topCode != "und",
           let previous {
            return previous
        }
        let spanish = hypotheses[.spanish] ?? 0
        let alternative = hypotheses
            .filter { $0.key != .spanish }
            .values
            .max() ?? 0
        let threshold = sample.contains(where: { "¿¡".contains($0) }) ? 0.35 : 0.60
        if spanish >= threshold && spanish > alternative {
            return .spanish
        }
        return .english
    }

    static func letterWordCount(in text: String) -> Int {
        let sample = String(text.prefix(4_096))
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = sample
        var count = 0
        tokenizer.enumerateTokens(in: sample.startIndex..<sample.endIndex) { tokenRange, _ in
            if sample[tokenRange].unicodeScalars.contains(where: {
                CharacterSet.letters.contains($0)
            }) {
                count += 1
            }
            return true
        }
        return count
    }

    static func looksLikeNamesOrAddress(_ text: String, share: Double = 0.6) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace).filter { token in
            token.unicodeScalars.contains { CharacterSet.letters.contains($0) }
        }
        guard !words.isEmpty else { return false }
        let capitalized = words.filter { word in
            word.unicodeScalars.first.map {
                CharacterSet.uppercaseLetters.contains($0)
            } ?? false
        }
        return Double(capitalized.count) / Double(words.count) >= share
    }
}

struct ReadingPhrase: Equatable, Sendable {
    let text: String
    let range: AmapoaniCore.TextRange
    let endsParagraph: Bool
    let offsets: [Int]

    func mapRange(_ range: UTF16Range) -> AmapoaniCore.TextRange? {
        guard range.location >= 0, range.length >= 0 else { return nil }
        let upper = range.location + range.length
        guard upper < offsets.count else { return nil }
        let start = offsets[range.location]
        let end = offsets[upper]
        guard end >= start else { return nil }
        return AmapoaniCore.TextRange(location: start, length: end - start)
    }
}

enum ReadingPhraseSplitter {
    static func split(_ source: String, language: CoreSpeechLanguage) -> [ReadingPhrase] {
        plans(source, language: language).compactMap { materialize($0, in: source) }
    }

    static func plans(_ source: String, language: CoreSpeechLanguage) -> [ReadingPhrasePlan] {
        guard !source.isEmpty else { return [] }
        var result: [ReadingPhrasePlan] = []
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = source
        tokenizer.setLanguage(language == .spanish ? .spanish : .english)

        func divide(_ range: Range<String.Index>) {
            var start = range.lowerBound
            while start < range.upperBound {
                let limit = source.index(start, offsetBy: 280, limitedBy: range.upperBound)
                    ?? range.upperBound
                var end = limit
                if limit < range.upperBound {
                    let tailStart = source.index(start, offsetBy: 120)
                    let tail = source[tailStart..<limit]
                    let clauseEnd = tail.indices.last { index in
                        ",;:—".contains(source[index])
                            && source[source.index(after: index)].isWhitespace
                    }
                    if let split = clauseEnd ?? tail.lastIndex(where: \.isWhitespace) {
                        end = source.index(after: split)
                    }
                }
                let part = start..<end
                start = end
                guard let last = source[part].lastIndex(where: { !$0.isWhitespace }) else {
                    continue
                }
                let gap = source[source.index(after: last)...].prefix(while: \.isWhitespace)
                let paragraph = gap.endIndex != source.endIndex
                    && (gap.contains("\u{2029}")
                        || gap.lazy.filter(\.isNewline).prefix(2).count == 2)
                if let plan = makePlan(source, part: part, endsParagraph: paragraph) {
                    result.append(plan)
                }
            }
        }

        var start = source.startIndex
        tokenizer.enumerateTokens(in: start..<source.endIndex) { tokenRange, _ in
            divide(start..<tokenRange.upperBound)
            start = tokenRange.upperBound
            return true
        }
        divide(start..<source.endIndex)
        return result
    }

    static func materialize(_ plan: ReadingPhrasePlan, in source: String) -> ReadingPhrase? {
        let ns = source as NSString
        guard plan.range.location >= 0,
              plan.range.length > 0,
              plan.range.location + plan.range.length <= ns.length else { return nil }
        let piece = ns.substring(
            with: NSRange(location: plan.range.location, length: plan.range.length))
        var sourceOffset = plan.range.location
        var cleaned = String.UnicodeScalarView()
        var offsets: [Int] = [plan.range.location]
        for scalar in piece.unicodeScalars {
            let value = scalar.value
            let length = value > 0xFFFF ? 2 : 1
            if value == 0 || value == 0x00AD || value == 0xFEFF {
                sourceOffset += length
                continue
            }
            cleaned.append(scalar)
            for unit in 1...length {
                offsets.append(sourceOffset + unit)
            }
            sourceOffset += length
        }
        let text = String(cleaned)
        guard !text.isEmpty else { return nil }
        let rangeStart = offsets.first ?? plan.range.location
        let rangeEnd = offsets.last ?? rangeStart
        return ReadingPhrase(
            text: text,
            range: AmapoaniCore.TextRange(location: rangeStart, length: rangeEnd - rangeStart),
            endsParagraph: plan.endsParagraph,
            offsets: offsets
        )
    }

    private static func makePlan(
        _ source: String,
        part: Range<String.Index>,
        endsParagraph: Bool
    ) -> ReadingPhrasePlan? {
        var start = part.lowerBound
        var end = part.upperBound
        while start < end, source[start].isWhitespace {
            start = source.index(after: start)
        }
        while end > start {
            let before = source.index(before: end)
            if source[before].isWhitespace {
                end = before
            } else {
                break
            }
        }
        guard start < end else { return nil }
        let range = NSRange(start..<end, in: source)
        guard range.length > 0 else { return nil }
        return ReadingPhrasePlan(range: range, endsParagraph: endsParagraph)
    }
}

struct ReadingPhrasePlan: Equatable, Sendable {
    let range: NSRange
    let endsParagraph: Bool
}
