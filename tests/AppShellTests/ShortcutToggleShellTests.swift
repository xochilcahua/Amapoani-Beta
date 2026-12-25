import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
@testable import AmapoaniFeatures

@MainActor
private final class Journal {
    var entries: [String] = []
}

@MainActor
private final class ToggleReading: ReadingCoordinating {
    var onEvent: ((ReadingCoordinatorEvent) -> Void)?
    var started: [ReadingStart] = []
    var stopped: [SpeechTaskID] = []
    private let journal: Journal

    init(_ journal: Journal) { self.journal = journal }

    func start(_ start: ReadingStart) {
        started.append(start)
        journal.entries.append("read start")
    }
    func pause(taskID: SpeechTaskID) {}
    func resume(taskID: SpeechTaskID) {}
    func stop(taskID: SpeechTaskID) {
        stopped.append(taskID)
        journal.entries.append("read stop")
    }
    func seek(taskID: SpeechTaskID, toMilliseconds: UInt64) {}
    func setSpeed(taskID: SpeechTaskID, percent: Int) {}
}

@MainActor
private final class ToggleDictation: DictationCoordinating {
    var onEvent: ((DictationCoordinatorEvent) -> Void)?
    var isAwaitingStart = false
    var started: [DictationStart] = []
    var finished: [SpeechTaskID] = []
    var cancelled: [SpeechTaskID] = []
    var discarded: [SpeechTaskID] = []
    var delivered: [String] = []
    private let journal: Journal

    init(_ journal: Journal) { self.journal = journal }

    func start(_ start: DictationStart) {
        started.append(start)
        journal.entries.append("dictation start")
    }
    func pause(taskID: SpeechTaskID) {}
    func resume(taskID: SpeechTaskID) {}
    func finish(taskID: SpeechTaskID) { finished.append(taskID) }
    func cancel(taskID: SpeechTaskID) { cancelled.append(taskID) }
    func retry(taskID: SpeechTaskID) {}
    func discard(taskID: SpeechTaskID) { discarded.append(taskID) }
    func deliver(taskID: SpeechTaskID, text: String) { delivered.append(text) }
}

@MainActor
private final class ToggleCapsule: CapsulePresenting {
    var isKeyWindow = false
    var globalEscape = false
    var globalCommands: Set<CapsuleCommand> = []
    var focusCount = 0
    var releaseCount = 0

    func render(_ state: CapsuleViewState) {}
    func updateMenu(_ menu: ShellMenuState) {}
    func show(place: Bool) {}
    func hide() {}
    func releaseKeyboard() { releaseCount += 1 }
    func focusPanel() { focusCount += 1 }
    func focusEditorIfEditable() { focusCount += 1 }
    func applyAppearance(_ appearance: AppearancePreference) {}
    func refreshBrandIcon() {}
    func resetPosition() {}
    func setGlobalCommands(_ commands: Set<CapsuleCommand>) { globalCommands = commands }
    func setGlobalEscape(_ isBound: Bool) { globalEscape = isBound }
}

@MainActor
private final class ToggleShortcuts: ShellShortcuts {
    var bound: Set<CapsuleCommand> = []
    var escapeBound = false
    var escapeFails = false

    func setHandlers(
        summon: @escaping @MainActor @Sendable () -> Void,
        microphone: @escaping @MainActor @Sendable () -> Void
    ) {}
    func bindSummon(option: Int) -> Bool { true }
    func bindMicrophone(_ enabled: Bool) -> Bool { true }
    func bindCommand(_ command: CapsuleCommand, key: String, modifier: CapsuleModifier) -> Bool {
        bound.insert(command)
        return true
    }
    func unbindCommand(_ command: CapsuleCommand) { bound.remove(command) }
    func bindEscape() -> Bool {
        if escapeFails { return false }
        escapeBound = true
        return true
    }
    func unbindEscape() { escapeBound = false }
    func unbindAll() {
        bound = []
        escapeBound = false
    }
}

@MainActor
private final class ToggleClock: ShellClock {
    var nowMilliseconds: UInt64 = 1_000
    private var sleepers: [CheckedContinuation<Void, Never>] = []

    var sleeperCount: Int { sleepers.count }
    func scheduleIdleCheck(
        afterMilliseconds delay: UInt64,
        action: @escaping @MainActor @Sendable () -> Void
    ) {}
    func cancelIdleCheck() {}
    func sleep(nanoseconds: UInt64) async {
        await withCheckedContinuation { sleepers.append($0) }
    }
    func wakeAll() {
        let due = sleepers
        sleepers = []
        due.forEach { $0.resume() }
    }
}

@MainActor
private final class Gate<Value: Sendable> {
    private var waiters: [CheckedContinuation<Value, Never>] = []
    var waiting: Int { waiters.count }
    func wait() async -> Value {
        await withCheckedContinuation { waiters.append($0) }
    }
    func release(_ value: Value) {
        let due = waiters
        waiters = []
        due.forEach { $0.resume(returning: value) }
    }
}

private actor HeldModelLibrary: ModelLibraryControlling {
    private var held: [CheckedContinuation<Void, Never>] = []
    private var open = false

    func release() {
        open = true
        held.forEach { $0.resume() }
        held = []
    }
    func state(for capability: ModelCapability) -> ModelState { .ready }
    func updates() -> AsyncStream<(ModelCapability, ModelState)> {
        AsyncStream { $0.finish() }
    }
    func refresh(_ capability: ModelCapability) async -> ModelState {
        if !open {
            await withCheckedContinuation { held.append($0) }
        }
        return .ready
    }
    @discardableResult
    func prepare(_ capability: ModelCapability, using preparer: @escaping ModelPreparer) async throws -> ModelState {
        .ready
    }
    func remove(_ capability: ModelCapability) async throws {}
    func preparedBuild(for capability: ModelCapability) async -> String? { "test" }
    func notice(for capability: ModelCapability) async -> String? { nil }
    nonisolated func assetDirectory(for capability: ModelCapability) -> URL {
        URL(fileURLWithPath: "/nonexistent-toggle-models")
    }
    func diskUsage(for capability: ModelCapability) -> Int64 { 0 }
    func updateSearchLocations(_ locations: [URL]) async {}
    func currentSearchLocations() async -> [URL] { [] }
}

private enum Entry: String, CaseIterable, Sendable {
    case idle, recording, paused, finishing, delivering
    case readingLoading, readingPlaying, readingPaused, failed

    var isReading: Bool { self == .readingLoading || self == .readingPlaying || self == .readingPaused }
    var isRecording: Bool { self == .recording || self == .paused }
}

private enum Path: String, CaseIterable, Sendable {
    case panel, global
}

@MainActor
private final class ToggleHarness {
    let journal = Journal()
    let reading: ToggleReading
    let dictation: ToggleDictation
    let capsule = ToggleCapsule()
    let shortcuts = ToggleShortcuts()
    let selection = FakeShellSelection()
    let clock = ToggleClock()
    let library: HeldModelLibrary?
    let suiteName = "local.amapoani.tests.toggle.\(UUID().uuidString)"
    let defaults: UserDefaults
    let shell: AppShell

    init(heldModels: Bool = false) {
        reading = ToggleReading(journal)
        dictation = ToggleDictation(journal)
        library = heldModels ? HeldModelLibrary() : nil
        defaults = UserDefaults(suiteName: suiteName)!
        let preferences = defaults
        selection.selectionResult = .text("Read me aloud")
        shell = AppShell(dependencies: AppShellDependencies(
            reading: reading,
            readingPreparation: ReadingRequestPreparer(
                settings: { ReadingSettings.load(from: preferences) }),
            dictation: dictation,
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: selection,
            shortcuts: shortcuts,
            microphoneKey: FakeShellMicrophoneKey(),
            clock: clock,
            settings: FakeSettingsPresenter(),
            capsule: capsule,
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(modelsReady: true),
            modelLibrary: library
        ))
    }

    isolated deinit {
        clock.wakeAll()
        defaults.removePersistentDomain(forName: suiteName)
    }

    var state: InteractionState { shell.store.state }
    var visible: Bool { state.isVisible }
    var expanded: Bool { state.isExpanded }

    func settle() async {
        for _ in 0..<300 {
            await Task.yield()
        }
    }

    func started() async {
        shell.start()
        await settle()
    }

    func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() && ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    func press(_ key: CapsuleToggleKey, _ path: Path) {
        switch (path, key) {
        case (.panel, _): shell.handlePanelKey(key)
        case (.global, .dictate): shell.handleGlobalCommand(.dictate)
        case (.global, .read): shell.handleGlobalCommand(.read)
        case (.global, .toggleDraft): shell.handleGlobalCommand(.toggleDraft)
        case (.global, .escape): shell.handleGlobalEscape()
        }
    }

    func emit(_ event: DictationCoordinatorEvent) {
        dictation.onEvent?(event)
    }

    func record(verified: Bool = false) throws -> SpeechTaskID {
        shell.handle(.startDictation)
        let id = try #require(dictation.started.last?.taskID)
        if verified {
            emit(.destinationResolved(taskID: id, destination: .verified(label: "Into Notes")))
        }
        emit(.recordingStarted(taskID: id))
        return id
    }

    @discardableResult
    func enter(_ entry: Entry, expanded: Bool, path: Path) async throws -> SpeechTaskID? {
        await started()
        capsule.isKeyWindow = path == .panel
        var taskID: SpeechTaskID?
        switch entry {
        case .idle:
            break
        case .recording, .paused:
            taskID = try record()
            if entry == .paused {
                shell.handle(.toggleDictationPause)
            }
        case .finishing, .delivering:
            let id = try record(verified: entry == .delivering)
            shell.handle(.finishDictation)
            if entry == .delivering {
                emit(.dictationFinished(taskID: id, remainingText: "Words"))
            }
            taskID = id
        case .failed:
            let id = try record()
            shell.handle(.finishDictation)
            emit(.failed(taskID: id, message: "First", recordingKept: true))
            emit(.failed(taskID: id, message: "Second", recordingKept: true))
            taskID = id
        case .readingLoading, .readingPlaying, .readingPaused:
            shell.handle(.readAloud)
            await waitUntil { !reading.started.isEmpty }
            let id = try #require(reading.started.first?.taskID)
            if entry != .readingLoading {
                reading.onEvent?(.playing(taskID: id))
            }
            if entry == .readingPaused {
                shell.handle(.togglePlayback)
            }
            taskID = id
        }
        if expanded {
            shell.handle(.expand)
        }
        await settle()
        #expect(self.expanded == expanded)
        return taskID
    }
}

private struct Case: Sendable, CustomTestStringConvertible {
    let entry: Entry
    let expanded: Bool
    let path: Path

    var testDescription: String { "\(entry) \(expanded ? "expanded" : "small") \(path)" }

    static let all: [Case] = Entry.allCases.flatMap { entry in
        [false, true].flatMap { expanded in
            Path.allCases.map { Case(entry: entry, expanded: expanded, path: $0) }
        }
    }
}

private struct Snapshot: Equatable {
    var readStarts = 0
    var readStops = 0
    var dictationStarts = 0
    var finishes = 0
    var cancels = 0
    var discards = 0
    var deliveries = 0

    @MainActor init(_ harness: ToggleHarness) {
        readStarts = harness.reading.started.count
        readStops = harness.reading.stopped.count
        dictationStarts = harness.dictation.started.count
        finishes = harness.dictation.finished.count
        cancels = harness.dictation.cancelled.count
        discards = harness.dictation.discarded.count
        deliveries = harness.dictation.delivered.count
    }
}

@MainActor
@Test(arguments: Case.all)
private func controlDDoesWhatTheTableSays(_ item: Case) async throws {
    let harness = ToggleHarness()
    let taskID = try await harness.enter(item.entry, expanded: item.expanded, path: item.path)
    var expected = Snapshot(harness)
    let activity = harness.state.activity
    harness.press(.dictate, item.path)
    await harness.settle()
    #expect(harness.visible)
    #expect(harness.expanded == item.expanded)
    switch item.entry {
    case .idle:
        expected.dictationStarts += 1
        #expect(harness.state.dictation?.phase == .recording)
    case .recording, .paused:
        expected.finishes += 1
        #expect(harness.dictation.finished == [taskID])
        #expect(harness.state.dictation?.phase == .finishing)
    case .readingLoading, .readingPlaying, .readingPaused:
        expected.readStops += 1
        expected.dictationStarts += 1
        #expect(harness.reading.stopped == [taskID])
        #expect(harness.journal.entries.suffix(2) == ["read stop", "dictation start"])
        #expect(harness.state.dictation?.phase == .recording)
    case .finishing, .delivering, .failed:
        #expect(harness.state.activity == activity)
    }
    #expect(Snapshot(harness) == expected)
    if item.entry == .failed {
        #expect(harness.state.viewState.isEnabled(.retry))
        #expect(harness.state.viewState.isEnabled(.discard))
    }
}

@MainActor
@Test(arguments: Case.all)
private func controlSDoesWhatTheTableSays(_ item: Case) async throws {
    let harness = ToggleHarness()
    let taskID = try await harness.enter(item.entry, expanded: item.expanded, path: item.path)
    var expected = Snapshot(harness)
    let activity = harness.state.activity
    harness.press(.read, item.path)
    await harness.settle()
    #expect(harness.visible)
    #expect(harness.expanded == item.expanded)
    switch item.entry {
    case .idle:
        await harness.waitUntil { harness.reading.started.count == 1 }
        expected.readStarts += 1
        #expect(harness.reading.started.map(\.request.text) == ["Read me aloud"])
    case .readingLoading, .readingPlaying, .readingPaused:
        expected.readStops += 1
        #expect(harness.reading.stopped == [taskID])
        #expect(harness.state.activity == .none)
    case .recording, .paused, .finishing, .delivering, .failed:
        #expect(harness.state.activity == activity)
    }
    #expect(Snapshot(harness) == expected)
}

@MainActor
@Test(arguments: Case.all)
private func controlTOnlyChangesTheSize(_ item: Case) async throws {
    let harness = ToggleHarness()
    try await harness.enter(item.entry, expanded: item.expanded, path: item.path)
    let expected = Snapshot(harness)
    let phase = harness.state.viewState.phase
    let focus = harness.capsule.focusCount
    let release = harness.capsule.releaseCount
    harness.press(.toggleDraft, item.path)
    await harness.settle()
    #expect(harness.expanded == !item.expanded)
    #expect(harness.visible)
    #expect(harness.state.viewState.phase == phase)
    #expect(Snapshot(harness) == expected)
    #expect(harness.capsule.releaseCount == release)
    if item.path == .global {
        #expect(harness.capsule.focusCount == focus)
    }
    harness.press(.toggleDraft, item.path)
    await harness.settle()
    #expect(harness.expanded == item.expanded)
    #expect(harness.state.viewState.phase == phase)
    #expect(Snapshot(harness) == expected)
    #expect(harness.capsule.releaseCount == release)
    if item.path == .global {
        #expect(harness.capsule.focusCount == focus)
    }
}

@MainActor
@Test(arguments: Case.all)
private func escapeDoesWhatTheTableSays(_ item: Case) async throws {
    let harness = ToggleHarness()
    let taskID = try await harness.enter(item.entry, expanded: item.expanded, path: item.path)
    var expected = Snapshot(harness)
    let activity = harness.state.activity
    harness.press(.escape, item.path)
    await harness.settle()
    switch item.entry {
    case .idle:
        #expect(harness.visible == (item.path == .global))
    case .recording, .paused:
        expected.finishes += 1
        #expect(harness.visible)
        #expect(harness.dictation.finished == [taskID])
        #expect(harness.state.dictation?.phase == .finishing)
    case .readingLoading, .readingPlaying, .readingPaused:
        expected.readStops += 1
        #expect(harness.visible)
        #expect(harness.reading.stopped == [taskID])
        #expect(harness.state.activity == .none)
    case .finishing, .delivering:
        #expect(harness.visible)
        #expect(harness.state.activity == activity)
    case .failed:
        #expect(harness.visible == (item.path == .global))
        #expect(harness.state.activity == activity)
    }
    #expect(Snapshot(harness) == expected)
}

@MainActor
@Test(arguments: [CapsuleToggleKey.dictate, .escape], Path.allCases)
private func aStoppedRecordingIsDeliveredExactlyOnce(key: CapsuleToggleKey, path: Path) async throws {
    let harness = ToggleHarness()
    await harness.started()
    harness.capsule.isKeyWindow = path == .panel
    let id = try harness.record(verified: true)
    harness.press(key, path)
    harness.press(key, path)
    #expect(harness.dictation.finished == [id])
    harness.emit(.dictationFinished(taskID: id, remainingText: "Hello there"))
    harness.press(.dictate, path)
    #expect(harness.dictation.delivered == ["Hello there"])
    harness.emit(.deliveryCompleted(taskID: id, outcome: .confirmed))
    await harness.settle()
    #expect(harness.dictation.delivered == ["Hello there"])
    #expect(harness.dictation.finished == [id])
    #expect(harness.dictation.cancelled.isEmpty)
    #expect(harness.dictation.discarded.isEmpty)
    #expect(harness.dictation.started.count == 1)
    #expect(harness.state.activity == .none)
    #expect(harness.visible == !(key == .escape && path == .panel))
}

@MainActor
@Test(arguments: [CapsuleToggleKey.dictate, .escape], Path.allCases)
private func aStoppedDraftRecordingPutsTheWordsInTheDraftOnceAtTheCursor(
    key: CapsuleToggleKey, path: Path
) async throws {
    let harness = ToggleHarness()
    await harness.started()
    harness.capsule.isKeyWindow = path == .panel
    harness.shell.handle(.expand)
    harness.shell.handle(.changeDraft(text: "Start end", selection: TextRange(location: 6, length: 0)))
    harness.press(.dictate, path)
    let id = try #require(harness.dictation.started.first?.taskID)
    #expect(harness.dictation.started.count == 1)
    harness.emit(.recordingStarted(taskID: id))
    harness.press(key, path)
    harness.emit(.dictationFinished(taskID: id, remainingText: "middle"))
    await harness.settle()
    #expect(harness.state.draft == "Start middle end")
    #expect(harness.dictation.finished == [id])
    #expect(harness.dictation.delivered.isEmpty)
    #expect(harness.state.activity == .none)
    #expect(harness.visible)
}

@MainActor
@Test(arguments: [false, true])
private func escapeWithTheKeyboardWhileInsertingHidesOnceTheTextIsSafe(expandedAfter: Bool) async throws {
    let harness = ToggleHarness()
    try await harness.enter(.delivering, expanded: expandedAfter, path: .panel)
    let id = try #require(harness.dictation.started.first?.taskID)
    harness.press(.escape, .panel)
    #expect(harness.visible)
    harness.emit(.deliveryCompleted(taskID: id, outcome: .confirmed))
    await harness.settle()
    #expect(!harness.visible)
    #expect(harness.dictation.cancelled.isEmpty)
}

@MainActor
@Test private func escapeInAnotherAppWhileInsertingNeverHides() async throws {
    let harness = ToggleHarness()
    try await harness.enter(.delivering, expanded: false, path: .global)
    let id = try #require(harness.dictation.started.first?.taskID)
    harness.press(.escape, .global)
    harness.emit(.deliveryCompleted(taskID: id, outcome: .confirmed))
    await harness.settle()
    #expect(harness.visible)
}

@MainActor
@Test(arguments: [CapsuleToggleKey.dictate, .read, .toggleDraft, .escape], Path.allCases)
private func aHiddenCapsuleTakesNoKey(key: CapsuleToggleKey, path: Path) async {
    let harness = ToggleHarness()
    await harness.started()
    harness.shell.handle(.hide)
    harness.press(key, path)
    await harness.settle()
    #expect(!harness.visible)
    #expect(!harness.expanded)
    #expect(harness.journal.entries.isEmpty)
    #expect(harness.selection.selectionReadCount <= 1)
}

@MainActor
@Test(arguments: [true, false])
private func oneGlobalPressIsOneActionWhetherOrNotThePanelIsKey(panelIsKey: Bool) async throws {
    let harness = ToggleHarness()
    await harness.started()
    harness.capsule.isKeyWindow = panelIsKey
    harness.shell.handlePanelDidBecomeKey()
    #expect(harness.capsule.globalCommands == [.read, .dictate, .toggleDraft])
    harness.press(.toggleDraft, .global)
    #expect(harness.expanded)
    harness.press(.toggleDraft, .global)
    #expect(!harness.expanded)
    harness.press(.dictate, .global)
    #expect(harness.dictation.started.count == 1)
    #expect(harness.dictation.finished.isEmpty)
    #expect(harness.capsule.globalEscape)
    harness.press(.escape, .global)
    #expect(harness.dictation.finished.count == 1)
}

@MainActor
@Test(arguments: Path.allCases)
private func aSecondEscapeAfterStoppingAReadingFromAnotherAppDoesNotHide(path: Path) async throws {
    let harness = ToggleHarness()
    try await harness.enter(.readingPlaying, expanded: false, path: path)
    harness.press(.escape, path)
    #expect(harness.state.activity == .none)
    harness.press(.escape, .global)
    harness.press(.escape, .global)
    await harness.settle()
    #expect(harness.visible)
}

@MainActor
@Test private func aSecondGlobalEscapeAfterStoppingARecordingDoesNotHideLater() async throws {
    let harness = ToggleHarness()
    await harness.started()
    harness.capsule.isKeyWindow = true
    let id = try harness.record(verified: true)
    harness.press(.escape, .global)
    harness.press(.escape, .global)
    harness.emit(.dictationFinished(taskID: id, remainingText: "Words"))
    harness.press(.escape, .global)
    harness.emit(.deliveryCompleted(taskID: id, outcome: .confirmed))
    harness.press(.escape, .global)
    await harness.settle()
    #expect(harness.visible)
    #expect(harness.dictation.finished == [id])
}

@MainActor
@Test(arguments: Path.allCases)
private func tenQuickDictatePressesStartAndStopInTurn(path: Path) async throws {
    let harness = ToggleHarness()
    await harness.started()
    harness.capsule.isKeyWindow = path == .panel
    for turn in 0..<10 {
        harness.press(.dictate, path)
        if turn.isMultiple(of: 2) {
            #expect(harness.state.dictation?.phase == .recording, "press \(turn)")
        } else {
            #expect(harness.state.dictation?.phase == .finishing, "press \(turn)")
            let id = try #require(harness.dictation.started.last?.taskID)
            harness.emit(.dictationFinished(taskID: id, remainingText: "w\(turn)"))
        }
    }
    await harness.settle()
    #expect(harness.dictation.started.count == 5)
    #expect(harness.dictation.finished == harness.dictation.started.map(\.taskID))
    #expect(harness.dictation.cancelled.isEmpty)
    #expect(harness.state.activity == .none)
}

@MainActor
@Test(arguments: Path.allCases)
private func tenQuickDictatePressesBeforeTheTextIsReadyStopOnlyOnce(path: Path) async {
    let harness = ToggleHarness()
    await harness.started()
    for _ in 0..<10 {
        harness.press(.dictate, path)
    }
    await harness.settle()
    #expect(harness.dictation.started.count == 1)
    #expect(harness.dictation.finished.count == 1)
    #expect(harness.dictation.cancelled.isEmpty)
    #expect(harness.state.dictation?.phase == .finishing)
}

@MainActor
@Test(arguments: Path.allCases)
private func tenQuickAlternatingReadAndDictatePressesEndRecordingStopped(path: Path) async {
    let harness = ToggleHarness()
    await harness.started()
    for turn in 0..<10 {
        harness.press(turn.isMultiple(of: 2) ? .read : .dictate, path)
    }
    await harness.settle()
    #expect(harness.reading.started.isEmpty)
    #expect(harness.dictation.started.count == 1)
    #expect(harness.dictation.finished.count == 1)
    #expect(harness.state.dictation?.phase == .finishing)
}

@MainActor
@Test(arguments: Path.allCases)
private func tenQuickAlternatingDictateAndSizePressesEndCorrectly(path: Path) async {
    let harness = ToggleHarness()
    await harness.started()
    for turn in 0..<10 {
        harness.press(turn.isMultiple(of: 2) ? .dictate : .toggleDraft, path)
    }
    await harness.settle()
    #expect(harness.expanded)
    #expect(harness.dictation.started.count == 1)
    #expect(harness.dictation.finished.count == 1)
    #expect(harness.state.dictation?.phase == .finishing)
}

@MainActor
@Test(arguments: Path.allCases)
private func tenReadPressesEachStartOrStopOneReading(path: Path) async {
    let harness = ToggleHarness()
    await harness.started()
    for turn in 0..<10 {
        harness.press(.read, path)
        if turn.isMultiple(of: 2) {
            await harness.waitUntil { harness.reading.started.count == turn / 2 + 1 }
        }
        await harness.settle()
    }
    #expect(harness.reading.started.count == 5)
    #expect(harness.reading.stopped == harness.reading.started.map(\.taskID))
    #expect(harness.state.activity == .none)
    #expect(harness.dictation.started.isEmpty)
}

@MainActor
@Test(arguments: Path.allCases)
private func tenQuickReadPressesWithTheSelectionStillPendingReadNothing(path: Path) async {
    let harness = ToggleHarness()
    await harness.started()
    for _ in 0..<10 {
        harness.press(.read, path)
    }
    await harness.settle()
    #expect(harness.reading.started.isEmpty)
    #expect(harness.state.activity == .none)
    #expect(!harness.shortcuts.escapeBound)
}

@MainActor
private func expectEscape(_ harness: ToggleHarness, owned: Bool, _ comment: Comment) {
    #expect(harness.shortcuts.escapeBound == owned, comment)
    #expect(harness.capsule.globalEscape == owned, comment)
}

@MainActor
@Test private func escapeIsNotTakenWhileIdleInAnotherApp() async {
    let harness = ToggleHarness()
    await harness.started()
    expectEscape(harness, owned: false, "idle")
    harness.shell.handle(.expand)
    expectEscape(harness, owned: false, "idle expanded")
    harness.press(.escape, .global)
    await harness.settle()
    #expect(harness.visible)
    #expect(harness.expanded)
}

@MainActor
@Test(arguments: [false, true])
private func escapeIsGivenBackWhenARecordingStops(expanded: Bool) async throws {
    for stop in [CapsuleToggleKey.dictate, .escape] {
        let harness = ToggleHarness()
        try await harness.enter(.recording, expanded: expanded, path: .global)
        expectEscape(harness, owned: true, "recording")
        harness.shell.handle(.toggleDictationPause)
        expectEscape(harness, owned: true, "paused")
        harness.press(stop, .global)
        expectEscape(harness, owned: false, "after \(stop)")
    }
}

@MainActor
@Test(arguments: [false, true])
private func escapeIsGivenBackAfterAReadingFinishesOrFails(expanded: Bool) async throws {
    for fails in [false, true] {
        let harness = ToggleHarness()
        let id = try #require(
            try await harness.enter(.readingLoading, expanded: expanded, path: .global))
        expectEscape(harness, owned: true, "loading")
        harness.reading.onEvent?(.playing(taskID: id))
        expectEscape(harness, owned: true, "playing")
        harness.reading.onEvent?(
            fails ? .failed(taskID: id, message: "Broken") : .finished(taskID: id))
        await harness.settle()
        expectEscape(harness, owned: false, "ended, failed \(fails)")
    }
}

@MainActor
@Test private func escapeIsGivenBackAfterADictationFails() async throws {
    let harness = ToggleHarness()
    await harness.started()
    let id = try harness.record()
    expectEscape(harness, owned: true, "recording")
    harness.emit(.failed(taskID: id, message: "First", recordingKept: true))
    harness.emit(.failed(taskID: id, message: "Second", recordingKept: true))
    await harness.settle()
    expectEscape(harness, owned: false, "failed")
}

@MainActor
@Test(arguments: [Entry.recording, .paused, .readingPlaying])
private func hidingAndQuittingGiveEscapeBack(entry: Entry) async throws {
    let hidden = ToggleHarness()
    try await hidden.enter(entry, expanded: false, path: .global)
    expectEscape(hidden, owned: true, "before hide")
    hidden.shell.handleSummonShortcut()
    await hidden.settle()
    if hidden.visible {
        let id = try #require(hidden.dictation.started.first?.taskID)
        hidden.emit(.dictationFinished(taskID: id, remainingText: ""))
        hidden.shell.handle(.hide)
    }
    await hidden.settle()
    #expect(!hidden.visible)
    expectEscape(hidden, owned: false, "hidden")

    let quitting = ToggleHarness()
    try await quitting.enter(entry, expanded: false, path: .global)
    expectEscape(quitting, owned: true, "before quit")
    quitting.shell.prepareForQuit()
    await quitting.settle()
    expectEscape(quitting, owned: false, "quit")
    #expect(quitting.shortcuts.bound.isEmpty)
}

@MainActor
@Test private func anExpandedCapsuleLeftForAnotherAppTakesEscapeThere() async throws {
    let harness = ToggleHarness()
    try await harness.enter(.recording, expanded: true, path: .panel)
    harness.shell.handlePanelDidBecomeKey()
    harness.capsule.isKeyWindow = false
    harness.shell.handlePanelDidResignKey()
    expectEscape(harness, owned: true, "another app")
}

@MainActor
@Test private func aRefusedEscapeRegistrationIsTriedAgain() async throws {
    let harness = ToggleHarness()
    await harness.started()
    harness.shortcuts.escapeFails = true
    _ = try harness.record()
    expectEscape(harness, owned: false, "refused")
    await harness.settle()
    harness.shortcuts.escapeFails = false
    harness.clock.wakeAll()
    await harness.waitUntil { harness.shortcuts.escapeBound }
    expectEscape(harness, owned: true, "retried")
}

@MainActor
@Test(arguments: [CapsuleToggleKey.dictate, .escape], Path.allCases)
private func aSecondPressDuringAMicrophoneStartCancels(key: CapsuleToggleKey, path: Path) async throws {
    let harness = ToggleHarness()
    await harness.started()
    harness.dictation.isAwaitingStart = true
    harness.press(.dictate, path)
    let id = try #require(harness.dictation.started.first?.taskID)
    expectEscape(harness, owned: true, "starting")
    harness.press(key, path)
    await harness.settle()
    #expect(harness.dictation.cancelled == [id])
    #expect(harness.dictation.finished.isEmpty)
    #expect(harness.dictation.started.count == 1)
    #expect(harness.state.activity == .none)
    #expect(harness.visible)
    expectEscape(harness, owned: false, "cancelled")
}

@MainActor
@Test(arguments: [CapsuleToggleKey.dictate, .escape], Path.allCases)
private func aSecondPressWhileModelsAreStillBeingCheckedStartsNothing(
    key: CapsuleToggleKey, path: Path
) async throws {
    let harness = ToggleHarness(heldModels: true)
    await harness.started()
    harness.press(.dictate, path)
    #expect(harness.shell.isDictationActive)
    expectEscape(harness, owned: true, "starting")
    harness.press(key, path)
    #expect(!harness.shell.isDictationActive)
    expectEscape(harness, owned: false, "cancelled")
    await harness.library?.release()
    await harness.settle()
    try await Task.sleep(nanoseconds: 20_000_000)
    await harness.settle()
    #expect(harness.dictation.started.isEmpty)
    #expect(harness.visible)

    harness.press(.dictate, path)
    await harness.waitUntil { harness.dictation.started.count == 1 }
    #expect(harness.dictation.started.count == 1)
}

@MainActor
@Test(arguments: [CapsuleToggleKey.read, .escape, .dictate], Path.allCases)
private func aPressWhileTheSelectionIsStillBeingFetchedCancelsTheReading(
    key: CapsuleToggleKey, path: Path
) async {
    let harness = ToggleHarness()
    await harness.started()
    let gate = Gate<SelectionReading>()
    harness.selection.selectionHook = { await gate.wait() }
    harness.press(.read, path)
    await harness.waitUntil { gate.waiting == 1 }
    #expect(gate.waiting == 1)
    expectEscape(harness, owned: true, "fetching")
    harness.press(key, path)
    gate.release(.text("Too late"))
    await harness.settle()
    #expect(harness.reading.started.isEmpty)
    #expect(harness.reading.stopped.isEmpty)
    #expect(harness.visible)
    if key == .dictate {
        #expect(harness.dictation.started.count == 1)
        #expect(harness.state.dictation?.phase == .recording)
    } else {
        #expect(harness.dictation.started.isEmpty)
        #expect(harness.state.activity == .none)
        expectEscape(harness, owned: false, "cancelled")
    }
}

@MainActor
@Test(arguments: [false, true])
private func escapeWithTheKeyboardWhileFinishingIntoTheDraftHidesOnceTheTextIsSafe(expanded: Bool) async throws {
    let harness = ToggleHarness()
    let id = try #require(try await harness.enter(.finishing, expanded: expanded, path: .panel))
    harness.press(.escape, .panel)
    #expect(harness.visible)
    harness.emit(.dictationFinished(taskID: id, remainingText: "Safe words"))
    await harness.settle()
    #expect(harness.state.draft == "Safe words")
    #expect(!harness.visible)
    #expect(harness.dictation.cancelled.isEmpty)
}
