import Foundation
import Testing
import AmapoaniCore

private struct ReferenceReadingFilter {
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

private struct FilterRandom {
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

@Test func readingFilterMatchesReferenceOn500RandomInputs() {
    let pieces = [
        "a", "Z", "Hello", "Newsletter", "subscribe", "apple", "NOW", "click", "here",
        " ", "  ", "\t", "\n", "\n\n", "★", "#", "•", "+", "😀", "🧑🏽‍💻", "é", "e\u{0301}",
        "\u{00AD}", "\u{FEFF}", "”", "’", "»", "…", "—", ",", ".", "!", "?", "[tip]", "C++"
    ]
    let characterSets = ["", "★", "★ # •", "1+", "🧑🏽‍💻", "★🧑🏽‍💻"]
    let termSets = ["", " apple ", "subscribe now", "[tip]\nx", "click here", "café", "ignore me\nad", "like subscribe", "subscribe"]
    var rng = FilterRandom(seed: 0xF117E2_2026)
    for _ in 0..<500 {
        var source = ""
        for _ in 0..<rng.bound(24) {
            source += pieces[rng.bound(pieces.count)]
        }
        let characters = characterSets[rng.bound(characterSets.count)]
        let terms = termSets[rng.bound(termSets.count)]
        let actual = ReadingFilter(characters: characters, terms: terms).apply(to: source)
        let expected = ReferenceReadingFilter(characters: characters, terms: terms).apply(to: source)
        #expect(actual == expected, "source=\(source.debugDescription) characters=\(characters.debugDescription) terms=\(terms.debugDescription)")
        #expect(ReadingFilter(characters: characters, terms: terms).filter(source).text == actual)
    }
}

@MainActor
@Test func enabledControlsMatchEveryState() {
    let store = InteractionStore()
    #expect(store.viewState.enabledControls == [.microphone, .paste, .speaker])

    store.apply(.expand)
    #expect(store.viewState.enabledControls.contains(.textEditor))
    #expect(!store.viewState.enabledControls.contains(.copy))
    store.apply(.changeDraft(text: "Note", selection: TextRange(location: 4, length: 0)))
    #expect(store.viewState.enabledControls.contains(.copy))
    #expect(store.viewState.enabledControls.contains(.clear))
    store.apply(.collapse)
    #expect(store.viewState.enabledControls == [.microphone, .paste, .speaker, .copy, .clear])

    let dictation = InteractionStore()
    dictation.apply(.startDictation(expanded: false, destination: .none))
    #expect(dictation.viewState.enabledControls.contains(.playPause))
    #expect(dictation.viewState.enabledControls.contains(.stop))
    dictation.apply(.finishDictation)
    #expect(!dictation.viewState.enabledControls.contains(.playPause))
    #expect(dictation.viewState.enabledControls.contains(.stop))
    #expect(!dictation.viewState.enabledControls.contains(.cancel))
    let taskID = dictation.state.activeTaskID!
    dictation.apply(.dictationFailed(taskID: taskID, message: "first", recordingKept: true))
    dictation.apply(.dictationFailed(taskID: taskID, message: "second", recordingKept: true))
    #expect(dictation.viewState.enabledControls.contains(.retry))
    #expect(dictation.viewState.enabledControls.contains(.discard))

    let unkept = InteractionStore()
    unkept.apply(.startDictation(expanded: false, destination: .none))
    unkept.apply(.finishDictation)
    let unkeptTask = unkept.state.activeTaskID!
    unkept.apply(.dictationFailed(taskID: unkeptTask, message: "none", recordingKept: false))
    #expect(unkept.viewState.enabledControls == [.microphone, .paste, .speaker])
    #expect(!unkept.viewState.enabledControls.contains(.retry))
    #expect(!unkept.viewState.enabledControls.contains(.discard))

    let reading = InteractionStore()
    reading.apply(.changeDraft(text: "Notes", selection: TextRange(location: 5, length: 0)))
    reading.apply(.expand)
    reading.apply(.startReading(ReadingRequest(source: .selection, text: "Selected")))
    #expect(reading.viewState.enabledControls.contains(.textEditor))
    #expect(!reading.viewState.enabledControls.contains(.playPause))
    let readTask = reading.state.activeTaskID!
    reading.apply(.readingPlaying(taskID: readTask))
    #expect(reading.viewState.enabledControls.contains(.playPause))
    #expect(reading.viewState.enabledControls.contains(.stop))
    #expect(!reading.viewState.enabledControls.contains(.seek))
    reading.apply(.readingProgress(taskID: readTask, progress: ReadingProgress(elapsedMilliseconds: 10, totalMilliseconds: 100)))
    #expect(reading.viewState.enabledControls.contains(.seek))
    reading.apply(.showFollowAlong)
    #expect(!reading.viewState.enabledControls.contains(.textEditor))
}

@Test func preferencesRoundTripWrites() throws {
    let (defaults, suite) = try makeTestDefaults()
    defer { cleanUpDefaults(defaults, suite: suite) }
    var preferences = Preferences(defaults: defaults)
    preferences.keepLoaded = true
    preferences.idleMinutes = 999
    preferences.readingMinutes = -5
    preferences.dictationMinutes = 0
    preferences.readingVoice = .bella
    preferences.spanishReadingVoice = .dora
    preferences.speechLanguage = .spanish
    preferences.readingSpeedPercent = 175
    preferences.readingPauses = .compressed
    preferences.modelFolder = "/tmp/models"
    preferences.appearance = .dark
    preferences.iconStyle = .rosa
    preferences.microphoneKeyShortcut = true
    preferences.capsulePosition = .topLeft
    preferences.capsuleExpansion = .downward
    preferences.shortcut = .controlShiftSpace
    preferences.enabledEnglishVoices = [.heart, .bella]
    preferences.enabledReadingVoices = [.heart, .alex]
    preferences.downloadedEnglishVoiceFiles = ["/a"]
    preferences.modelSearchLocations = ["/loc"]
    preferences.detachedModels = ["/detached"]
    preferences.capsuleOrigin = CapsuleOrigin(x: 10, y: 20)
    preferences.ownsMicrophoneKeyMapping = true

    let reloaded = Preferences(defaults: defaults)
    #expect(reloaded.keepLoaded == true)
    #expect(reloaded.idleMinutes == 60)
    #expect(reloaded.readingMinutes == 1)
    #expect(reloaded.dictationMinutes == 1)
    #expect(reloaded.readingVoice == .bella)
    #expect(reloaded.spanishReadingVoice == .dora)
    #expect(reloaded.speechLanguage == .spanish)
    #expect(reloaded.readingSpeedPercent == 175)
    #expect(reloaded.readingPauses == .compressed)
    #expect(reloaded.modelFolder == "/tmp/models")
    #expect(reloaded.appearance == .dark)
    #expect(reloaded.iconStyle == .rosa)
    #expect(reloaded.microphoneKeyShortcut == true)
    #expect(reloaded.capsulePosition == .topLeft)
    #expect(reloaded.capsuleExpansion == .downward)
    #expect(reloaded.shortcut == .controlShiftSpace)
    #expect(reloaded.enabledEnglishVoices == [.heart, .bella])
    #expect(reloaded.enabledReadingVoices == [.heart, .alex])
    #expect(reloaded.downloadedEnglishVoiceFiles == ["/a"])
    #expect(reloaded.modelSearchLocations == ["/loc"])
    #expect(reloaded.detachedModels == ["/detached"])
    #expect(reloaded.capsuleOrigin == CapsuleOrigin(x: 10, y: 20))
    #expect(reloaded.ownsMicrophoneKeyMapping == true)
}

@Test func undoHistoryIsBoundedForLargeDrafts() {
    var state = InteractionState()
    let chunk = String(repeating: "x", count: 200_000)
    for _ in 0..<40 {
        let result = reduce(state, .pasteDraft(text: chunk))
        state = result.state
    }
    var undos = 0
    while state.canUndoDraft {
        state = reduce(state, .undoDraft).state
        undos += 1
        #expect(undos <= 200)
    }
    #expect(undos < 40)
}

@Test func textEditingClampsOffsetsInsideCombiningAndSurrogateBoundaries() {
    #expect(TextEditing.clampedOffset(1, in: "😀") == 0)
    #expect(TextEditing.clampedOffset(2, in: "😀") == 2)
    let partial = TextEditing.clampedRange(TextRange(location: 1, length: 1), in: "😀")
    #expect(partial.location == 0 || partial.location == 2)
    #expect(TextEditing.clampedOffset(partial.location, in: "😀") == partial.location)
    #expect(TextEditing.clampedOffset(partial.location + partial.length, in: "😀") == partial.location + partial.length)
}
