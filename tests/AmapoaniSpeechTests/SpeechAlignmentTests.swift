import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Source text alignment")
struct SpeechAlignmentTests {
    @Test("Expanded numbers map back to visible source characters")
    func englishNumbers() {
        let source = "The budget is now $2,450, about 12% more than last year."
        let normalized =
            "The budget is now two thousand four hundred and fifty dollars, about twelve percent more than last year."
        let words = SourceTextAligner.align(source: source, normalized: normalized)
        let texts = words.compactMap { $0.range.substring(in: source) }
        #expect(texts.contains("$2,450"))
        #expect(texts.contains("12%"))
        #expect(words.contains { $0.range.substring(in: source) == "$2,450" && $0.normalizedRange.count == 7 })
        #expect(words.contains { $0.range.substring(in: source) == "12%" && $0.normalizedRange.count == 2 })
        Self.expectOrdered(words, source: source)
        let normalizedCount = SourceTextAligner.normalizedTokens(in: normalized).count
        #expect(words.last?.normalizedRange.upperBound == normalizedCount)
        #expect(words.reduce(0) { $0 + $1.normalizedRange.count } == normalizedCount)
    }

    @Test("Times, ordinals and percent map to visible source text")
    func timeAndOrdinal() {
        let source = "The meeting moved to March 14th at 3:30 PM, about 12% more."
        let normalized =
            "The meeting moved to march fourteenth at three thirty PM, about twelve percent more."
        let words = SourceTextAligner.align(source: source, normalized: normalized)
        let texts = words.compactMap { $0.range.substring(in: source) }
        #expect(texts.contains("14th"))
        #expect(texts.contains("3:30"))
        #expect(texts.contains("PM"))
        #expect(texts.contains("12%"))
        let timeRange = UTF16Range((source as NSString).range(of: "3:30"))
        let timeTexts = words.filter { $0.range.intersection(timeRange) != nil }
        #expect(timeTexts.contains { $0.range.substring(in: source) == "3:30" })
        Self.expectOrdered(words, source: source)
        let normalizedCount = SourceTextAligner.normalizedTokens(in: normalized).count
        #expect(words.last?.normalizedRange.upperBound == normalizedCount)
    }

    @Test("Spanish expansions map back to source characters")
    func spanishNumbers() {
        let source =
            "La reunión se cambió al 14 de marzo a las 3:30 de la tarde, y el presupuesto ahora es de 2450 dólares, un 12% más que el año pasado."
        let normalized =
            "La reunión se cambió al catorce de marzo a las tres y media de la tarde, y el presupuesto ahora es de dos mil cuatrocientos cincuenta dólares, un doce por ciento más que el año pasado."
        let words = SourceTextAligner.align(source: source, normalized: normalized)
        let texts = words.compactMap { $0.range.substring(in: source) }
        #expect(texts.contains("14"))
        #expect(texts.contains("3:30"))
        #expect(texts.contains("2450"))
        #expect(texts.contains("12%"))
        #expect(words.contains { $0.range.substring(in: source) == "2450" && $0.normalizedRange.count == 4 })
        Self.expectOrdered(words, source: source)
        let normalizedCount = SourceTextAligner.normalizedTokens(in: normalized).count
        #expect(words.last?.normalizedRange.upperBound == normalizedCount)
    }

    @Test("Ranges account for UTF-16 surrogate pairs and base offsets")
    func utf16Offsets() {
        let prefix = "😀 "
        let sentence = "It is $2,450 now."
        let source = prefix + sentence
        let normalized = "It is two thousand four hundred and fifty dollars now."
        let words = SourceTextAligner.align(
            source: sentence,
            baseOffset: prefix.utf16.count,
            normalized: normalized)
        #expect(words.contains { $0.range.substring(in: source) == "$2,450" })
        for word in words {
            #expect(word.range.isValid(in: source))
            #expect(word.range.substring(in: source) == word.text)
            #expect(word.range.location >= prefix.utf16.count)
        }
        Self.expectOrdered(words, source: source)
    }

    @Test("Identical text keeps a word-for-word mapping")
    func identityMapping() {
        let text = "The quick brown fox jumps over the lazy dog."
        let words = SourceTextAligner.align(source: text, normalized: text)
        #expect(words.count == 9)
        #expect(words.map(\.text) == ["The", "quick", "brown", "fox", "jumps", "over", "the", "lazy", "dog."])
        Self.expectOrdered(words, source: text)
    }

    static func expectOrdered(_ words: [AlignedSourceWord], source: String) {
        var previousUpper = 0
        for word in words {
            #expect(word.range.isValid(in: source))
            #expect(word.range.location >= previousUpper)
            #expect(word.range.length > 0)
            #expect(word.normalizedRange.count > 0)
            previousUpper = word.range.upperBound
        }
    }
}

extension UTF16Range {
    func intersection(_ other: UTF16Range) -> UTF16Range? {
        let lower = max(location, other.location)
        let upper = min(upperBound, other.upperBound)
        guard lower < upper else { return nil }
        return UTF16Range(location: lower, length: upper - lower)
    }
}
