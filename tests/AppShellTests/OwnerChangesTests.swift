import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
@testable import AmapoaniFeatures

typealias TextRange = AmapoaniCore.TextRange

@MainActor
private final class OwnerCommandKeyPassing: CommandKeyPassing {
    var passed: [(keyCode: UInt16, modifiers: CapsuleModifiers)] = []

    func passCommandKey(_ keyCode: UInt16, modifiers: CapsuleModifiers) async {
        passed.append((keyCode, modifiers))
    }
}

@MainActor
private final class OwnerReadingSound: ReadingSoundPlaying {
    var count = 0

    func playNothingToReadSound() {
        count += 1
    }
}

@MainActor
private final class OwnerCapsule: CapsulePresenting {
    var isKeyWindow = false
    var releaseKeyboardCount = 0
    var hideCount = 0
    var focusPanelCount = 0
    var focusEditorCount = 0
    var showCalls: [Bool] = []

    func render(_ state: CapsuleViewState) {}
    func updateMenu(_ menu: ShellMenuState) {}
    func show(place: Bool) { showCalls.append(place) }
    func hide() { hideCount += 1 }
    func releaseKeyboard() { releaseKeyboardCount += 1 }
    func focusPanel() { focusPanelCount += 1 }
    func focusEditorIfEditable() { focusEditorCount += 1 }
    func applyAppearance(_ appearance: AppearancePreference) {}
    func refreshBrandIcon() {}
    func resetPosition() {}
}

@MainActor
private final class OwnerHarness {
    let reading = FakeReadingCoordinator()
    let dictation = FakeDictationCoordinator()
    let workers = FakeSpeechWorkers()
    let clipboard = FakeShellClipboard()
    let selection = FakeShellSelection()
    let shortcuts = FakeShellShortcuts()
    let microphoneKey = FakeShellMicrophoneKey()
    let clock = FakeShellClock()
    let settings = FakeSettingsPresenter()
    let capsule = OwnerCapsule()
    let statusMenu = FakeStatusMenuPresenter()
    let terminator = FakeAppTerminator()
    let commandKey = OwnerCommandKeyPassing()
    let sound = OwnerReadingSound()
    let suiteName: String
    let defaults: UserDefaults
    let shell: AppShell

    init(modelStates: [ModelCapability: ModelState]? = nil) {
        suiteName = "local.ahampo.owner-changes.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let preferencesDefaults = defaults
        let library = modelStates.map { FakeModelLibrary(states: $0) }
        shell = AppShell(dependencies: AppShellDependencies(
            reading: reading,
            readingPreparation: ReadingRequestPreparer(settings: { ReadingSettings.load(from: preferencesDefaults) }),
            dictation: dictation,
            workers: workers,
            clipboard: clipboard,
            selection: selection,
            shortcuts: shortcuts,
            microphoneKey: microphoneKey,
            clock: clock,
            settings: settings,
            capsule: capsule,
            statusMenu: statusMenu,
            terminator: terminator,
            defaults: defaults,
            configuration: AppShellConfiguration(focusPolicy: .afterShortcut),
            modelLibrary: library,
            commandKeyPassing: commandKey,
            readingSound: sound
        ))
    }

    deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    func waitUntil(timeoutMilliseconds: Int = 1_000, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
        while !condition() && ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}

@Test func summonShortcutHasAThirdStoredChoiceAndKeepsTheOldOnes() throws {
    let suite = "local.ahampo.summon.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = Preferences(defaults: defaults)
    #expect(preferences.shortcut == .commandControlA)
    for (raw, expected) in [(0, SummonShortcut.optionShiftSpace), (1, .controlShiftSpace), (2, .commandControlA)] {
        defaults.set(raw, forKey: PreferenceKey.shortcut)
        #expect(preferences.shortcut == expected)
    }
    defaults.set(SummonShortcut.controlShiftSpace.rawValue, forKey: PreferenceKey.shortcut)
    #expect(preferences.shortcut == .controlShiftSpace)
}

@MainActor
@Test func summonShortcutAgainHidesTheCapsuleWhileReading() async {
    let harness = OwnerHarness()
    harness.selection.selectionResult = .text("Read this")
    harness.shell.start()
    harness.shell.handle(.hide)
    harness.shell.handleSummonShortcut()
    harness.shell.handle(.readAloud)
    await harness.waitUntil { harness.reading.started.count == 1 }
    #expect(harness.shell.store.state.activity != .none)

    harness.shell.handleSummonShortcut()
    #expect(!harness.shell.store.state.isVisible)
    #expect(harness.shell.store.state.activity == .none)
}

@MainActor
@Test func summonAndMicrophoneStopRecordingAndKeepFailedDictationVisible() {
    for useMicrophone in [false, true] {
        let recording = OwnerHarness()
        recording.shell.start()
        recording.capsule.isKeyWindow = true
        recording.shell.handle(.startDictation)
        let recordingTask = recording.dictation.started[0].taskID
        recording.dictation.emit(.segment(taskID: recordingTask, text: "kept words"))
        let recordingHides = recording.capsule.hideCount
        press(recording, useMicrophone: useMicrophone)
        #expect(recording.shell.store.state.dictation?.phase == .finishing)
        #expect(recording.shell.store.state.isVisible)
        #expect(recording.capsule.hideCount == recordingHides)
        #expect(recording.dictation.cancelled.isEmpty)

        let failed = OwnerHarness()
        failed.shell.start()
        failed.capsule.isKeyWindow = true
        failed.shell.handle(.startDictation)
        let failedTask = failed.dictation.started[0].taskID
        failed.shell.handle(.finishDictation)
        failed.dictation.emit(.failed(taskID: failedTask, message: "Temporary failure", recordingKept: true))
        failed.dictation.emit(.failed(taskID: failedTask, message: "Still failed", recordingKept: true))
        let failedHides = failed.capsule.hideCount
        press(failed, useMicrophone: useMicrophone)
        #expect(failed.shell.store.state.dictation?.phase == .failed)
        #expect(!failed.shell.store.state.isVisible)
        #expect(failed.capsule.hideCount == failedHides + 1)
        #expect(failed.dictation.cancelled.isEmpty)
    }
}

@MainActor
private func press(_ harness: OwnerHarness, useMicrophone: Bool) {
    if useMicrophone {
        harness.shell.handleMicrophoneShortcut()
    } else {
        harness.shell.handleSummonShortcut()
    }
}

@MainActor
@Test func summonWhileFinishingHidesOnceTheWordsAreSafeInTheDraft() {
    let harness = OwnerHarness()
    harness.shell.start()
    harness.capsule.isKeyWindow = true
    harness.shell.handle(.startDictation)
    let taskID = harness.dictation.started[0].taskID
    harness.shell.handle(.finishDictation)

    harness.shell.handleSummonShortcut()
    #expect(harness.shell.store.state.dictation?.phase == .finishing)
    #expect(harness.shell.store.state.isVisible)

    harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "kept words"))
    #expect(!harness.shell.store.state.isVisible)
    #expect(harness.shell.store.state.draft.contains("kept words"))

    harness.shell.handleSummonShortcut()
    #expect(harness.shell.store.state.isVisible)
    #expect(harness.shell.store.state.draft.contains("kept words"))
}

@MainActor
@Test func quitWhileRecordingStopsThenTheNextQuitEndsTheApp() {
    let harness = OwnerHarness()
    harness.shell.start()
    harness.capsule.isKeyWindow = true
    harness.shell.handle(.startDictation)
    let taskID = harness.dictation.started[0].taskID

    harness.shell.handle(.quit)
    #expect(harness.terminator.terminateCount == 0)
    #expect(harness.shell.store.state.dictation?.phase == .finishing)

    harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "kept words"))
    #expect(harness.terminator.terminateCount == 0)

    harness.shell.handle(.quit)
    #expect(harness.terminator.terminateCount == 1)
}

@MainActor
@Test func quitWhileRecordingIsForgottenWhenTranscriptionFails() {
    let harness = OwnerHarness()
    harness.shell.start()
    harness.capsule.isKeyWindow = true
    harness.shell.handle(.startDictation)
    let taskID = harness.dictation.started[0].taskID

    harness.shell.handle(.quit)
    harness.dictation.emit(.failed(taskID: taskID, message: "First failure", recordingKept: true))
    harness.dictation.emit(.failed(taskID: taskID, message: "Still failed", recordingKept: true))

    #expect(harness.terminator.terminateCount == 0)
    #expect(harness.shell.store.state.isVisible)
    #expect(harness.shell.store.state.dictation?.phase == .failed)
}

@MainActor
@Test func commandKeyFromTheSmallCapsuleReachesTheAppInFrontOnce() async {
    let harness = OwnerHarness()
    harness.shell.start()
    harness.capsule.isKeyWindow = true
    harness.shell.handle(.passCommandKeyToFront(key: "v", keyCode: 9, modifiers: .command))
    for _ in 0..<4 {
        await Task.yield()
    }
    #expect(harness.capsule.releaseKeyboardCount == 1)
    #expect(harness.commandKey.passed.count == 1)
    #expect(harness.commandKey.passed.first?.keyCode == 9)
    #expect(harness.commandKey.passed.first?.modifiers == .command)
}

@MainActor
@Test func nothingToReadAsksForOneSoftSoundWithTheMessage() async {
    let harness = OwnerHarness()
    harness.selection.selectionResult = .empty
    harness.shell.start()
    harness.shell.handle(.readAloud)
    await harness.waitUntil { harness.shell.store.state.message == "Select text or type a draft." }
    #expect(harness.shell.store.state.message == "Select text or type a draft.")
    #expect(harness.sound.count == 1)
}

@MainActor
@Test func noSoundWhenThereIsTextPermissionIsMissingOrAModelIsNotSetUp() async {
    let withText = OwnerHarness()
    withText.selection.selectionResult = .empty
    withText.shell.start()
    withText.shell.handle(.changeDraft(text: "Hello", selection: TextRange(location: 5, length: 0)))
    withText.shell.handle(.readAloud)
    await withText.waitUntil { withText.reading.started.count == 1 }
    #expect(withText.sound.count == 0)

    let withoutPermission = OwnerHarness()
    withoutPermission.selection.selectionResult = .permissionMissing
    withoutPermission.shell.start()
    withoutPermission.shell.handle(.readAloud)
    await withoutPermission.waitUntil { !withoutPermission.shell.store.state.message.isEmpty }
    #expect(withoutPermission.shell.store.state.message.contains("Allow Amapoani"))
    #expect(withoutPermission.sound.count == 0)

    let withoutModel = OwnerHarness(modelStates: [.reading: .missing, .dictation: .missing])
    withoutModel.selection.selectionResult = .empty
    withoutModel.shell.start()
    withoutModel.shell.handle(.readAloud)
    await withoutModel.waitUntil { withoutModel.shell.store.state.message.contains("not set up") }
    #expect(withoutModel.shell.store.state.message.contains("not set up"))
    #expect(withoutModel.sound.count == 0)
}

@MainActor
@Test func emptyingTheDraftAfterAPauseAsksForOneSound() async {
    let harness = OwnerHarness()
    harness.selection.selectionResult = .empty
    harness.shell.start()
    harness.shell.handle(.changeDraft(text: "Hello there", selection: TextRange(location: 11, length: 0)))
    harness.shell.handle(.expand)
    harness.shell.handle(.readAloud)
    await harness.waitUntil { harness.reading.started.count == 1 }
    let taskID = harness.reading.started[0].taskID
    harness.reading.emit(.playing(taskID: taskID))
    harness.reading.emit(.progress(taskID: taskID, progress: ReadingProgress(
        elapsedMilliseconds: 800,
        totalMilliseconds: 3_000,
        spokenWordRange: TextRange(location: 0, length: 5)
    )))
    harness.shell.handle(.clickFollowAlongText)
    harness.shell.handle(.clearDraft)
    harness.shell.handle(.togglePlayback)
    #expect(harness.shell.store.state.message == "Select text or type a draft.")
    #expect(harness.sound.count == 1)
}
