import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

@MainActor
private final class FocusCapsule: CapsulePresenting {
    var isKeyWindow = false
    var focusPanelCount = 0
    var focusEditorCount = 0
    var releaseKeyboardCount = 0
    var hideCount = 0
    var showCalls: [Bool] = []
    var appearances: [AppearancePreference] = []
    var refreshBrandIconCount = 0
    var resetPositionCount = 0

    func render(_ state: CapsuleViewState) {}
    func updateMenu(_ menu: ShellMenuState) {}
    func show(place: Bool) { showCalls.append(place) }
    func hide() { hideCount += 1 }
    func releaseKeyboard() { releaseKeyboardCount += 1 }
    func focusPanel() { focusPanelCount += 1 }
    func focusEditorIfEditable() { focusEditorCount += 1 }
    func applyAppearance(_ appearance: AppearancePreference) { appearances.append(appearance) }
    func refreshBrandIcon() { refreshBrandIconCount += 1 }
    func resetPosition() { resetPositionCount += 1 }
}

@MainActor
private final class FocusHarness {
    let reading = FakeReadingCoordinator()
    let dictation = FakeDictationCoordinator()
    let workers = FakeSpeechWorkers()
    let clipboard = FakeShellClipboard()
    let selection = FakeShellSelection()
    let shortcuts = FakeShellShortcuts()
    let microphoneKey = FakeShellMicrophoneKey()
    let clock = FakeShellClock()
    let settings = FakeSettingsPresenter()
    let capsule = FocusCapsule()
    let statusMenu = FakeStatusMenuPresenter()
    let terminator = FakeAppTerminator()
    let suiteName: String
    let defaults: UserDefaults
    let shell: AppShell

    init(focusPolicy: CapsuleFocusPolicy = .afterShortcut) {
        suiteName = "local.ahampo.focus-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let preferencesDefaults = defaults
        let dependencies = AppShellDependencies(
            reading: reading,
            readingPreparation: ReadingRequestPreparer(
                settings: { ReadingSettings.load(from: preferencesDefaults) }),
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
            configuration: AppShellConfiguration(focusPolicy: focusPolicy)
        )
        shell = AppShell(dependencies: dependencies)
    }

    deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    func settle() async {
        for _ in 0..<30 {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}

@Test func defaultFocusPolicyIsAfterShortcut() {
    #expect(AppShellConfiguration().focusPolicy == .afterShortcut)
}

@MainActor
@Test func launchReopenAndMenuTakeTheKeyboard() async {
    let harness = FocusHarness()
    harness.shell.start()
    await harness.settle()
    #expect(harness.capsule.focusPanelCount == 1)
    #expect(harness.capsule.focusEditorCount == 0)

    harness.shell.handle(.hide)
    harness.shell.handleReopen()
    await harness.settle()
    #expect(harness.capsule.focusPanelCount == 2)

    harness.shell.handle(.hide)
    harness.shell.handle(.showCapsule)
    await harness.settle()
    #expect(harness.capsule.focusPanelCount == 3)
}

@MainActor
@Test func shortcutTakesTheKeyboardAndKeepsItForEveryActivity() async {
    let harness = FocusHarness()
    harness.shell.start()
    await harness.settle()
    harness.shell.handle(.hide)

    harness.shell.handleSummonShortcut()
    await harness.settle()
    #expect(harness.capsule.focusPanelCount >= 1)

    let afterIdle = harness.capsule.focusPanelCount
    harness.shell.handle(.startDictation)
    if let taskID = harness.dictation.started.first?.taskID {
        harness.dictation.emit(.destinationResolved(taskID: taskID, destination: .draft))
        harness.dictation.emit(.recordingStarted(taskID: taskID))
    }
    #expect(harness.capsule.focusPanelCount > afterIdle)
    harness.shell.handle(.cancelDictation)

    let afterDictation = harness.capsule.focusPanelCount
    harness.shell.handle(.changeDraft(text: "Notes", selection: TextRange(location: 5, length: 0)))
    harness.shell.handle(.readAloud)
    await harness.settle()
    #expect(harness.capsule.focusPanelCount > afterDictation)
    harness.shell.handle(.stopPlayback)

    harness.shell.handle(.expand)
    harness.shell.handle(.editDraft)
    #expect(harness.capsule.focusEditorCount >= 1)
}

@MainActor
@Test func hidingAndInsertingGiveTheKeyboardBack() async {
    let harness = FocusHarness()
    harness.selection.destinationResult = .destination(ShellHarness.verifiedDestination())
    harness.shell.start()
    await harness.settle()

    harness.shell.handle(.hide)
    #expect(harness.capsule.releaseKeyboardCount == 1)

    harness.shell.handleSummonShortcut()
    await harness.settle()
    harness.capsule.isKeyWindow = true
    harness.shell.handle(.startDictation)
    let taskID = harness.dictation.started.first?.taskID
    #expect(taskID != nil)
    harness.shell.handle(.finishDictation)
    harness.dictation.emit(.dictationFinished(taskID: taskID!, remainingText: "Hello"))
    harness.dictation.emit(.deliveryCompleted(taskID: taskID!, outcome: .confirmed))
    #expect(harness.capsule.releaseKeyboardCount == 2)
}

@MainActor
@Test func shortcutShowsAKeptFailedRecordingWithTheKeyboard() async throws {
    let harness = FocusHarness()
    harness.shell.start()
    await harness.settle()
    harness.shell.handle(.hide)
    harness.shell.handleSummonShortcut()
    await harness.settle()
    harness.shell.handle(.startDictation)
    let taskID = try #require(harness.dictation.started.first?.taskID)
    harness.shell.handle(.finishDictation)
    harness.dictation.emit(.failed(taskID: taskID, message: "First failure", recordingKept: true))
    harness.dictation.emit(.failed(taskID: taskID, message: "Second failure", recordingKept: true))
    harness.shell.handle(.hide)
    let before = harness.capsule.focusPanelCount

    harness.shell.handle(.showCapsule)
    await harness.settle()
    #expect(harness.capsule.focusPanelCount == before + 1)
    harness.shell.handle(.hide)

    harness.shell.handleSummonShortcut()
    #expect(harness.capsule.focusPanelCount == before + 2)
    await harness.settle()
    #expect(harness.capsule.focusPanelCount == before + 2)
}
