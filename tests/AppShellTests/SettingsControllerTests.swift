import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
import Foundation
import Testing
@testable import AmapoaniFeatures

private func makeSettingsTestDefaults() throws -> (defaults: UserDefaults, suite: String) {
    let suite = "local.amapoani.settings-controller-tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (defaults, suite)
}

private func cleanSettingsTestDefaults(_ defaults: UserDefaults, suite: String) {
    defaults.removePersistentDomain(forName: suite)
}

private final class StubPreparationProvider: SettingsModelPreparationProviding {
    func preparer(for capability: ModelCapability) -> ModelPreparer {
        { _, _ in }
    }
}

@MainActor
private final class StubChangeGuard: SettingsModelChangeGuard {
    var allowed = true
    var modified: [ModelCapability?] = []

    func canModifyModels() -> Bool {
        allowed
    }

    func willModifyModel(_ capability: ModelCapability?) {
        modified.append(capability)
    }
}

@MainActor
private final class StubVoicePreview: SettingsVoicePreviewing {
    var previewed: [ReadingVoice] = []
    var stopped = 0
    var message: String? = "Reference sample · 1×"

    func preview(voice: ReadingVoice) -> String? {
        previewed.append(voice)
        return message
    }

    func stop() {
        stopped += 1
    }
}

@MainActor
private final class StubAccess: SettingsAccessChecking {
    var isAccessibilityAllowed = false
    var isClipboardAccessSupported = true
    var isClipboardAccessAllowed = false
    var accessibilityRequests = 0
    var clipboardRequests = 0

    func requestAccessibility() {
        accessibilityRequests += 1
    }

    func requestClipboardAccess() {
        clipboardRequests += 1
    }
}

@MainActor
private final class StubMicrophoneCheck: SettingsMicrophoneChecking {
    var started = 0
    var cancelled = 0
    var handler: (@MainActor @Sendable (String) -> Void)?

    func start(update: @escaping @MainActor @Sendable (String) -> Void) {
        started += 1
        handler = update
        update("Listening for five seconds…")
    }

    func cancel() {
        cancelled += 1
    }
}

private actor ControllableFakeModelLibrary: ModelLibraryControlling {
    private var states: [ModelCapability: ModelState] = [.reading: .missing, .dictation: .missing]
    private var usage: [ModelCapability: Int64] = [:]
    private var locations: [URL] = []
    private var continuations: [UUID: AsyncStream<(ModelCapability, ModelState)>.Continuation] = [:]
    private let root = URL(fileURLWithPath: "/tmp/fake-settings-models")
    private(set) var removeCalls: [ModelCapability] = []
    private(set) var prepareCalls: [ModelCapability] = []
    private(set) var refreshCalls: [ModelCapability] = []
    private var pauseOnCancel = true
    private var shouldFailWith: ModelLibraryError?

    func setPauseOnCancel(_ value: Bool) {
        pauseOnCancel = value
    }

    func setFailure(_ error: ModelLibraryError?) {
        shouldFailWith = error
    }

    func setUsage(_ bytes: Int64, for capability: ModelCapability) {
        usage[capability] = bytes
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
        refreshCalls.append(capability)
        return states[capability] ?? .missing
    }

    @discardableResult
    func prepare(_ capability: ModelCapability, using preparer: @escaping ModelPreparer) async throws -> ModelState {
        prepareCalls.append(capability)
        if let error = shouldFailWith {
            setState(.failed(reason: error.errorDescription ?? "Failed"), for: capability)
            throw error
        }
        setState(.downloading(received: 100, expected: 400), for: capability)
        if pauseOnCancel {
            try await Task.sleep(nanoseconds: 5_000_000_000)
        }
        setState(.preparing, for: capability)
        try await preparer(capability, assetDirectory(for: capability))
        usage[capability] = 400
        setState(.ready, for: capability)
        return .ready
    }

    func remove(_ capability: ModelCapability) async throws {
        removeCalls.append(capability)
        usage[capability] = 0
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
        usage[capability] ?? 0
    }

    func updateSearchLocations(_ locations: [URL]) {
        self.locations = locations
    }

    func currentSearchLocations() -> [URL] {
        locations
    }
}

@MainActor
@Suite("Settings controller and folder rules", .serialized)
struct SettingsControllerTests {
    @Test("Adding a folder clears only detached models inside that folder (P3-5)")
    func clearsOnlyMatchingDetachedModels() throws {
        let (defaults, suite) = try makeSettingsTestDefaults()
        defer { cleanSettingsTestDefaults(defaults, suite: suite) }
        defaults.set([
            "/tmp/models-a/kokoro-v3",
            "/tmp/models-a-extra/parakeet",
            "/tmp/models-b/whisper",
            "reading:/tmp/models-a/nested/voice.bin",
            "dictation:/tmp/models-c/file.bin",
        ], forKey: PreferenceKey.detachedModels)

        let added = URL(fileURLWithPath: "/tmp/models-a", isDirectory: true)
        SettingsFolderPreferences.addSearchLocation(added, in: defaults)

        let remaining = Preferences(defaults: defaults).detachedModels
        #expect(remaining == [
            "/tmp/models-a-extra/parakeet",
            "/tmp/models-b/whisper",
            "dictation:/tmp/models-c/file.bin",
        ])
        #expect(Preferences(defaults: defaults).modelSearchLocations == ["/tmp/models-a"])

        SettingsFolderPreferences.addSearchLocation(added, in: defaults)
        #expect(Preferences(defaults: defaults).modelSearchLocations == ["/tmp/models-a"])

        SettingsFolderPreferences.removeSearchLocation("/tmp/models-a", in: defaults)
        #expect(Preferences(defaults: defaults).modelSearchLocations.isEmpty)
    }

    @Test("show() returns immediately without blocking for model refresh")
    func showDoesNotBlockMainActor() async throws {
        let (defaults, suite) = try makeSettingsTestDefaults()
        defer { cleanSettingsTestDefaults(defaults, suite: suite) }
        let library = ControllableFakeModelLibrary()
        let controller = SettingsController(
            defaults: defaults,
            modelLibrary: library,
            preparation: StubPreparationProvider(),
            changeGuard: StubChangeGuard()
        )
        var openedModels: Bool?
        controller.onShowRequested = { openedModels = $0 }
        let clock = ContinuousClock()
        let start = clock.now
        controller.show(openModels: true)
        let elapsed = start.duration(to: clock.now)
        let ms = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        #expect(ms < 50.0)
        #expect(openedModels == true)
        controller.stop()
    }

    @Test("Setup, pause, resume, and remove drive ModelLibrary safely")
    func setupPauseResumeAndRemove() async throws {
        let (defaults, suite) = try makeSettingsTestDefaults()
        defer { cleanSettingsTestDefaults(defaults, suite: suite) }
        let library = ControllableFakeModelLibrary()
        let guardObj = StubChangeGuard()
        let controller = SettingsController(
            defaults: defaults,
            modelLibrary: library,
            preparation: StubPreparationProvider(),
            changeGuard: guardObj
        )
        controller.startObservingModels()

        controller.startSetup(for: .reading)
        try await Task.sleep(nanoseconds: 50_000_000)
        controller.pauseOrCancel(for: .reading)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(controller.snapshot.models.first(where: { $0.capability == .reading })?.canResume == true)

        await library.setPauseOnCancel(false)
        controller.resume(for: .reading)
        try await Task.sleep(nanoseconds: 80_000_000)
        let ready = controller.snapshot.models.first(where: { $0.capability == .reading })
        #expect(ready?.state == .ready)
        #expect(ready?.diskUsageBytes == 400)

        await controller.removeModel(.reading)
        #expect(await library.removeCalls == [.reading])
        #expect(guardObj.modified.contains(.reading))
        let removed = controller.snapshot.models.first(where: { $0.capability == .reading })
        #expect(removed?.state == .missing)
        #expect(removed?.diskUsageBytes == 0)
        controller.stop()
    }

    @Test("Model changes are blocked while a speech task is active")
    func modelChangesRespectGuard() async throws {
        let (defaults, suite) = try makeSettingsTestDefaults()
        defer { cleanSettingsTestDefaults(defaults, suite: suite) }
        let library = ControllableFakeModelLibrary()
        let guardObj = StubChangeGuard()
        guardObj.allowed = false
        let controller = SettingsController(
            defaults: defaults,
            modelLibrary: library,
            preparation: StubPreparationProvider(),
            changeGuard: guardObj
        )
        controller.startSetup(for: .dictation)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(await library.prepareCalls.isEmpty)
        await controller.removeModel(.dictation)
        #expect(await library.removeCalls.isEmpty)
        await controller.addSearchLocation(URL(fileURLWithPath: "/tmp/blocked-folder"))
        #expect(Preferences(defaults: defaults).modelSearchLocations.isEmpty)
        controller.stop()
    }

    @Test("Voice preview, access, and microphone check go through injected protocols")
    func protocolDelegation() throws {
        let (defaults, suite) = try makeSettingsTestDefaults()
        defer { cleanSettingsTestDefaults(defaults, suite: suite) }
        let library = ControllableFakeModelLibrary()
        let preview = StubVoicePreview()
        let access = StubAccess()
        let mic = StubMicrophoneCheck()
        let controller = SettingsController(
            defaults: defaults,
            modelLibrary: library,
            preparation: StubPreparationProvider(),
            changeGuard: StubChangeGuard(),
            voicePreview: preview,
            access: access,
            microphoneCheck: mic
        )
        #expect(controller.previewVoice(.heart) == "Reference sample · 1×")
        #expect(preview.previewed == [.heart])
        controller.stopVoicePreview()
        #expect(preview.stopped == 1)

        controller.requestAccessibility()
        controller.requestClipboardAccess()
        #expect(access.accessibilityRequests == 1)
        #expect(access.clipboardRequests == 1)

        controller.runMicrophoneCheck()
        #expect(mic.started == 1)
        #expect(controller.snapshot.isMicrophoneCheckRunning)
        mic.handler?("Hello world")
        #expect(!controller.snapshot.isMicrophoneCheckRunning)
        #expect(controller.snapshot.microphoneCheckMessage == "Hello world")

        controller.runMicrophoneCheck()
        controller.cancelMicrophoneCheck()
        #expect(mic.cancelled == 1)
        #expect(!controller.snapshot.isMicrophoneCheckRunning)
        controller.stop()
    }
}
