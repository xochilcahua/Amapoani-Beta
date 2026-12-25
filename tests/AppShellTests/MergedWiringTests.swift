import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
@testable import AmapoaniFeatures

@MainActor
private final class SpyTimeLimitSound: DictationSoundPlaying {
    var playCount = 0
    var captureWasStoppedOnPlay: [Bool] = []
    var isCaptureStopped: () -> Bool = { true }

    func playTimeLimitSound() {
        playCount += 1
        captureWasStoppedOnPlay.append(isCaptureStopped())
    }
}

private final class StaticWordTranscriber: SpeechTranscriber, Sendable {
    let text: String

    init(text: String) {
        self.text = text
    }

    func prepare() async throws {}

    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        TranscriptionResult(text: text, words: [])
    }
}

private actor ReadyOrMissingModelLibrary: ModelLibraryControlling {
    private var states: [ModelCapability: ModelState]
    private var continuations: [UUID: AsyncStream<(ModelCapability, ModelState)>.Continuation] = [:]

    init(reading: ModelState, dictation: ModelState) {
        self.states = [.reading: reading, .dictation: dictation]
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
        let current = states[capability] ?? .missing
        for c in continuations.values {
            c.yield((capability, current))
        }
        return current
    }

    @discardableResult
    func prepare(_ capability: ModelCapability, using preparer: @escaping ModelPreparer) async throws -> ModelState {
        states[capability] = .ready
        return .ready
    }

    func remove(_ capability: ModelCapability) async throws {
        states[capability] = .missing
    }

    func preparedBuild(for capability: ModelCapability) async -> String? { "test" }
    func notice(for capability: ModelCapability) async -> String? { nil }

    nonisolated func assetDirectory(for capability: ModelCapability) -> URL {
        URL(fileURLWithPath: "/tmp/merged-wiring-models", isDirectory: true)
            .appendingPathComponent(capability.folderName, isDirectory: true)
    }

    func diskUsage(for capability: ModelCapability) async -> Int64 { 0 }
    func updateSearchLocations(_ locations: [URL]) {}
    func currentSearchLocations() -> [URL] { [] }
}

private final class NoDestinationDeliverer: Delivering {
    func captureDestination() async -> DestinationCapture { .none }
    func checkDestination(_ destination: Destination) async -> DestinationCheck { .none }
    func deliver(_ text: String, to destination: Destination) async -> DeliveryResult { .failed(.unavailable) }
}

@MainActor
private final class DirectionTrackingCapsule: CapsulePresenting {
    var isKeyWindow = false
    var refreshPlacementCount = 0
    var observedDirections: [CapsuleExpansion] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func render(_ state: CapsuleViewState) {}
    func updateMenu(_ menu: ShellMenuState) {}
    func show(place: Bool) {}
    func hide() {}
    func focusEditorIfEditable() {}
    func applyAppearance(_ appearance: AppearancePreference) {}
    func refreshBrandIcon() {}
    func resetPosition() {}

    func refreshPlacementPreferences() {
        refreshPlacementCount += 1
        observedDirections.append(Preferences(defaults: defaults).capsuleExpansion)
    }
}

@MainActor
@Suite("W4-3 Merged Wiring", .serialized)
struct MergedWiringTests {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "local.ahampo.w43.merged.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func waitUntil(timeoutMilliseconds: Int = 2_000, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
        while !condition() && ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    @Test("Time-limit sound plays once per recording only after capture stops and keeps all words")
    func timeLimitSoundPlaysAfterCaptureStopsAndKeepsWords() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let inputDevice = FakeAudioInputDevice(format: AudioFormat(sampleRate: 16_000, channels: 1))
        let capture = AudioCapture(device: inputDevice, maximumFrames: 8_000)
        let sound = SpyTimeLimitSound()
        sound.isCaptureStopped = { !inputDevice.isRunning }
        let transcriber = StaticWordTranscriber(text: "All words kept")
        let destinationOwner = InvocationDestinationOwner(deliverer: NoDestinationDeliverer())
        let dictation = DictationCoordinator(
            transcriber: transcriber,
            capture: capture,
            deliverer: destinationOwner,
            language: { .english },
            microphonePermission: { true },
            timeLimitSound: sound
        )
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: FakeReadingCoordinator(),
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: dictation,
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: FakeShellSelection(),
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: FakeSettingsPresenter(),
            capsule: FakeCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.selftest",
                transientMessageDurationNanoseconds: 500_000_000
            )
        ))

        shell.start()
        shell.handle(.expand)
        shell.handle(.startDictation)
        await waitUntil { inputDevice.isRunning }
        inputDevice.emit([Float](repeating: 0.2, count: 8_000))
        await waitUntil { shell.store.state.activity == .none && sound.playCount == 1 }

        #expect(sound.playCount == 1)
        #expect(sound.captureWasStoppedOnPlay == [true])
        #expect(shell.store.state.message == DictationTimeLimitNotifier.message)
        #expect(shell.store.state.draft.contains("All words kept"))

        shell.handle(.clearDraft)
        shell.handle(.startDictation)
        await waitUntil { inputDevice.isRunning }
        inputDevice.emit([Float](repeating: 0.2, count: 8_000))
        await waitUntil { shell.store.state.activity == .none && sound.playCount == 2 }
        #expect(sound.playCount == 2)
        #expect(sound.captureWasStoppedOnPlay == [true, true])

        shell.handle(.clearDraft)
        shell.handle(.startDictation)
        await waitUntil { inputDevice.isRunning }
        inputDevice.emit([Float](repeating: 0.2, count: 4_800))
        shell.handle(.finishDictation)
        await waitUntil { shell.store.state.activity == .none }
        #expect(sound.playCount == 2)
    }

    @Test("Default focus afterShortcut, live direction updates, Control-C in Compact, and non-covering messages")
    func focusDirectionCompactCopyAndMessageRules() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppShellConfiguration().focusPolicy == .afterShortcut)

        var prefs = Preferences(defaults: defaults)
        prefs.capsuleExpansion = .downward
        let capsule = DirectionTrackingCapsule(defaults: defaults)
        let clipboard = FakeShellClipboard()
        let library = ReadyOrMissingModelLibrary(reading: .missing, dictation: .ready)
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Hello")
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: FakeReadingCoordinator(),
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: FakeDictationCoordinator(),
            workers: FakeSpeechWorkers(),
            clipboard: clipboard,
            selection: selection,
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: FakeSettingsPresenter(),
            capsule: capsule,
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.selftest",
                waitingMessageDelayNanoseconds: 30_000_000,
                transientMessageDurationNanoseconds: 80_000_000
            ),
            modelLibrary: library
        ))

        shell.start()
        #expect(capsule.observedDirections.last == .downward)

        prefs.capsuleExpansion = .upward
        shell.handlePreferencesChanged()
        #expect(capsule.observedDirections.last == .upward)

        shell.handle(.changeDraft(text: "Compact draft", selection: TextRange(location: 13, length: 0)))
        shell.handle(.collapse)
        shell.handleCommand(.copyDraft)
        await waitUntil { shell.store.state.message == "Copied" }
        #expect(clipboard.copiedTexts == ["Compact draft"])
        await waitUntil { shell.store.state.message.isEmpty }
        #expect(shell.store.state.message.isEmpty)

        shell.handle(.readAloud)
        await waitUntil { shell.store.state.message == "Reading is not set up yet. Open Settings, Models." }
        try await Task.sleep(nanoseconds: 110_000_000)
        #expect(shell.store.state.message == "Reading is not set up yet. Open Settings, Models.")

        shell.handleCommand(.copyDraft)
        await waitUntil { shell.store.state.message == "Copied" }
        await waitUntil { shell.store.state.message == "Reading is not set up yet. Open Settings, Models." }
        #expect(shell.store.state.message == "Reading is not set up yet. Open Settings, Models.")

        clipboard.copyResult = .failed
        shell.handleCommand(.copyDraft)
        await waitUntil { shell.store.state.message == "Couldn’t copy to clipboard." }
        try await Task.sleep(nanoseconds: 110_000_000)
        #expect(shell.store.state.message == "Couldn’t copy to clipboard.")
    }
}
