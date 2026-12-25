import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

@Suite("AppShell")
@MainActor
struct AppShellTests {
    @Test func startWiresShortcutsMenuAppearanceAndRevealsCapsule() {
        let harness = ShellHarness()
        harness.defaults.set(SummonShortcut.controlShiftSpace.rawValue, forKey: PreferenceKey.shortcut)
        harness.defaults.set(AppearancePreference.dark.rawValue, forKey: PreferenceKey.appearance)

        harness.shell.start()

        #expect(harness.shortcuts.summonHandler != nil)
        #expect(harness.shortcuts.microphoneHandler != nil)
        #expect(harness.shortcuts.boundSummonOptions == [1])
        #expect(harness.capsule.appearances.last == .dark)
        #expect(harness.capsule.refreshBrandIconCount >= 1)
        #expect(harness.capsule.showCalls == [true])
        #expect(harness.store.state.isVisible)
        #expect(harness.statusMenu.states.last?.summonOption == 1)
        #expect(harness.statusMenu.states.last?.summonAvailable == true)
        #expect(harness.capsule.updatedMenus.last != nil)
        #expect(harness.settings.showCalls.isEmpty)
    }

    @Test func previewBesideInstalledAppKeepsTheGlobalShortcut() {
        let config = AppShellConfiguration(
            bundleIdentifier: "local.ahampo.preview",
            hasInstalledAppRunning: true,
            modelsReady: false
        )
        let harness = ShellHarness(configuration: config)

        harness.shell.start()

        #expect(!harness.shortcuts.boundSummonOptions.isEmpty)
        #expect(harness.shortcuts.summonHandler != nil)
        #expect(harness.settings.showCalls == [true])
        #expect(harness.store.state.isVisible)
    }

    @Test func firstRunOpensModelsSettingsForInstalledIdentifierOnly() {
        let config = AppShellConfiguration(
            bundleIdentifier: "local.ahampo.capsule",
            hasInstalledAppRunning: false,
            modelsReady: false
        )
        let harness = ShellHarness(configuration: config)

        harness.shell.start()

        #expect(harness.settings.showCalls == [true])
    }

    @Test func changeDraftAppliesSynchronouslyBeforeReturning() {
        let harness = ShellHarness()
        harness.shell.start()
        harness.shell.handle(.expand)

        harness.shell.handle(.changeDraft(text: "Hello world", selection: TextRange(location: 11, length: 0)))

        #expect(harness.store.state.draft == "Hello world")
        #expect(harness.store.viewState.text == "Hello world")
        #expect(harness.capsule.renderedStates.last?.text == "Hello world")
        #expect(harness.capsule.renderedStates.last?.cursor == 11)
    }

    @Test func summonAndMicrophoneShortcutsToggleVisibilityCorrectly() {
        let harness = ShellHarness()
        harness.shell.start()

        harness.capsule.isKeyWindow = true
        harness.shell.handleSummonShortcut()
        #expect(!harness.store.state.isVisible)
        #expect(harness.capsule.hideCount == 1)

        harness.shell.handleSummonShortcut()
        #expect(harness.store.state.isVisible)

        harness.capsule.isKeyWindow = false
        harness.shell.handlePanelDidResignKey()
        harness.shell.handleSummonShortcut()
        #expect(!harness.store.state.isVisible)

        harness.shell.handleMicrophoneShortcut()
        #expect(harness.store.state.isVisible)

        harness.shell.handleMicrophoneShortcut()
        #expect(!harness.store.state.isVisible)
    }

    @Test func clipboardPasteAndCopyRouteThroughShellClipboard() async {
        let harness = ShellHarness()
        harness.shell.start()
        harness.clipboard.readResult = .text("Clipboard text")

        harness.shell.handle(.pasteDraft)
        await Task.yield()
        await Task.yield()

        #expect(harness.clipboard.readCount == 1)
        #expect(harness.store.state.draft == "Clipboard text")
        #expect(harness.store.state.isExpanded)

        harness.shell.handle(.selectDraft(TextRange(location: 0, length: 9)))
        harness.clipboard.readResult = .text("Updated")
        harness.shell.handle(.pasteAtCursor)
        await Task.yield()
        await Task.yield()

        #expect(harness.store.state.draft == "Updated text")

        harness.shell.handle(.undoDraft)
        #expect(harness.store.state.draft == "Clipboard text")

        harness.shell.handle(.redoDraft)
        #expect(harness.store.state.draft == "Updated text")

        harness.shell.handle(.copyDraft)
        await Task.yield()
        await Task.yield()
        #expect(harness.clipboard.copiedTexts == ["Updated text"])

        harness.shell.handle(.clearDraft)
        #expect(harness.store.state.draft.isEmpty)
    }

    @Test func readAloudPrefersSelectionAndFallsBackToDraftOrMessage() async throws {
        let harness = ShellHarness()
        harness.shell.start()
        harness.selection.selectionResult = .text("Selected words")

        harness.shell.handle(.readAloud)
        await harness.waitUntil { !harness.reading.started.isEmpty }

        let firstStart = try #require(harness.reading.started.first)
        #expect(firstStart.request.source == .selection)
        #expect(firstStart.request.text == "Selected words")

        let taskID = firstStart.taskID
        harness.reading.emit(.playing(taskID: taskID))
        #expect(harness.store.state.phase == .playing)

        harness.reading.emit(.progress(
            taskID: taskID,
            progress: ReadingProgress(elapsedMilliseconds: 500, totalMilliseconds: 2_000, spokenWordRange: TextRange(location: 0, length: 8))
        ))
        #expect(harness.store.viewState.elapsedMilliseconds == 500)
        #expect(harness.store.viewState.totalMilliseconds == 2_000)

        harness.shell.handle(.togglePlayback)
        #expect(harness.reading.paused == [taskID])

        harness.shell.handle(.togglePlayback)
        #expect(harness.reading.resumed == [taskID])

        harness.shell.handle(.seek(toMilliseconds: 1_200))
        #expect(harness.reading.seeks.first?.milliseconds == 1_200)

        harness.shell.handle(.setSpeed(percent: 150))
        #expect(harness.reading.speeds.first?.percent == 150)

        harness.shell.handle(.stopPlayback)
        #expect(harness.reading.stopped == [taskID])
        #expect(harness.store.state.activity == .none)

        harness.selection.selectionResult = .empty
        harness.shell.handle(.changeDraft(text: "Draft paragraph", selection: TextRange(location: 0, length: 0)))
        harness.shell.handle(.readAloud)
        await harness.waitUntil { harness.reading.started.count == 2 }
        #expect(harness.reading.started.count == 2)
        #expect(harness.reading.started[1].request.source == .draft)
        #expect(harness.reading.started[1].request.text == "Draft paragraph")

        harness.shell.handle(.stopPlayback)
        harness.shell.handle(.clearDraft)
        harness.selection.selectionResult = .permissionMissing
        harness.shell.handle(.readAloud)
        await harness.waitUntil { harness.store.state.message.contains("Privacy & Security") }
        #expect(harness.store.state.message.contains("Privacy & Security"))

        harness.selection.selectionResult = .empty
        harness.shell.handle(.readAloud)
        await harness.waitUntil { harness.store.state.message == "Select text or type a draft." }
        #expect(harness.store.state.message == "Select text or type a draft.")
    }

    @Test func editedDraftWhilePausedRestartsFreshReadingSnapshot() async throws {
        let harness = ShellHarness()
        harness.shell.start()
        harness.selection.selectionResult = .empty
        harness.shell.handle(.changeDraft(text: "First draft", selection: TextRange(location: 11, length: 0)))

        harness.shell.handle(.readAloud)
        await harness.waitUntil { !harness.reading.started.isEmpty }
        let firstTask = try #require(harness.reading.started.first).taskID
        harness.reading.emit(.playing(taskID: firstTask))
        harness.shell.handle(.togglePlayback)
        harness.shell.handle(.changeDraft(text: "Edited draft", selection: TextRange(location: 12, length: 0)))
        harness.shell.handle(.togglePlayback)

        #expect(harness.reading.stopped == [firstTask])
        #expect(harness.reading.started.count == 2)
        #expect(harness.reading.started[1].request.text == "Edited draft")
    }

    @Test func dictationLifecycleAndDeliveryWireAllEffectsAndEvents() async throws {
        let harness = ShellHarness()
        harness.selection.destinationResult = .destination(ShellHarness.verifiedDestination(label: "Notes"))
        harness.shell.start()
        await harness.waitUntil { harness.store.state.invocation?.destination != nil }

        harness.capsule.isKeyWindow = true
        harness.shell.handle(.startDictation)
        let firstDictation = try #require(harness.dictation.started.first)
        let taskID = firstDictation.taskID
        #expect(firstDictation.destination == .verified(label: "Notes"))

        harness.dictation.emit(.elapsed(taskID: taskID, milliseconds: 1_500))
        #expect(harness.store.viewState.elapsedMilliseconds == 1_500)

        harness.dictation.emit(.preview(taskID: taskID, text: "Hello"))
        #expect(harness.store.viewState.previewText == "Hello")

        harness.shell.handle(.toggleDictationPause)
        #expect(harness.dictation.paused == [taskID])
        harness.shell.handle(.toggleDictationPause)
        #expect(harness.dictation.resumed == [taskID])

        harness.dictation.emit(.segment(taskID: taskID, text: "Hello"))
        harness.shell.handle(.finishDictation)
        #expect(harness.dictation.finished == [taskID])

        harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "world"))
        #expect(harness.dictation.delivered.count == 1)
        #expect(harness.dictation.delivered[0].text == "Hello world")

        harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
        #expect(harness.store.state.activity == .none)
    }

    @Test func serviceReadRejectsEmptyAndActiveDictationIncludingDelivery() async throws {
        let harness = ShellHarness()
        harness.selection.destinationResult = .destination(ShellHarness.verifiedDestination())
        harness.shell.start()
        await harness.waitUntil { harness.store.state.invocation?.destination != nil }

        #expect(harness.shell.handleServiceRead(text: "   \n ") != nil)

        harness.capsule.isKeyWindow = true
        harness.shell.handle(.startDictation)
        let taskID = try #require(harness.dictation.started.first).taskID
        #expect(harness.shell.handleServiceRead(text: "Read me") != nil)

        harness.shell.handle(.finishDictation)
        harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "Dictated"))
        #expect(harness.store.state.phase == .delivering)
        #expect(harness.shell.handleServiceRead(text: "Read me") != nil)

        harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
        #expect(harness.shell.handleServiceRead(text: "Service selection") == nil)
        #expect(harness.reading.started.count == 1)
        #expect(harness.reading.started[0].request.text == "Service selection")

        #expect(harness.shell.handleServiceRead(text: "Second selection") == nil)
        #expect(harness.reading.stopped.count == 1)
        #expect(harness.reading.started.count == 2)
        #expect(harness.reading.started[1].request.text == "Second selection")
    }

    @Test func menusAndCommandsUpdatePreferencesAndShellState() {
        let harness = ShellHarness()
        harness.shell.start()

        harness.shell.handleMenuCommand(.voice(.emma))
        #expect(Preferences(defaults: harness.defaults).readingVoice == .emma)
        harness.shell.handleMenuCommand(.voice(.dora))
        #expect(Preferences(defaults: harness.defaults).spanishReadingVoice == .dora)
        harness.shell.handleMenuCommand(.speed(percent: 125))
        #expect(Preferences(defaults: harness.defaults).readingSpeedPercent == 125)
        harness.shell.handleMenuCommand(.language(.spanish))
        #expect(Preferences(defaults: harness.defaults).speechLanguage == .spanish)
        harness.shell.handleMenuCommand(.settings)
        #expect(harness.settings.showCalls == [false])

        harness.shell.handleCommand(.toggleDraft)
        #expect(harness.store.state.isExpanded)
        harness.shell.handle(.changeDraft(text: "Notes", selection: TextRange(location: 5, length: 0)))
        harness.shell.handleCommand(.copyDraft)
        harness.shell.handleCommand(.clearDraft)
        #expect(harness.store.state.draft.isEmpty)
        harness.shell.handleCommand(.editDraft)
        #expect(harness.capsule.focusCount >= 1)

        let menuEntries = ShellMenuBuilder.entries(for: ShellMenuState(textMode: .followAlong))
        #expect(menuEntries.contains { $0.id == "voice" })
        #expect(menuEntries.contains { $0.id == "speed" })
        #expect(menuEntries.contains { $0.id == "language" })
        #expect(menuEntries.contains { $0.id == "textMode" })
        #expect(menuEntries.contains { $0.id == "settings" })
    }

    @Test func automaticUnloadCountsSleepAndReschedulesEarlyTick() throws {
        let harness = ShellHarness()
        harness.defaults.set(5, forKey: PreferenceKey.idleMinutes)
        harness.shell.start()
        harness.shell.handle(.changeDraft(text: "Temp note", selection: TextRange(location: 9, length: 0)))

        harness.shell.handle(.hide)
        #expect(!harness.store.state.isVisible)
        #expect(harness.clock.scheduledDelay == 300_005)

        harness.clock.advance(byMilliseconds: 200_000)
        harness.clock.fireScheduled()
        #expect(harness.workers.unloadCalls.isEmpty)
        #expect(harness.clock.scheduledDelay == 100_005)

        harness.clock.advance(byMilliseconds: 100_000)
        harness.shell.handleDidWake()
        let unload = try #require(harness.workers.unloadCalls.first)
        #expect(unload.reading == true)
        #expect(unload.dictation == true)
        #expect(harness.store.state.draft.isEmpty)
    }

    @Test func keepLoadedPreventsIdleUnload() {
        let harness = ShellHarness()
        harness.defaults.set(true, forKey: PreferenceKey.keepLoaded)
        harness.defaults.set(1, forKey: PreferenceKey.idleMinutes)
        harness.shell.start()

        harness.shell.handle(.hide)
        #expect(harness.clock.scheduledDelay == nil)

        harness.clock.advance(byMilliseconds: 120_000)
        harness.shell.handleDidWake()
        #expect(harness.workers.unloadCalls.isEmpty)
    }

    @Test func malformedPreferencesClampSafelyAndPositionResets() {
        let harness = ShellHarness()
        harness.defaults.set(-1, forKey: PreferenceKey.idleMinutes)
        harness.defaults.set(999, forKey: PreferenceKey.appearance)
        harness.defaults.set(999, forKey: PreferenceKey.capsulePosition)
        harness.defaults.set(["x": 120.0, "y": 40.0], forKey: PreferenceKey.capsuleOrigin)

        harness.shell.start()
        harness.shell.handlePreferencesChanged()
        #expect(harness.store.state.idleMilliseconds == 60_000)
        #expect(harness.capsule.appearances.last == .system)

        harness.shell.handlePositionReset()
        #expect(harness.defaults.object(forKey: PreferenceKey.capsuleOrigin) == nil)
        #expect(harness.capsule.resetPositionCount == 1)
    }

    @Test func microphoneKeyConfigurationAndQuitReleaseCleanly() async {
        let harness = ShellHarness()
        harness.defaults.set(true, forKey: PreferenceKey.microphoneKeyShortcut)
        harness.microphoneKey.configureResult = .active
        harness.shell.start()
        await Task.yield()
        await Task.yield()

        #expect(harness.shortcuts.boundMicrophoneStates.last == true)
        #expect(harness.microphoneKey.configureCalls == [true])
        #expect(harness.settings.microphoneStatuses.last == .active)
        #expect(harness.statusMenu.states.last?.microphoneReady == true)

        let started = ContinuousClock.now
        harness.shell.handle(.quit)
        let elapsed = ContinuousClock.now - started

        #expect(harness.shortcuts.unbindAllCount == 1)
        #expect(harness.microphoneKey.releaseOnQuitCount == 1)
        #expect(harness.workers.unloadCalls.count == 1)
        #expect(harness.terminator.terminateCount == 1)
        #expect(elapsed < .milliseconds(500))
    }

    @Test func shortcutShowsCapsuleWithin100Milliseconds() {
        let harness = ShellHarness()
        harness.shell.start()
        harness.shell.handle(.hide)

        let start = ContinuousClock.now
        harness.shell.handleSummonShortcut()
        let elapsed = ContinuousClock.now - start

        #expect(harness.store.state.isVisible)
        #expect(elapsed < .milliseconds(100))
    }
}
