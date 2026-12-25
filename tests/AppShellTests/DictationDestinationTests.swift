import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
@testable import AmapoaniFeatures

@MainActor
private final class WordsCapsule: CapsulePresenting {
    var isKeyWindow = false

    func render(_ state: CapsuleViewState) {}
    func updateMenu(_ menu: ShellMenuState) {}
    func show(place: Bool) {}
    func hide() {}
    func focusPanel() {}
    func focusEditorIfEditable() {}
    func applyAppearance(_ appearance: AppearancePreference) {}
    func refreshBrandIcon() {}
    func resetPosition() {}
}

@MainActor
private final class WordsShortcuts: ShellShortcuts {
    var summon: (@MainActor @Sendable () -> Void)?
    var microphone: (@MainActor @Sendable () -> Void)?

    func setHandlers(
        summon: @escaping @MainActor @Sendable () -> Void,
        microphone: @escaping @MainActor @Sendable () -> Void
    ) {
        self.summon = summon
        self.microphone = microphone
    }
    func bindSummon(option: Int) -> Bool { true }
    func bindMicrophone(_ enabled: Bool) -> Bool { true }
    func unbindAll() {}
}

@MainActor
private final class WordsSelection: ShellSelection {
    let owner: InvocationDestinationOwner

    init(_ owner: InvocationDestinationOwner) { self.owner = owner }

    func readSelection() async -> SelectionReading { .empty }
    func captureDestination() async -> DestinationCapture {
        await owner.captureDestination()
    }
    func captureDestination(for invocationID: InvocationID) async -> DestinationCapture {
        await owner.captureDestination(for: invocationID.rawValue)
    }
}

extension FakeDestinationDeliverer {
    fileprivate func focus(_ name: String) {
        captureResult = Self.verifiedCapture(named: name)
    }
}

enum Start: String, CaseIterable, Sendable {
    case otherApp, smallCapsule, expandedElsewhere, expandedWithKeyboard

    var expanded: Bool { self == .expandedElsewhere || self == .expandedWithKeyboard }
    var keyboard: Bool { self == .smallCapsule || self == .expandedWithKeyboard }
    var keepsWordsInDraft: Bool { self == .expandedWithKeyboard }
    var app: String { keyboard ? "Notes" : "Mail" }
}

enum Stop: String, CaseIterable, Sendable {
    case controlD, escape, stopButton, summon, microphoneKey, hide, quit, timeLimit
}

struct Way: Sendable, CustomTestStringConvertible {
    let start: Start
    let toggles: Int
    let stop: Stop

    var testDescription: String { "\(start) toggles \(toggles) \(stop)" }

    var expandedAtStop: Bool { start.expanded != !toggles.isMultiple(of: 2) }

    static let all: [Way] = Start.allCases.flatMap { start in
        (0...2).flatMap { toggles in
            Stop.allCases.map { Way(start: start, toggles: toggles, stop: $0) }
        }
    }
}

private let earlier = "Earlier."
private let spoken = "Final words"

@MainActor
private final class WordsHarness {
    let capture = FakeDictationCapture()
    let transcriber = ScriptedSpeechTranscriber(
        defaultResult: TranscriptionResult(text: spoken, words: []))
    let fields = FakeDestinationDeliverer(
        captureResult: FakeDestinationDeliverer.verifiedCapture(named: "Notes"))
    let dictationClock = ManualDictationClock()
    let capsule = WordsCapsule()
    let shortcuts = WordsShortcuts()
    let terminator = FakeAppTerminator()
    let suiteName = "local.amapoani.tests.words.\(UUID().uuidString)"
    let defaults: UserDefaults
    let shell: AppShell

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        let preferences = defaults
        let capsule = capsule
        let owner = InvocationDestinationOwner(
            deliverer: fields,
            capsuleHoldsKeyboard: { capsule.isKeyWindow })
        let coordinator = DictationCoordinator(
            transcriber: transcriber,
            capture: capture,
            deliverer: owner,
            clock: dictationClock,
            language: { .english },
            microphonePermission: { true })
        shell = AppShell(dependencies: AppShellDependencies(
            reading: FakeReadingCoordinator(),
            readingPreparation: ReadingRequestPreparer(
                settings: { ReadingSettings.load(from: preferences) }),
            dictation: coordinator,
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: WordsSelection(owner),
            shortcuts: shortcuts,
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: FakeSettingsPresenter(),
            capsule: capsule,
            statusMenu: FakeStatusMenuPresenter(),
            terminator: terminator,
            defaults: defaults,
            configuration: AppShellConfiguration(modelsReady: true)
        ))
    }

    isolated deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    var state: InteractionState { shell.store.state }
    var draft: String { state.draft }

    func waitUntil(_ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return await condition()
    }

    func open() async {
        shell.start()
        _ = await waitUntil { await fields.captureCount >= 1 }
        for _ in 0..<50 {
            await Task.yield()
        }
    }

    func type(_ text: String, cursor: Int? = nil) {
        shell.handle(.changeDraft(
            text: text,
            selection: TextRange(location: cursor ?? text.utf16.count, length: 0)))
    }

    func begin(_ start: Start, draft text: String = earlier) async throws {
        await open()
        if !text.isEmpty {
            type(text)
        }
        if start.expanded {
            shell.handle(.expand)
        }
        capsule.isKeyWindow = start.keyboard
        if !start.keyboard {
            await fields.focus("Mail")
        }
        try await record(start)
        capture.emit([Float](repeating: 0.4, count: 16_000))
    }

    func record(_ start: Start) async throws {
        press(.dictate)
        try #require(await waitUntil {
            let asked = await fields.captureCount
            return capture.isRecording
                && (start.keyboard || (asked >= 2 && state.dictation?.destination.isVerified == true))
        })
    }

    func press(_ key: CapsuleToggleKey) {
        if capsule.isKeyWindow {
            shell.handlePanelKey(key)
            return
        }
        switch key {
        case .dictate: shell.handleGlobalCommand(.dictate)
        case .read: shell.handleGlobalCommand(.read)
        case .toggleDraft: shell.handleGlobalCommand(.toggleDraft)
        case .escape: shell.handleGlobalEscape()
        }
    }

    func segment(_ text: String) async throws {
        await transcriber.setDefaultResult(TranscriptionResult(text: text, words: []))
        let before = await transcriber.requestCount()
        capture.emit([Float](repeating: 0.4, count: 16_000))
        capture.emit([Float](repeating: 0, count: 8_000))
        let arrived = await waitUntil {
            dictationClock.advance(milliseconds: 50)
            await Task.yield()
            return await transcriber.requestCount() > before
                && (draft + (state.dictation?.pendingText ?? "")).contains(text)
        }
        try #require(arrived)
    }

    func remaining(_ text: String) async {
        await transcriber.setDefaultResult(TranscriptionResult(text: text, words: []))
        capture.emit([Float](repeating: 0.4, count: 16_000))
    }

    func stop(_ stop: Stop) throws {
        switch stop {
        case .controlD: press(.dictate)
        case .escape: press(.escape)
        case .stopButton: shell.handle(.finishDictation)
        case .summon: shortcuts.summon?()
        case .microphoneKey: shortcuts.microphone?()
        case .hide: shell.handle(.hide)
        case .quit: _ = shell.handleTerminationRequest()
        case .timeLimit: capture.simulateTimeLimit()
        }
    }

    func finished() async throws {
        let done = await waitUntil { state.dictation == nil }
        try #require(done, "dictation still \(String(describing: state.dictation?.phase))")
    }

    func delivered() async -> [String] { await fields.deliveredTexts }
    func apps() async -> [String] {
        await fields.deliveredDestinations.compactMap(\.application.localizedName)
    }
}

private func count(_ marker: String, in text: String) -> Int {
    text.components(separatedBy: marker).count - 1
}

enum Failure: String, CaseIterable, Sendable {
    case fieldChanged, appGone, insertionFailed, insertionUnconfirmed
}

struct FailureWay: Sendable, CustomTestStringConvertible {
    let start: Start
    let toggles: Int
    let failure: Failure

    var testDescription: String { "\(start) toggles \(toggles) \(failure)" }

    static let all: [FailureWay] = [Start.otherApp, .smallCapsule, .expandedElsewhere].flatMap { start in
        (0...2).flatMap { toggles in
            Failure.allCases.map { FailureWay(start: start, toggles: toggles, failure: $0) }
        }
    }
}

extension FakeDestinationDeliverer {
    fileprivate func fail(_ failure: Failure) {
        switch failure {
        case .fieldChanged: checkResult = .destinationChanged
        case .appGone: checkResult = .unavailable
        case .insertionFailed: deliveryResult = .failed(.destinationChanged)
        case .insertionUnconfirmed: deliveryResult = .unverified
        }
    }
}

@MainActor
private func undoAndRedoKeepTheDraftRight(
    _ harness: WordsHarness, marker: String, expected: Int, forbidden: [String] = []
) {
    let final = harness.draft
    var undos = 0
    var seen: [String] = []
    while undos < 12 {
        let before = harness.draft
        harness.shell.handle(.undoDraft)
        if harness.draft == before { break }
        undos += 1
        seen.append(harness.draft)
    }
    for _ in 0..<undos {
        harness.shell.handle(.redoDraft)
        seen.append(harness.draft)
    }
    #expect(harness.draft == final, "redo after \(undos) undos")
    for text in seen {
        #expect(count(marker, in: text) <= expected, "\(text)")
        for word in forbidden {
            #expect(!text.contains(word), "\(word) came back in \(text)")
        }
    }
}

struct EditWay: Sendable, CustomTestStringConvertible {
    let start: Start
    let toggles: Int
    let stop: Stop

    var testDescription: String { "\(start) toggles \(toggles) \(stop)" }

    static let all: [EditWay] = [Start.otherApp, .smallCapsule, .expandedElsewhere].flatMap { start in
        [0, 1, 2].flatMap { toggles in
            [Stop.controlD, .escape, .timeLimit].map { EditWay(start: start, toggles: toggles, stop: $0) }
        }
    }
}

private let first = "Áwords inside ñandú 😀"
private let edited = "Éwords changed ñandú 🎉"

@MainActor
private func editTheDictatedWords(_ harness: WordsHarness) async throws {
    if !harness.state.isExpanded {
        harness.shell.handle(.expand)
    }
    harness.capsule.isKeyWindow = true
    try await harness.segment(first)
    #expect(harness.draft == "Alpha \(first) Omega")
    harness.type("Alpha \(edited) Omega", cursor: "Alpha \(edited)".utf16.count)
    harness.type("Typed Alpha \(edited) Omega", cursor: 6)
    harness.type("Typed Alpha \(edited) Omega apart")
}

@MainActor
private func beginBetweenEarlierWords(_ harness: WordsHarness, _ start: Start) async throws {
    await harness.open()
    harness.type("Alpha Omega", cursor: 5)
    if start.expanded {
        harness.shell.handle(.expand)
    }
    harness.capsule.isKeyWindow = start.keyboard
    if !start.keyboard {
        await harness.fields.focus("Mail")
    }
    try await harness.record(start)
}

@Suite(.serialized)
@MainActor
struct DictationDestinationTests {
    @Test(arguments: Way.all)
    func theWordsGoWhereTheDictationStartedExactlyOnce(_ way: Way) async throws {
        let harness = WordsHarness()
        try await harness.begin(way.start)
        for _ in 0..<way.toggles {
            harness.press(.toggleDraft)
        }
        #expect(harness.state.isExpanded == way.expandedAtStop)
        try harness.stop(way.stop)
        try await harness.finished()
        if way.start.keepsWordsInDraft {
            #expect(await harness.delivered() == [])
            #expect(harness.draft == "\(earlier) \(spoken)")
        } else {
            #expect(await harness.delivered() == [spoken])
            #expect(await harness.apps() == [way.start.app])
            #expect(harness.draft == earlier)
            if way.stop == .quit {
                #expect(harness.shell.handleTerminationRequest())
            } else if way.stop != .hide && way.stop != .summon && way.stop != .microphoneKey {
                #expect(harness.state.isVisible)
                #expect(harness.state.isExpanded == way.expandedAtStop)
            }
        }
    }

    @Test(arguments: FailureWay.all)
    func afterAFailureTheWordsAreInTheDraftExactlyOnce(_ way: FailureWay) async throws {
        let harness = WordsHarness()
        await harness.fields.fail(way.failure)
        try await harness.begin(way.start)
        for _ in 0..<way.toggles {
            harness.press(.toggleDraft)
        }
        try harness.stop(.controlD)
        try await harness.finished()
        #expect(harness.draft == "\(earlier) \(spoken)")
        #expect(harness.state.isExpanded)
        #expect(await harness.delivered().count <= 1)
        undoAndRedoKeepTheDraftRight(harness, marker: spoken, expected: 1)
        harness.shell.handle(.undoDraft)
        #expect(harness.draft.contains(earlier))
        harness.shell.handle(.redoDraft)
        #expect(harness.draft == "\(earlier) \(spoken)")
    }

    @Test(arguments: Start.allCases, [0, 1, 2])
    func undoAndRedoAfterSuccessNeverBringBackInsertedWords(start: Start, toggles: Int) async throws {
        let harness = WordsHarness()
        try await harness.begin(start)
        if start.expanded {
            try await harness.segment("Early part")
            await harness.remaining(spoken)
        }
        for _ in 0..<toggles {
            harness.press(.toggleDraft)
        }
        try harness.stop(.controlD)
        try await harness.finished()
        if start.keepsWordsInDraft {
            #expect(await harness.delivered() == [])
            #expect(harness.draft == "\(earlier) Early part \(spoken)")
            undoAndRedoKeepTheDraftRight(harness, marker: "Early part", expected: 1)
        } else {
            #expect(await harness.delivered() == [start.expanded ? "Early part \(spoken)" : spoken])
            #expect(harness.draft == earlier)
            undoAndRedoKeepTheDraftRight(
                harness, marker: earlier, expected: 1, forbidden: ["Early part", spoken])
        }
    }

    @Test(arguments: EditWay.all)
    func editedWordsAreInsertedAndEveryOtherWordStays(_ way: EditWay) async throws {
        let harness = WordsHarness()
        try await beginBetweenEarlierWords(harness, way.start)
        try await editTheDictatedWords(harness)
        for _ in 0..<way.toggles {
            harness.press(.toggleDraft)
        }
        await harness.remaining("último 🌮")
        try harness.stop(way.stop)
        try await harness.finished()
        #expect(await harness.delivered() == ["\(edited) último 🌮"])
        #expect(await harness.apps() == [way.start.app])
        #expect(harness.draft == "Typed Alpha Omega apart")
        undoAndRedoKeepTheDraftRight(
            harness, marker: "Alpha", expected: 1, forbidden: ["words", "último", "🎉", "😀"])
    }

    @Test(arguments: [Start.otherApp, .smallCapsule, .expandedElsewhere], Failure.allCases)
    func aFailedInsertionKeepsTheEditedWordsInPlaceOnce(start: Start, failure: Failure) async throws {
        let harness = WordsHarness()
        await harness.fields.fail(failure)
        try await beginBetweenEarlierWords(harness, start)
        try await editTheDictatedWords(harness)
        await harness.remaining("último 🌮")
        try harness.stop(.controlD)
        try await harness.finished()
        #expect(count("changed", in: harness.draft) == 1)
        #expect(count("último", in: harness.draft) == 1)
        #expect(count("inside", in: harness.draft) == 0)
        #expect(harness.draft == "Typed Alpha \(edited) último 🌮 Omega apart")
        undoAndRedoKeepTheDraftRight(harness, marker: "changed", expected: 1)
    }

    @Test(arguments: [Start.otherApp, .smallCapsule, .expandedElsewhere])
    func deletingEveryDictatedWordInsertsNothing(start: Start) async throws {
        let harness = WordsHarness()
        try await beginBetweenEarlierWords(harness, start)
        if !harness.state.isExpanded {
            harness.shell.handle(.expand)
        }
        harness.capsule.isKeyWindow = true
        try await harness.segment("gone soon")
        harness.type("Alpha Omega", cursor: 5)
        await harness.remaining("")
        await harness.transcriber.setDefaultResult(TranscriptionResult(text: "", words: []))
        try harness.stop(.controlD)
        try await harness.finished()
        #expect(await harness.delivered() == [])
        #expect(harness.draft == "Alpha Omega")
    }

    @Test(arguments: Start.allCases, [0, 1])
    func wordReplacementStillAppliesWhereverTheWordsGo(start: Start, toggles: Int) async throws {
        let harness = WordsHarness()
        DictationReplacements([DictationReplacement(say: "hello", write: "¡olé! 🎸")])
            .save(to: harness.defaults)
        try await harness.begin(start)
        if start.expanded {
            try await harness.transcriber.setDefaultResult(TranscriptionResult(text: "hello", words: []))
            harness.capture.emit([Float](repeating: 0, count: 8_000))
            try #require(await harness.waitUntil {
                harness.dictationClock.advance(milliseconds: 50)
                return harness.draft.contains("olé")
            })
        }
        for _ in 0..<toggles {
            harness.press(.toggleDraft)
        }
        await harness.remaining("hello")
        try harness.stop(.controlD)
        try await harness.finished()
        let words = start.expanded ? "¡olé! 🎸 ¡olé! 🎸" : "¡olé! 🎸"
        if start.keepsWordsInDraft {
            #expect(harness.draft == "\(earlier) \(words)")
        } else {
            #expect(await harness.delivered() == [words])
            #expect(harness.draft == earlier)
        }
    }

    @Test(arguments: Start.allCases, [0, 1, 2])
    func retryingAFailedTranscriptionStillGoesToTheRightPlaceOnce(start: Start, toggles: Int) async throws {
        let harness = WordsHarness()
        await harness.transcriber.setError(.engineFailure("broken"))
        try await harness.begin(start)
        for _ in 0..<toggles {
            harness.press(.toggleDraft)
        }
        try harness.stop(.controlD)
        try #require(await harness.waitUntil { harness.state.dictation?.phase == .failed })
        #expect(await harness.delivered() == [])
        #expect(harness.draft == earlier)
        await harness.transcriber.setError(nil)
        harness.shell.handle(.retryDictation)
        try await harness.finished()
        if start.keepsWordsInDraft {
            #expect(await harness.delivered() == [])
            #expect(harness.draft == "\(earlier) \(spoken)")
        } else {
            #expect(await harness.delivered() == [spoken])
            #expect(await harness.apps() == [start.app])
            #expect(harness.draft == earlier)
        }
    }

    @Test(arguments: [Start.otherApp, .smallCapsule, .expandedElsewhere], [0, 1])
    func escapeWhileFinishingKeepsTheCapsuleOpenWhenTheFieldCannotBeUsed(
        start: Start, toggles: Int
    ) async throws {
        let harness = WordsHarness()
        await harness.fields.configure(capture: .unavailable)
        await harness.open()
        harness.type(earlier)
        if start.expanded {
            harness.shell.handle(.expand)
        }
        harness.capsule.isKeyWindow = start.keyboard
        harness.press(.dictate)
        try #require(await harness.waitUntil {
            harness.capture.isRecording
                && harness.state.dictation?.destination == .unavailable
        })
        harness.capture.emit([Float](repeating: 0.4, count: 16_000))
        for _ in 0..<toggles {
            harness.press(.toggleDraft)
        }
        harness.press(.dictate)
        harness.capsule.isKeyWindow = true
        try #require(harness.state.dictation?.phase == .finishing)
        harness.press(.escape)
        try await harness.finished()
        #expect(harness.state.isVisible)
        #expect(harness.state.isExpanded)
        #expect(harness.draft == "\(earlier) \(spoken)")
        #expect(await harness.delivered() == [])
    }
}
