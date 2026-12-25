import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
@testable import AmapoaniFeatures

@MainActor
private final class RoundCapsule: CapsulePresenting {
    var isKeyWindow = false
    var visibleOverride: Bool?
    private var onScreen = false
    var isPanelVisible: Bool? { visibleOverride ?? onScreen }
    var focusCount = 0
    var releaseCount = 0
    var globalCommands: Set<CapsuleCommand> = []

    func render(_ state: CapsuleViewState) {}
    func updateMenu(_ menu: ShellMenuState) {}
    func show(place: Bool) {
        onScreen = true
        visibleOverride = nil
    }
    func hide() {
        onScreen = false
        visibleOverride = nil
    }
    func releaseKeyboard() { releaseCount += 1 }
    func focusPanel() { focusCount += 1 }
    func focusEditorIfEditable() { focusCount += 1 }
    func applyAppearance(_ appearance: AppearancePreference) {}
    func refreshBrandIcon() {}
    func resetPosition() {}
    func setGlobalCommands(_ commands: Set<CapsuleCommand>) { globalCommands = commands }
}

private struct Binding: Equatable {
    let key: String
    let modifier: CapsuleModifier
}

@MainActor
private final class RoundShortcuts: ShellShortcuts {
    var summon: (@MainActor @Sendable () -> Void)?
    var microphone: (@MainActor @Sendable () -> Void)?
    var command: (@MainActor @Sendable (CapsuleCommand) -> Void)?
    var layoutChanged: (@MainActor @Sendable () -> Void)?
    var summonSucceeds = true
    var summonAttempts = 0
    var failing: Set<CapsuleCommand> = []
    var bound: [CapsuleCommand: Binding] = [:]
    var commandAttempts = 0
    var unbindAllCount = 0

    func setHandlers(
        summon: @escaping @MainActor @Sendable () -> Void,
        microphone: @escaping @MainActor @Sendable () -> Void
    ) {
        self.summon = summon
        self.microphone = microphone
    }

    func setCommandHandlers(
        command: @escaping @MainActor @Sendable (CapsuleCommand) -> Void,
        layoutChanged: @escaping @MainActor @Sendable () -> Void
    ) {
        self.command = command
        self.layoutChanged = layoutChanged
    }

    func bindSummon(option: Int) -> Bool {
        summonAttempts += 1
        return summonSucceeds
    }

    func bindMicrophone(_ enabled: Bool) -> Bool { true }

    func bindCommand(_ command: CapsuleCommand, key: String, modifier: CapsuleModifier) -> Bool {
        commandAttempts += 1
        guard !failing.contains(command) else { return false }
        bound[command] = Binding(key: key, modifier: modifier)
        return true
    }

    func unbindCommand(_ command: CapsuleCommand) {
        bound[command] = nil
    }

    func unbindAll() {
        unbindAllCount += 1
        bound = [:]
    }

    func press(_ pressed: CapsuleCommand) {
        guard bound[pressed] != nil else { return }
        command?(pressed)
    }
}

@MainActor
private final class RoundClock: ShellClock {
    var nowMilliseconds: UInt64 = 1_000
    private var sleepers: [(nanoseconds: UInt64, wake: CheckedContinuation<Void, Never>)] = []

    func scheduleIdleCheck(
        afterMilliseconds delay: UInt64,
        action: @escaping @MainActor @Sendable () -> Void
    ) {}

    func cancelIdleCheck() {}

    func sleep(nanoseconds: UInt64) async {
        await withCheckedContinuation { sleepers.append((nanoseconds, $0)) }
    }

    func pending(_ nanoseconds: UInt64) -> Int {
        sleepers.filter { $0.nanoseconds == nanoseconds }.count
    }

    func wake(_ nanoseconds: UInt64) {
        let due = sleepers.filter { $0.nanoseconds == nanoseconds }
        sleepers.removeAll { $0.nanoseconds == nanoseconds }
        due.forEach { $0.wake.resume() }
    }

    func wakeAll() {
        let due = sleepers
        sleepers = []
        due.forEach { $0.wake.resume() }
    }
}

@MainActor
private final class RoundHarness {
    let reading = FakeReadingCoordinator()
    let dictation = FakeDictationCoordinator()
    let selection = FakeShellSelection()
    let shortcuts = RoundShortcuts()
    let clock = RoundClock()
    let settings = FakeSettingsPresenter()
    let capsule = RoundCapsule()
    let suiteName = "local.ahampo.tests.round.\(UUID().uuidString)"
    let defaults: UserDefaults
    let shell: AppShell

    init(
        configuration: AppShellConfiguration = AppShellConfiguration(),
        dictationCoordinator: (any DictationCoordinating)? = nil,
        shellSelection: (any ShellSelection)? = nil,
        capsuleKey: Bool = false
    ) {
        defaults = UserDefaults(suiteName: suiteName)!
        capsule.isKeyWindow = capsuleKey
        let preferencesDefaults = defaults
        shell = AppShell(dependencies: AppShellDependencies(
            reading: reading,
            readingPreparation: ReadingRequestPreparer(
                settings: { ReadingSettings.load(from: preferencesDefaults) }),
            dictation: dictationCoordinator ?? dictation,
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: shellSelection ?? selection,
            shortcuts: shortcuts,
            microphoneKey: FakeShellMicrophoneKey(),
            clock: clock,
            settings: settings,
            capsule: capsule,
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: configuration
        ))
    }

    isolated deinit {
        clock.wakeAll()
        defaults.removePersistentDomain(forName: suiteName)
    }

    var visible: Bool { shell.store.state.isVisible }

    func press() {
        shortcuts.summon?()
    }

    func settle() async {
        for _ in 0..<200 {
            await Task.yield()
        }
    }

    func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() && ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    func started() async {
        shell.start()
        await settle()
    }
}

@MainActor private let retry = AppShell.shortcutRetryNanoseconds
private let unavailable = "Shortcut unavailable. Choose another in Settings."

@MainActor
@Test func aFailedSummonRegistrationIsRetriedUntilItSucceeds() async {
    let harness = RoundHarness()
    harness.shortcuts.summonSucceeds = false
    await harness.started()
    await harness.waitUntil { harness.clock.pending(retry) == 1 }
    #expect(harness.shell.store.state.message == unavailable)
    let initial = harness.shortcuts.summonAttempts

    harness.clock.wake(retry)
    await harness.waitUntil { harness.clock.pending(retry) == 1 }
    #expect(harness.shortcuts.summonAttempts == initial + 1)

    harness.shortcuts.summonSucceeds = true
    harness.clock.wake(retry)
    await harness.settle()
    #expect(harness.shortcuts.summonAttempts > initial + 1)
    #expect(harness.shell.store.state.message != unavailable)
    #expect(harness.clock.pending(retry) == 0)
    let final = harness.shortcuts.summonAttempts
    harness.clock.wakeAll()
    await harness.settle()
    #expect(harness.shortcuts.summonAttempts == final)
}

@MainActor
@Test func theSummonRetryStopsAtItsLimit() async {
    let harness = RoundHarness()
    harness.shortcuts.summonSucceeds = false
    await harness.started()
    await harness.waitUntil { harness.clock.pending(retry) == 1 }
    let initial = harness.shortcuts.summonAttempts
    for _ in 0..<AppShell.shortcutRetryLimit {
        harness.clock.wake(retry)
        await harness.waitUntil { harness.clock.pending(retry) == 1 || harness.shortcuts.summonAttempts == initial + AppShell.shortcutRetryLimit }
    }
    await harness.settle()
    #expect(harness.shortcuts.summonAttempts == initial + AppShell.shortcutRetryLimit)
    #expect(harness.clock.pending(retry) == 0)
}

@MainActor
@Test func theSummonShortcutAlternatesTwentyTimes() async {
    let harness = RoundHarness()
    await harness.started()
    #expect(harness.visible)
    for turn in 0..<20 {
        if turn.isMultiple(of: 2) {
            harness.press()
            #expect(!harness.visible, "press \(turn)")
            #expect(harness.capsule.isPanelVisible == false)
        } else {
            harness.shortcuts.microphone?()
            #expect(harness.visible, "press \(turn)")
            #expect(harness.capsule.isPanelVisible == true)
        }
        await harness.settle()
    }
}

@MainActor
@Test func aPressShowsACapsuleTheStoreCallsVisibleButIsNotOnScreen() async {
    let harness = RoundHarness()
    await harness.started()
    harness.capsule.visibleOverride = false
    harness.press()
    #expect(harness.visible)
    #expect(harness.capsule.isPanelVisible == true)
    harness.press()
    #expect(!harness.visible)

    harness.capsule.visibleOverride = true
    harness.press()
    #expect(harness.visible)
}

@MainActor
@Test func thePressStillTogglesWithAModelMessageAndAnOpenDraft() async {
    let harness = RoundHarness()
    await harness.started()
    _ = harness.shell.store.apply(.setMessage("Reading is not set up yet. Open Settings, Models."))
    harness.press()
    #expect(!harness.visible)
    harness.press()
    #expect(harness.visible)

    harness.shell.handle(.expand)
    harness.shell.handle(.changeDraft(text: "Notes", selection: TextRange(location: 5, length: 0)))
    harness.press()
    #expect(!harness.visible)
    harness.press()
    #expect(harness.visible)
    #expect(harness.shell.store.state.draft == "Notes")
}

@MainActor
@Test func thePressStillTogglesWhileReadingAndAfterReadingFinished() async throws {
    let harness = RoundHarness()
    harness.selection.selectionResult = .text("Read me")
    await harness.started()
    harness.shell.handle(.readAloud)
    await harness.waitUntil { harness.reading.started.count == 1 }
    let first = try #require(harness.reading.started.first?.taskID)
    harness.reading.emit(.playing(taskID: first))
    harness.press()
    #expect(!harness.visible)
    #expect(harness.reading.stopped == [first])
    harness.press()
    #expect(harness.visible)
    await harness.settle()

    harness.shell.handle(.readAloud)
    await harness.waitUntil { harness.reading.started.count == 2 }
    let second = try #require(harness.reading.started.last?.taskID)
    harness.reading.emit(.playing(taskID: second))
    harness.reading.emit(.finished(taskID: second))
    harness.press()
    #expect(!harness.visible)
    harness.press()
    #expect(harness.visible)
}

@MainActor
@Test func thePressStillTogglesAfterAFailedDictation() async throws {
    let harness = RoundHarness()
    await harness.started()
    harness.shell.handle(.startDictation)
    let taskID = try #require(harness.dictation.started.first?.taskID)
    harness.shell.handle(.finishDictation)
    harness.dictation.emit(.failed(taskID: taskID, message: "Failed", recordingKept: true))
    harness.dictation.emit(.failed(taskID: taskID, message: "Failed again", recordingKept: true))
    #expect(harness.shell.store.state.dictation?.phase == .failed)
    for turn in 0..<6 {
        harness.press()
        #expect(harness.visible == !turn.isMultiple(of: 2), "press \(turn)")
        await harness.settle()
    }
}

@MainActor
@Test func whileRecordingTheFirstPressStopsAndTheNextHides() async throws {
    let harness = RoundHarness()
    await harness.started()
    harness.shell.handle(.startDictation)
    let taskID = try #require(harness.dictation.started.first?.taskID)
    harness.press()
    #expect(harness.visible)
    #expect(harness.dictation.finished == [taskID])
    #expect(harness.dictation.cancelled.isEmpty)

    harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "Hello"))
    harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
    if harness.visible {
        harness.press()
    }
    #expect(!harness.visible)
    #expect(harness.dictation.started.count == 1)
    #expect(harness.dictation.finished == [taskID])
}

private func letter(_ command: CapsuleCommand) -> String {
    command == .read ? "s" : command == .dictate ? "d" : "t"
}

private let defaultBindings: [CapsuleCommand: Binding] = [
    .read: Binding(key: letter(.read), modifier: .control),
    .dictate: Binding(key: letter(.dictate), modifier: .control),
    .toggleDraft: Binding(key: letter(.toggleDraft), modifier: .control),
]

@MainActor
@Test func readAndDictateAreRegisteredOnlyWhileTheCapsuleIsShown() async {
    let harness = RoundHarness()
    await harness.started()
    #expect(harness.shortcuts.bound == defaultBindings)
    #expect(harness.capsule.globalCommands == [.read, .dictate, .toggleDraft])
    harness.press()
    #expect(harness.shortcuts.bound.isEmpty)
    #expect(harness.capsule.globalCommands.isEmpty)
    harness.press()
    #expect(harness.shortcuts.bound == defaultBindings)
    #expect(harness.capsule.globalCommands == [.read, .dictate, .toggleDraft])

    harness.shell.prepareForQuit()
    #expect(harness.shortcuts.bound.isEmpty)
    #expect(harness.capsule.globalCommands.isEmpty)
    harness.shell.handlePreferencesChanged()
    harness.shortcuts.layoutChanged?()
    #expect(harness.shortcuts.bound.isEmpty)
}

@MainActor
@Test func readAndDictateAreReleasedWhileAShortcutMenuIsOpen() async {
    let harness = RoundHarness()
    await harness.started()
    harness.shell.handleShortcutChoice(isChoosing: true)
    #expect(harness.shortcuts.bound.isEmpty)
    #expect(harness.capsule.globalCommands.isEmpty)
    harness.shell.handlePreferencesChanged()
    #expect(harness.shortcuts.bound.isEmpty)
    harness.shell.handleShortcutChoice(isChoosing: false)
    #expect(harness.shortcuts.bound == defaultBindings)
}

@MainActor
@Test func readAndDictateStayRegisteredWhileTheExpandedCapsuleHasTheKeyboard() async {
    let harness = RoundHarness()
    await harness.started()
    harness.shell.handle(.expand)
    #expect(harness.shortcuts.bound == defaultBindings)

    harness.capsule.isKeyWindow = true
    harness.shell.handlePanelDidBecomeKey()
    #expect(harness.shortcuts.bound == defaultBindings)
    #expect(harness.capsule.globalCommands == [.read, .dictate, .toggleDraft])

    harness.capsule.isKeyWindow = false
    harness.shell.handlePanelDidResignKey()
    #expect(harness.shortcuts.bound == defaultBindings)

    harness.capsule.isKeyWindow = true
    harness.shell.handlePanelDidBecomeKey()
    harness.shell.handle(.collapse)
    #expect(harness.shortcuts.bound == defaultBindings)
}

@MainActor
@Test func readAndDictateFollowAChangedLetterModifierAndKeyboardLayout() async {
    let harness = RoundHarness()
    await harness.started()
    var chosen = CapsuleShortcuts(defaults: harness.defaults)
    chosen.setKey("r", for: .read)
    chosen.setKey("v", for: .dictate)
    chosen.modifier = .option
    harness.shell.handlePreferencesChanged()
    #expect(harness.shortcuts.bound == [
        .read: Binding(key: "r", modifier: .option),
        .dictate: Binding(key: "v", modifier: .option),
        .toggleDraft: Binding(key: letter(.toggleDraft), modifier: .option),
    ])

    let attempts = harness.shortcuts.commandAttempts
    harness.shortcuts.layoutChanged?()
    #expect(harness.shortcuts.commandAttempts == attempts + 3)
}

@MainActor
@Test func aFailedCommandRegistrationIsRetriedAndLeftToThePanelMeanwhile() async {
    let harness = RoundHarness()
    harness.shortcuts.failing = [.read]
    await harness.started()
    await harness.waitUntil { harness.clock.pending(retry) == 1 }
    #expect(harness.capsule.globalCommands == [.dictate, .toggleDraft])

    harness.clock.wake(retry)
    await harness.waitUntil { harness.clock.pending(retry) == 1 }
    #expect(harness.capsule.globalCommands == [.dictate, .toggleDraft])

    harness.shortcuts.failing = []
    harness.clock.wake(retry)
    await harness.settle()
    #expect(harness.capsule.globalCommands == [.read, .dictate, .toggleDraft])
    #expect(harness.shortcuts.bound == defaultBindings)
    #expect(harness.clock.pending(retry) == 0)
}

@MainActor
@Test func oneGlobalPressStartsOneActionEvenWhenThePanelIsKey() async {
    let harness = RoundHarness(capsuleKey: true)
    harness.selection.selectionResult = .text("Words")
    await harness.started()
    harness.shortcuts.press(.read)
    await harness.settle()
    #expect(harness.reading.started.count == 1)
    #expect(harness.dictation.started.isEmpty)
    harness.shortcuts.press(.read)
    await harness.settle()
    #expect(harness.reading.started.count == 1)
    #expect(harness.shell.store.state.activity == .none)
    harness.shortcuts.press(.dictate)
    await harness.settle()
    #expect(harness.reading.started.count == 1)
    #expect(harness.dictation.started.count == 1)
}

@MainActor
@Test func globalReadUsesTheSelectionAtThatMoment() async {
    let harness = RoundHarness()
    harness.selection.selectionResult = .text("Earlier selection")
    await harness.started()
    harness.selection.selectionResult = .text("Selection now")
    harness.shortcuts.press(.read)
    await harness.waitUntil { !harness.reading.started.isEmpty }
    #expect(harness.reading.started.map(\.request.text) == ["Selection now"])
}

@MainActor
private final class OwnedSelection: ShellSelection {
    let owner: InvocationDestinationOwner

    init(owner: InvocationDestinationOwner) {
        self.owner = owner
    }

    func readSelection() async -> SelectionReading { .empty }

    func captureDestination() async -> DestinationCapture {
        await owner.captureDestination()
    }

    func captureDestination(for invocationID: InvocationID) async -> DestinationCapture {
        await owner.captureDestination(for: invocationID.rawValue)
    }
}

extension FakeDestinationDeliverer {
    fileprivate func moveFocus(_ result: DestinationCapture) {
        captureResult = result
    }
}

@MainActor
@Test func globalDictateUsesTheFieldThatHasTheFocusNow() async {
    let fields = FakeDestinationDeliverer(
        captureResult: .destination(FakeDestinationDeliverer.makeDestination(named: "Earlier")))
    let owner = InvocationDestinationOwner(deliverer: fields)
    let coordinator = DictationCoordinator(
        transcriber: ScriptedSpeechTranscriber(
            defaultResult: TranscriptionResult(text: "", words: [])),
        capture: FakeDictationCapture(),
        deliverer: owner,
        clock: ManualDictationClock(),
        language: { .english },
        microphonePermission: { true })
    let harness = RoundHarness(
        dictationCoordinator: coordinator,
        shellSelection: OwnedSelection(owner: owner))
    await harness.started()
    let deadline = ContinuousClock.now + .seconds(5)
    while await fields.captureCount == 0 && ContinuousClock.now < deadline {
        await Task.yield()
    }
    await harness.settle()
    await fields.moveFocus(
        .destination(FakeDestinationDeliverer.makeDestination(named: "Current")))

    harness.shortcuts.press(.dictate)
    await harness.waitUntil {
        harness.shell.store.state.dictation.map { $0.destination != .none } ?? false
    }
    #expect(harness.shell.store.state.dictation?.destination == .verified(label: "Into Current"))
    harness.shell.handle(.cancelDictation)
}

@MainActor
@Test func launchReopenAndMenuTakeTheKeyboardButSettingsForMissingModelsDoesNot() async {
    let ready = RoundHarness(
        configuration: AppShellConfiguration(bundleIdentifier: "local.ahampo.capsule", modelsReady: true))
    ready.shell.start()
    await ready.waitUntil { ready.capsule.focusCount == 1 }
    #expect(ready.settings.showCalls.isEmpty)

    for identifier in ["local.ahampo.capsule", "local.ahampo.preview"] {
        let missing = RoundHarness(
            configuration: AppShellConfiguration(bundleIdentifier: identifier, modelsReady: false))
        await missing.started()
        missing.clock.wakeAll()
        await missing.settle()
        #expect(missing.settings.showCalls == [true])
        #expect(missing.capsule.focusCount == 0)
        #expect(missing.capsule.releaseCount == 1)

        missing.shell.handleReopen()
        await missing.waitUntil { missing.capsule.focusCount == 1 }
        #expect(missing.capsule.focusCount == 1)
        missing.press()
        missing.shell.handle(.showCapsule)
        await missing.waitUntil { missing.capsule.focusCount == 2 }
        #expect(missing.capsule.focusCount == 2)
        #expect(missing.settings.showCalls == [true])
    }
}

private func store(_ pairs: [(String, String)], in defaults: UserDefaults) {
    DictationReplacements(pairs.map { DictationReplacement(say: $0.0, write: $0.1) }).save(to: defaults)
}

@MainActor
@Test func replacementsChangeDictatedWordsAndNeverTypedOnes() async throws {
    let harness = RoundHarness()
    store([("hello", "greetings to everybody")], in: harness.defaults)
    await harness.started()
    harness.shell.handle(.expand)
    harness.shell.handle(.changeDraft(text: "hello typed", selection: TextRange(location: 0, length: 0)))
    #expect(harness.shell.store.state.draft == "hello typed")

    harness.shell.handle(.startDictation)
    let taskID = try #require(harness.dictation.started.first?.taskID)
    harness.dictation.emit(.segment(taskID: taskID, text: "hello"))
    harness.dictation.emit(.segment(taskID: taskID, text: "second"))
    harness.shell.handle(.finishDictation)
    harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "third"))
    #expect(harness.shell.store.state.draft == "greetings to everybody second third hello typed")
}

@MainActor
@Test func aDictationKeepsItsPlaceWhenTheReplacementIsShorter() async throws {
    let harness = RoundHarness()
    store([("as soon as possible", "asap")], in: harness.defaults)
    await harness.started()
    harness.shell.handle(.expand)
    harness.shell.handle(.changeDraft(text: "Start end", selection: TextRange(location: 6, length: 0)))
    harness.shell.handle(.startDictation)
    let taskID = try #require(harness.dictation.started.first?.taskID)
    harness.dictation.emit(.preview(taskID: taskID, text: "as soon as possible"))
    #expect(harness.shell.store.state.viewState.previewText == "asap")
    #expect(harness.shell.store.state.viewState.previewLocation == 6)
    harness.dictation.emit(.segment(taskID: taskID, text: "as soon as possible"))
    harness.dictation.emit(.segment(taskID: taskID, text: "please"))
    harness.shell.handle(.finishDictation)
    harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: ""))
    #expect(harness.shell.store.state.draft == "Start asap please end")
}

@MainActor
@Test func theWordsDeliveredToAnotherFieldCarryTheReplacement() async throws {
    let harness = RoundHarness()
    store([("hello", "hi")], in: harness.defaults)
    await harness.started()
    harness.shell.handle(.startDictation)
    let taskID = try #require(harness.dictation.started.first?.taskID)
    harness.dictation.emit(.destinationResolved(taskID: taskID, destination: .verified(label: "Into Notes")))
    harness.shell.handle(.finishDictation)
    harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "Hello world"))
    #expect(harness.dictation.delivered.map(\.text) == ["Hi world"])
}
