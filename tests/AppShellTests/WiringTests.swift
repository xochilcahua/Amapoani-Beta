import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
@testable import AmapoaniFeatures

private actor WiringFakeModelLibrary: ModelLibraryControlling {
    private var states: [ModelCapability: ModelState]
    private var continuations: [UUID: AsyncStream<(ModelCapability, ModelState)>.Continuation] = [:]
    private var locations: [URL] = []
    private var refreshDelayNanoseconds: UInt64
    private(set) var events: [String] = []
    private let root: URL

    init(
        reading: ModelState = .missing,
        dictation: ModelState = .missing,
        refreshDelayNanoseconds: UInt64 = 0,
        root: URL = URL(fileURLWithPath: "/tmp/wiring-fake-models", isDirectory: true)
    ) {
        self.states = [.reading: reading, .dictation: dictation]
        self.refreshDelayNanoseconds = refreshDelayNanoseconds
        self.root = root
    }

    func setState(_ state: ModelState, for capability: ModelCapability) {
        states[capability] = state
        for continuation in continuations.values {
            continuation.yield((capability, state))
        }
    }

    func state(for capability: ModelCapability) -> ModelState {
        states[capability] ?? .missing
    }

    func updates() -> AsyncStream<(ModelCapability, ModelState)> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: (ModelCapability, ModelState).self)
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.drop(id) }
        }
        return stream
    }

    private func drop(_ id: UUID) {
        continuations[id] = nil
    }

    func refresh(_ capability: ModelCapability) async -> ModelState {
        events.append("refresh:\(capability.rawValue)")
        if refreshDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: refreshDelayNanoseconds)
        }
        let current = states[capability] ?? .missing
        for continuation in continuations.values {
            continuation.yield((capability, current))
        }
        return current
    }

    @discardableResult
    func prepare(_ capability: ModelCapability, using preparer: @escaping ModelPreparer) async throws -> ModelState {
        events.append("prepare:\(capability.rawValue)")
        setState(.preparing, for: capability)
        try await preparer(capability, assetDirectory(for: capability))
        setState(.ready, for: capability)
        return .ready
    }

    func remove(_ capability: ModelCapability) async throws {
        events.append("remove:\(capability.rawValue)")
        setState(.missing, for: capability)
    }

    func preparedBuild(for capability: ModelCapability) async -> String? {
        states[capability] == .ready ? "test-build" : nil
    }

    func notice(for capability: ModelCapability) async -> String? {
        nil
    }

    nonisolated func assetDirectory(for capability: ModelCapability) -> URL {
        root.appendingPathComponent(capability.folderName, isDirectory: true)
    }

    func diskUsage(for capability: ModelCapability) -> Int64 {
        states[capability] == .ready ? 1024 : 0
    }

    func updateSearchLocations(_ locations: [URL]) {
        self.locations = locations
    }

    func currentSearchLocations() -> [URL] {
        locations
    }
}

private final class NoopPreparationProvider: SettingsModelPreparationProviding {
    func preparer(for capability: ModelCapability) -> ModelPreparer {
        { _, _ in }
    }
}

@MainActor
private final class RecordingChangeGuard: SettingsModelChangeGuard {
    var allowed = true
    var events: [String] = []
    var unloadDelayNanoseconds: UInt64 = 10_000_000

    func canModifyModels() -> Bool {
        allowed
    }

    func willModifyModel(_ capability: ModelCapability?) {
        events.append("sync-modify:\(capability?.rawValue ?? "all")")
    }

    func prepareForModelChange(_ capability: ModelCapability?) async {
        events.append("unload-start:\(capability?.rawValue ?? "all")")
        if unloadDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: unloadDelayNanoseconds)
        }
        events.append("unload-done:\(capability?.rawValue ?? "all")")
    }
}

@MainActor
private final class TrackingSettingsPresenter: SettingsPresenting {
    var showCalls: [Bool] = []
    var microphoneStatuses: [MicrophoneKey.Status] = []
    var refreshCount = 0
    var stopVoicePreviewCount = 0
    var cancelMicrophoneCheckCount = 0
    var isMicrophoneCheckRunning = false

    func show(openModels: Bool) {
        showCalls.append(openModels)
    }

    func updateMicrophoneKeyStatus(_ status: MicrophoneKey.Status) {
        microphoneStatuses.append(status)
    }

    func refreshPreferences() {
        refreshCount += 1
    }

    func stopVoicePreview() {
        stopVoicePreviewCount += 1
    }

    func cancelMicrophoneCheck() {
        cancelMicrophoneCheckCount += 1
        isMicrophoneCheckRunning = false
    }
}

@MainActor
private final class PlacementTrackingCapsulePresenter: CapsulePresenting {
    var isKeyWindow = false
    var renderedStates: [CapsuleViewState] = []
    var refreshPlacementCount = 0

    func render(_ state: CapsuleViewState) {
        renderedStates.append(state)
    }

    func updateMenu(_ menu: ShellMenuState) {}
    func show(place: Bool) {}
    func hide() {}
    func focusEditorIfEditable() {}
    func applyAppearance(_ appearance: AppearancePreference) {}
    func refreshBrandIcon() {}
    func resetPosition() {}

    func refreshPlacementPreferences() {
        refreshPlacementCount += 1
    }
}

@MainActor
@Suite("W4-3 Wiring", .serialized)
struct WiringTests {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "local.ahampo.w43.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func waitUntil(timeoutMilliseconds: Int = 1_000, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
        while !condition() && ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    @Test("Launch reads model library without blocking main actor and modelsReady follows real state")
    func launchReadsModelsAsynchronouslyAndTracksRealState() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WiringFakeModelLibrary(
            reading: .ready,
            dictation: .ready,
            refreshDelayNanoseconds: 60_000_000
        )
        let settings = TrackingSettingsPresenter()
        let capsule = PlacementTrackingCapsulePresenter()
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: FakeReadingCoordinator(),
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: FakeDictationCoordinator(),
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: FakeShellSelection(),
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: settings,
            capsule: capsule,
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.capsule",
                hasInstalledAppRunning: false,
                modelsReady: false
            ),
            modelLibrary: library
        ))

        let clock = ContinuousClock()
        let start = clock.now
        shell.start()
        let elapsed = start.duration(to: clock.now)
        let ms = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        #expect(ms < 50.0)

        await waitUntil { shell.modelsReady }
        #expect(shell.modelsReady == true)
        #expect(settings.showCalls.isEmpty)
    }

    @Test("Missing model shows short message to Settings -> Models and setup enables feature without restart")
    func missingModelShowsMessageAndSetupEnablesFeatureWithoutRestart() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WiringFakeModelLibrary(reading: .missing, dictation: .missing)
        let reading = FakeReadingCoordinator()
        let dictation = FakeDictationCoordinator()
        let settings = TrackingSettingsPresenter()
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Hello world.")
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: reading,
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: dictation,
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: selection,
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: settings,
            capsule: PlacementTrackingCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.capsule",
                hasInstalledAppRunning: false,
                modelsReady: false
            ),
            modelLibrary: library
        ))

        shell.start()
        await waitUntil { settings.showCalls == [true] }
        #expect(shell.modelsReady == false)

        shell.handle(.readAloud)
        await waitUntil { shell.store.state.message.contains("Settings") }
        #expect(reading.started.isEmpty)
        #expect(shell.store.state.message.contains("Models"))

        shell.handle(.startDictation)
        await waitUntil { shell.store.state.message.contains("Dictation") }
        #expect(dictation.started.isEmpty)
        #expect(shell.store.state.message.contains("Settings"))
        #expect(shell.store.state.message.contains("Models"))

        _ = try await library.prepare(.reading) { _, _ in }
        _ = try await library.prepare(.dictation) { _, _ in }
        await waitUntil { shell.modelsReady }

        shell.handle(.readAloud)
        await waitUntil { reading.started.count == 1 }
        #expect(reading.started.count == 1)
        shell.handle(.stopPlayback)

        shell.handle(.startDictation)
        await waitUntil { dictation.started.count == 1 }
        #expect(dictation.started.count == 1)
    }

    @Test("Waiting during loading shows why Capsule waits and allows stopping")
    func loadingShowsWaitingMessageAndCanBeStopped() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WiringFakeModelLibrary(reading: .ready, dictation: .ready)
        let reading = FakeReadingCoordinator()
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Wait for preparation.")
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: reading,
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: FakeDictationCoordinator(),
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: selection,
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: TrackingSettingsPresenter(),
            capsule: PlacementTrackingCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.capsule",
                waitingMessageDelayNanoseconds: 20_000_000
            ),
            modelLibrary: library
        ))

        shell.start()
        await waitUntil { shell.modelsReady }

        shell.handle(.readAloud)
        await waitUntil { reading.started.count == 1 }
        await waitUntil { !shell.store.state.message.isEmpty }
        #expect(shell.store.state.message == "Getting the voice ready…")
        #expect(shell.store.state.reading?.phase == .loading)

        shell.handle(.stopPlayback)
        #expect(shell.store.state.activity == .none)
        #expect(reading.stopped.count == 1)
        #expect(shell.store.state.message.isEmpty)
    }

    @Test("Removing a model awaits worker unload before deleting files")
    func removingModelUnloadsWorkerBeforeDelete() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WiringFakeModelLibrary(reading: .ready, dictation: .ready)
        let changeGuard = RecordingChangeGuard()
        let controller = SettingsController(
            defaults: defaults,
            modelLibrary: library,
            preparation: NoopPreparationProvider(),
            changeGuard: changeGuard
        )

        await controller.removeModel(.reading)

        #expect(changeGuard.events == ["unload-start:reading", "unload-done:reading"])
        let libEvents = await library.events
        #expect(libEvents == ["remove:reading"])
        controller.stop()
    }

    @Test("Settings changes take effect immediately: speed, language, direction, microphone key off")
    func settingsChangesTakeEffectImmediately() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WiringFakeModelLibrary(reading: .ready, dictation: .ready)
        let reading = FakeReadingCoordinator()
        let capsule = PlacementTrackingCapsulePresenter()
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Hola mundo")
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: reading,
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: FakeDictationCoordinator(),
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: selection,
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: TrackingSettingsPresenter(),
            capsule: capsule,
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            modelLibrary: library
        ))

        shell.start()
        await waitUntil { shell.modelsReady }

        var prefs = Preferences(defaults: defaults)
        prefs.speechLanguage = .spanish
        prefs.capsuleExpansion = .downward
        shell.handlePreferencesChanged()
        #expect(capsule.refreshPlacementCount >= 1)

        shell.handle(.readAloud)
        await waitUntil { reading.started.count == 1 }
        #expect(reading.started[0].request.language == .spanish)

        prefs.readingSpeedPercent = 150
        shell.handlePreferencesChanged()
        #expect(reading.speeds.last?.percent == 150)

        let controller = SettingsController(
            defaults: defaults,
            modelLibrary: library,
            preparation: NoopPreparationProvider(),
            changeGuard: RecordingChangeGuard()
        )
        prefs.microphoneKeyShortcut = false
        controller.updateMicrophoneKeyStatus(.active)
        #expect(controller.snapshot.microphoneKeyStatus == .off)
        controller.stop()
    }

    @Test("Voice preview stops when Reading or Dictation starts, and microphone check cancels on Dictation")
    func mutualExclusionBetweenPreviewMicCheckAndSpeechTasks() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WiringFakeModelLibrary(reading: .ready, dictation: .ready)
        let reading = FakeReadingCoordinator()
        let dictation = FakeDictationCoordinator()
        let settings = TrackingSettingsPresenter()
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Stop preview now.")
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: reading,
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: dictation,
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: selection,
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: settings,
            capsule: PlacementTrackingCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            modelLibrary: library
        ))

        shell.start()
        await waitUntil { shell.modelsReady }

        shell.handle(.readAloud)
        await waitUntil { reading.started.count == 1 }
        #expect(settings.stopVoicePreviewCount == 1)
        shell.handle(.stopPlayback)

        settings.isMicrophoneCheckRunning = true
        shell.handle(.startDictation)
        await waitUntil { dictation.started.count == 1 }
        #expect(settings.stopVoicePreviewCount == 2)
        #expect(settings.cancelMicrophoneCheckCount == 1)
        #expect(!settings.isMicrophoneCheckRunning)
    }

    @Test("Quit in the middle of model refresh cancels cleanly and does not open Settings")
    func quitDuringInitialModelRefreshDoesNotOpenSettings() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = WiringFakeModelLibrary(
            reading: .missing,
            dictation: .missing,
            refreshDelayNanoseconds: 80_000_000
        )
        let settings = TrackingSettingsPresenter()
        let workers = FakeSpeechWorkers()
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: FakeReadingCoordinator(),
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: FakeDictationCoordinator(),
            workers: workers,
            clipboard: FakeShellClipboard(),
            selection: FakeShellSelection(),
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: settings,
            capsule: PlacementTrackingCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.capsule",
                hasInstalledAppRunning: false,
                modelsReady: false
            ),
            modelLibrary: library
        ))

        shell.start()
        shell.prepareForQuit()
        try await Task.sleep(nanoseconds: 120_000_000)

        #expect(settings.showCalls.isEmpty)
        #expect(settings.stopVoicePreviewCount >= 1)
        #expect(settings.cancelMicrophoneCheckCount >= 1)
        #expect(workers.unloadCalls.contains(where: { $0.reading && $0.dictation }))
    }
}
