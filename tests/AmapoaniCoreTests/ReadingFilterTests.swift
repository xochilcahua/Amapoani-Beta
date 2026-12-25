import Foundation
import Testing
import AmapoaniCore

@Test(arguments: [
    ("  Keep  this \n\nexact. ", "", "", "  Keep  this \n\nexact. "),
    ("Keep ★ # this •", "★ # •", "", "Keep this"),
    ("Sun★rise. 🧑🏽‍💻 Done", "★🧑🏽‍💻", "", "Sun rise. Done"),
    ("Apple apples pineapple Apple_1", "", " apple \n\n", "apples pineapple Apple_1"),
    ("Newsletter: Subscribe NOW\n\nNext section.", "", "subscribe now", "Newsletter: \n\nNext section."),
    ("Keep C++ but drop only x. [tip]", "", "[tip]\nx", "Keep C++ but drop only ."),
    ("C++ ★", "+★", "c++", ""),
    ("Ignore ★ me and ignore AD me.", "★", "ignore me\nad", "and ."),
    ("CAFÉ and cafe and cafe\u{0301}", "", "café", "and cafe and"),
    ("The se\u{00AD}cret is out.", "", "secret", "The is out."),
    ("Some digits A1 1 and symbols 2", "1", "2", "Some digits A and symbols"),
    ("click here and click\nhere", "", "click here", "and click\nhere"),
    ("like\tsubscribe", "", "like subscribe", "")
])
func readingFilterApply(source: String, characters: String, terms: String, expected: String) {
    let result = ReadingFilter(characters: characters, terms: terms).apply(to: source)
    #expect(result == expected)
}

@Test func readingFilterSettingsRoundTrip() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    let empty = ReadingFilter.settings(in: defaults)
    #expect(empty.characters.isEmpty)
    #expect(empty.terms.isEmpty)
    ReadingFilter.save(characters: "★", terms: "first\nsecond", in: defaults)
    let saved = ReadingFilter.settings(in: defaults)
    #expect(saved.characters == "★")
    #expect(saved.terms == "first\nsecond")
    ReadingFilter.save(characters: "", terms: "", in: defaults)
    let cleared = ReadingFilter.settings(in: defaults)
    #expect(cleared.characters.isEmpty)
    #expect(cleared.terms.isEmpty)
}

@Test func readingFilterStoresUnderCurrentKeys() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    defaults.set("★", forKey: "readingSkippedCharacters")
    defaults.set("one\ntwo", forKey: "readingSkippedTerms")
    let settings = ReadingFilter.settings(in: defaults)
    #expect(settings.characters == "★")
    #expect(settings.terms == "one\ntwo")
    ReadingFilter.save(characters: "#", terms: "three", in: defaults)
    #expect(defaults.string(forKey: "readingSkippedCharacters") == "#")
    #expect(defaults.string(forKey: "readingSkippedTerms") == "three")
}

@Test func filteredReadingTextDefaultsToIdentity() {
    let source = "Hello world"
    let filtered = ReadingFilter(characters: "", terms: "").filter(source)
    #expect(filtered.text == source)
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 0, length: 11)) == [TextRange(location: 0, length: 11)])
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 6, length: 5)) == [TextRange(location: 6, length: 5)])
}

@Test func filteredReadingRangesPointBackToOriginalCharacters() {
    let source = "Skip ★ this"
    let filtered = ReadingFilter(characters: "★", terms: "").filter(source)
    #expect(filtered.text == "Skip this")
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 0, length: 4)) == [TextRange(location: 0, length: 4)])
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 5, length: 4)) == [TextRange(location: 7, length: 4)])
    let all = filtered.originalRanges(forOutputRange: TextRange(location: 0, length: 9))
    #expect(all.contains(TextRange(location: 0, length: 4)))
    #expect(all.contains(TextRange(location: 7, length: 4)))
    #expect(!all.contains(TextRange(location: 5, length: 1)))
}

@Test func filteredReadingRangesPointBackAfterTermRemoval() {
    let source = "Newsletter: Subscribe NOW\n\nNext section."
    let filtered = ReadingFilter(characters: "", terms: "subscribe now").filter(source)
    #expect(filtered.text == "Newsletter: \n\nNext section.")
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 0, length: 12)) == [TextRange(location: 0, length: 12)])
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 14, length: 13)) == [TextRange(location: 27, length: 13)])
}

private func outputWords(_ text: String) -> [(word: String, range: AmapoaniCore.TextRange)] {
    var result: [(String, AmapoaniCore.TextRange)] = []
    var startOffset = 0
    var wordStartOffset: Int?
    var wordText = ""
    for character in text {
        let length = character.utf16.count
        if character.isWhitespace {
            if let start = wordStartOffset {
                result.append((wordText, AmapoaniCore.TextRange(location: start, length: startOffset - start)))
                wordStartOffset = nil
                wordText = ""
            }
        } else {
            if wordStartOffset == nil {
                wordStartOffset = startOffset
                wordText = ""
            }
            wordText.append(character)
        }
        startOffset += length
    }
    if let start = wordStartOffset {
        result.append((wordText, AmapoaniCore.TextRange(location: start, length: startOffset - start)))
    }
    return result
}

private func normalizedSourceSlice(_ source: String, _ range: AmapoaniCore.TextRange) -> String {
    let ns = source as NSString
    guard range.location >= 0, range.length >= 0, range.location + range.length <= ns.length else {
        return ""
    }
    return ns.substring(with: NSRange(location: range.location, length: range.length))
        .precomposedStringWithCanonicalMapping
}

@Test func decomposedAccentSentenceMapsEveryWordExactly() {
    let expected = "La canción empezó después de la cena.\nEl año terminó bien."
    let source = ("La canción empezó después de la cena.\nEl año ★ terminó bien.").decomposedStringWithCanonicalMapping
    let filtered = ReadingFilter(characters: "★", terms: "").filter(source)
    #expect(filtered.text == expected)
    for entry in outputWords(filtered.text) {
        let ranges = filtered.originalRanges(forOutputRange: entry.range)
        #expect(ranges.count == 1, "word=\(entry.word) ranges=\(ranges)")
        if ranges.count == 1 {
            #expect(normalizedSourceSlice(source, ranges[0]) == entry.word, "word=\(entry.word) source=\(normalizedSourceSlice(source, ranges[0]))")
        }
    }
}

private struct AccentRandom {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }

    mutating func bound(_ count: Int) -> Int {
        Int(next() % UInt64(count))
    }
}

@Test func randomWordsWithDecomposedAccentsMapExactly() {
    let pieces = [
        "La", "canción", "empezó", "después", "de", "la", "cena.", "El", "año", "terminó", "bien.",
        "café", "niño", "mañana", "😀", "🧑🏽‍💻", "👨‍👩‍👧‍👦", "🇺🇸", "★", "#", "•",
        " ", " ", " ", "\n"
    ].map { $0.decomposedStringWithCanonicalMapping }
    let characterSets = ["★", "★ # •", "★😀", "★#•😀🧑🏽‍💻"]
    let termSets = ["", "cena", "el año", "canción", "mañana"]
    var rng = AccentRandom(seed: 0xACC3E27_2026)
    for caseIndex in 0..<300 {
        var source = ""
        for _ in 0..<(3 + rng.bound(10)) {
            source += pieces[rng.bound(pieces.count)]
        }
        let characters = characterSets[rng.bound(characterSets.count)]
        let terms = termSets[rng.bound(termSets.count)]
        let filter = ReadingFilter(characters: characters, terms: terms)
        let filtered = filter.filter(source)
        #expect(filtered.text == filter.apply(to: source), "case \(caseIndex) source=\(source.debugDescription)")
        for entry in outputWords(filtered.text) {
            let ranges = filtered.originalRanges(forOutputRange: entry.range)
            #expect(ranges.count == 1, "case \(caseIndex) word=\(entry.word) ranges=\(ranges) source=\(source.debugDescription)")
            if ranges.count == 1 {
                #expect(
                    normalizedSourceSlice(source, ranges[0]) == entry.word,
                    "case \(caseIndex) word=\(entry.word) sourceSlice=\(normalizedSourceSlice(source, ranges[0])) source=\(source.debugDescription)"
                )
            }
        }
    }
}

@Test func filteredReadingRangesStayInOriginalBounds() {
    let source = "Hello ★ world"
    let filtered = ReadingFilter(characters: "★", terms: "").filter(source)
    #expect(filtered.text == "Hello world")
    let length = source.utf16.count
    let all = filtered.originalRanges(forOutputRange: TextRange(location: 0, length: filtered.text.utf16.count))
    for range in all {
        #expect(range.location >= 0)
        #expect(range.length >= 0)
        #expect(range.location + range.length <= length)
    }
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 0, length: 0)).isEmpty)
    #expect(filtered.originalRanges(forOutputRange: TextRange(location: 500, length: 5)).isEmpty)
}
