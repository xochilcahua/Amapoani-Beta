import Darwin
import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
@testable import AmapoaniFeatures

private actor FollowUpFakeModelLibrary: ModelLibraryControlling {
    private var states: [ModelCapability: ModelState]
    private var continuations: [UUID: AsyncStream<(ModelCapability, ModelState)>.Continuation] = [:]
    private var locations: [URL] = []
    private var refreshDelayNanoseconds: UInt64
    private var prepareHoldNanoseconds: UInt64
    private var root: URL
    private(set) var events: [String] = []

    init(
        reading: ModelState = .missing,
        dictation: ModelState = .missing,
        refreshDelayNanoseconds: UInt64 = 0,
        prepareHoldNanoseconds: UInt64 = 0,
        root: URL = URL(fileURLWithPath: "/tmp/followup-models-a", isDirectory: true)
    ) {
        self.states = [.reading: reading, .dictation: dictation]
        self.refreshDelayNanoseconds = refreshDelayNanoseconds
        self.prepareHoldNanoseconds = prepareHoldNanoseconds
        self.root = root
    }

    func switchFolder(to newRoot: URL, reading: ModelState, dictation: ModelState) {
        root = newRoot
        states = [.reading: reading, .dictation: dictation]
        for (cap, state) in states {
            for continuation in continuations.values {
                continuation.yield((cap, state))
            }
        }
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
        setState(.downloading(received: 10, expected: 100), for: capability)
        if prepareHoldNanoseconds > 0 {
            try await Task.sleep(nanoseconds: prepareHoldNanoseconds)
        }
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
        URL(fileURLWithPath: "/tmp/followup-models", isDirectory: true)
            .appendingPathComponent(capability.folderName, isDirectory: true)
    }

    func diskUsage(for capability: ModelCapability) -> Int64 {
        states[capability] == .ready ? 2048 : 0
    }

    func updateSearchLocations(_ locations: [URL]) {
        self.locations = locations
    }

    func currentSearchLocations() -> [URL] {
        locations
    }
}

private final class FollowUpPreparationProvider: SettingsModelPreparationProviding {
    func preparer(for capability: ModelCapability) -> ModelPreparer {
        { _, _ in }
    }
}

@MainActor
private final class FollowUpChangeGuard: SettingsModelChangeGuard {
    var allowed = true
    var events: [String] = []
    var onReconfigure: ((URL) async -> Void)?

    func canModifyModels() -> Bool { allowed }

    func willModifyModel(_ capability: ModelCapability?) {
        events.append("willModify:\(capability?.rawValue ?? "all")")
    }

    func prepareForModelChange(_ capability: ModelCapability?) async {
        events.append("prepareChange:\(capability?.rawValue ?? "all")")
    }

    func reconfigureModelFolder(_ url: URL) async {
        events.append("reconfigure:\(url.path)")
        await onReconfigure?(url)
    }
}

@MainActor
@Suite("W4-3 Follow-Up", .serialized)
struct WiringFollowUpTests {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "local.ahampo.w43.followup.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func waitUntil(timeoutMilliseconds: Int = 1_500, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
        while !condition() && ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    @Test("Waiting message appears only after delay with human wording for Reading and Dictation")
    func waitingMessageDelayedForReadingAndDictation() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = FollowUpFakeModelLibrary(reading: .ready, dictation: .ready)
        let reading = FakeReadingCoordinator()
        let dictation = FakeDictationCoordinator()
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Fast and slow reading test.")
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
            settings: FakeSettingsPresenter(),
            capsule: FakeCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.capsule",
                waitingMessageDelayNanoseconds: 60_000_000
            ),
            modelLibrary: library
        ))

        shell.start()
        await waitUntil { shell.modelsReady }

        shell.handle(.readAloud)
        await waitUntil { reading.started.count == 1 }
        #expect(shell.store.state.message.isEmpty)
        reading.emit(.playing(taskID: reading.started[0].taskID))
        try await Task.sleep(nanoseconds: 90_000_000)
        #expect(shell.store.state.message.isEmpty)
        shell.handle(.stopPlayback)

        shell.handle(.readAloud)
        await waitUntil { reading.started.count == 2 }
        #expect(shell.store.state.message.isEmpty)
        await waitUntil { shell.store.state.message == "Getting the voice ready…" }
        #expect(shell.store.state.message == "Getting the voice ready…")
        reading.emit(.playing(taskID: reading.started[1].taskID))
        #expect(shell.store.state.message.isEmpty)
        shell.handle(.stopPlayback)

        shell.handle(.startDictation)
        await waitUntil { dictation.started.count == 1 }
        #expect(shell.store.state.message.isEmpty)
        await waitUntil { shell.store.state.message == "Getting ready to listen…" }
        #expect(shell.store.state.message == "Getting ready to listen…")
        dictation.emit(.elapsed(taskID: dictation.started[0].taskID, milliseconds: 100))
        #expect(shell.store.state.message.isEmpty)
        shell.handle(.cancelDictation)

        shell.handle(.startDictation)
        await waitUntil { dictation.started.count == 2 }
        dictation.emit(.elapsed(taskID: dictation.started[1].taskID, milliseconds: 50))
        try await Task.sleep(nanoseconds: 90_000_000)
        #expect(shell.store.state.message.isEmpty)
        shell.handle(.cancelDictation)
    }

    @Test("Model block messages use clean wording and click or Return opens Settings Models")
    func modelBlockMessagesAndActivation() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = FollowUpFakeModelLibrary(reading: .missing, dictation: .preparing)
        let settings = FakeSettingsPresenter()
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Check block message.")
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: FakeReadingCoordinator(),
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: FakeDictationCoordinator(),
            workers: FakeSpeechWorkers(),
            clipboard: FakeShellClipboard(),
            selection: selection,
            shortcuts: FakeShellShortcuts(),
            microphoneKey: FakeShellMicrophoneKey(),
            clock: FakeShellClock(),
            settings: settings,
            capsule: FakeCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(bundleIdentifier: "local.ahampo.selftest"),
            modelLibrary: library
        ))

        shell.start()
        await waitUntil { shell.modelStates[.dictation] == .preparing }

        shell.handle(.readAloud)
        await waitUntil { !shell.store.state.message.isEmpty }
        #expect(shell.store.state.message == "Reading is not set up yet. Open Settings, Models.")
        #expect(shell.handleModelMessageActivation() == true)
        #expect(settings.showCalls == [true])
        #expect(shell.store.state.message.isEmpty)
        #expect(shell.handleModelMessageActivation() == false)

        shell.handle(.startDictation)
        await waitUntil { !shell.store.state.message.isEmpty }
        #expect(shell.store.state.message == "Setting up Dictation. See Settings, Models.")
        #expect(shell.handleModelMessageActivation() == true)
        #expect(settings.showCalls == [true, true])

        await library.setState(.preparing, for: .reading)
        await library.setState(.missing, for: .dictation)
        await waitUntil { shell.modelStates[.reading] == .preparing && shell.modelStates[.dictation] == .missing }

        shell.handle(.readAloud)
        await waitUntil { !shell.store.state.message.isEmpty }
        #expect(shell.store.state.message == "Setting up Reading. See Settings, Models.")

        shell.handle(.startDictation)
        await waitUntil { shell.store.state.message == "Dictation is not set up yet. Open Settings, Models." }
        #expect(shell.store.state.message == "Dictation is not set up yet. Open Settings, Models.")
    }

    @Test("Preview opens Settings Models on first launch when models are missing")
    func previewOpensModelsSettingsWhenMissing() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = FollowUpFakeModelLibrary(reading: .missing, dictation: .missing)
        let settings = FakeSettingsPresenter()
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
            capsule: FakeCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.preview",
                hasInstalledAppRunning: true,
                modelsReady: false
            ),
            modelLibrary: library
        ))

        shell.start()
        await waitUntil { settings.showCalls == [true] }
        #expect(settings.showCalls == [true])
    }

    @Test("Switching model folder refreshes shell and Settings at once, and refuses while downloading")
    func switchingModelFolderRefreshesAndRefusesDuringDownload() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = FollowUpFakeModelLibrary(
            reading: .missing,
            dictation: .missing,
            prepareHoldNanoseconds: 2_000_000_000
        )
        let changeGuard = FollowUpChangeGuard()
        changeGuard.onReconfigure = { url in
            await library.switchFolder(to: url, reading: .ready, dictation: .ready)
        }
        let controller = SettingsController(
            defaults: defaults,
            modelLibrary: library,
            preparation: FollowUpPreparationProvider(),
            changeGuard: changeGuard
        )
        let reading = FakeReadingCoordinator()
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Read from new folder.")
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
            settings: controller,
            capsule: FakeCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(bundleIdentifier: "local.ahampo.selftest"),
            modelLibrary: library
        ))

        shell.start()
        controller.startObservingModels()
        await waitUntil { shell.modelStates[.reading] == .missing }

        controller.startSetup(for: .reading)
        await waitUntil {
            if case .downloading = controller.snapshot.models.first(where: { $0.capability == .reading })?.state {
                return true
            }
            return false
        }

        let blockedFolder = URL(fileURLWithPath: "/tmp/followup-models-blocked", isDirectory: true)
        await controller.setSharedFolder(blockedFolder)
        #expect(Preferences(defaults: defaults).modelFolder != blockedFolder.path)
        #expect(changeGuard.events.isEmpty)

        controller.pauseOrCancel(for: .reading)
        await waitUntil { controller.snapshot.statusMessage.contains("paused") || controller.snapshot.statusMessage.contains("cancelled") }

        let newFolder = URL(fileURLWithPath: "/tmp/followup-models-b", isDirectory: true)
        await controller.setSharedFolder(newFolder)

        #expect(changeGuard.events.contains("reconfigure:\(newFolder.path)"))
        #expect(controller.snapshot.models.first(where: { $0.capability == .reading })?.state == .ready)
        await waitUntil { shell.modelsReady }
        #expect(shell.modelsReady == true)

        shell.handle(.readAloud)
        await waitUntil { reading.started.count == 1 }
        #expect(reading.started.count == 1)
        controller.stop()
    }

    @Test("Read or Dictate pressed during launch refresh waits up to 1s instead of saying not set up")
    func launchRaceWaitsForInitialRefresh() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = FollowUpFakeModelLibrary(
            reading: .ready,
            dictation: .ready,
            refreshDelayNanoseconds: 80_000_000
        )
        let reading = FakeReadingCoordinator()
        let dictation = FakeDictationCoordinator()
        let selection = FakeShellSelection()
        selection.selectionResult = .text("Shortcut read at launch.")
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
            settings: FakeSettingsPresenter(),
            capsule: FakeCapsulePresenter(),
            statusMenu: FakeStatusMenuPresenter(),
            terminator: FakeAppTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(bundleIdentifier: "local.ahampo.selftest"),
            modelLibrary: library
        ))

        shell.start()
        shell.handle(.readAloud)
        await waitUntil { reading.started.count == 1 }
        #expect(reading.started.count == 1)
        #expect(!shell.store.state.message.contains("not set up"))
        shell.handle(.stopPlayback)

        let library2 = FollowUpFakeModelLibrary(
            reading: .ready,
            dictation: .ready,
            refreshDelayNanoseconds: 80_000_000
        )
        let dictation2 = FakeDictationCoordinator()
        let shell2 = AppShell(dependencies: AppShellDependencies(
            reading: FakeReadingCoordinator(),
            readingPreparation: ConfiguredReadingRequestPreparer(defaults: defaults),
            dictation: dictation2,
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
            configuration: AppShellConfiguration(bundleIdentifier: "local.ahampo.selftest"),
            modelLibrary: library2
        ))

        shell2.start()
        shell2.handle(.startDictation)
        await waitUntil { dictation2.started.count == 1 }
        #expect(dictation2.started.count == 1)
        #expect(!shell2.store.state.message.contains("not set up"))
    }

    @Test("Quitting during worker start, synthesis, preparation, and download leaves zero ahampo-speech children")
    func quittingDuringStartSynthesisPreparationAndDownloadLeavesNoChildren() async throws {
        let workerURL = try Self.locateSpeechWorkerURL()

        func liveChildCount() -> Int {
            var pids = [pid_t](repeating: 0, count: 64)
            let bytes = Int32(pids.count * MemoryLayout<pid_t>.size)
            let count = proc_listchildpids(getpid(), &pids, bytes)
            guard count > 0 else { return 0 }
            var alive = 0
            for index in 0..<Int(count) {
                let pid = pids[index]
                if pid > 0 && Darwin.kill(pid, 0) == 0 {
                    alive += 1
                }
            }
            return alive
        }

        let startPool = SpeechEnginePool(
            reading: SpeechWorkerLaunch(executableURL: workerURL, arguments: ["fake-reading", "--hang-start"]),
            dictation: SpeechWorkerLaunch(executableURL: workerURL, arguments: ["fake-dictation"])
        )
        let startTask = Task { try? await startPool.synthesizer.prepare() }
        try await Task.sleep(nanoseconds: 80_000_000)
        startTask.cancel()
        await startPool.shutdown()
        await startTask.value
        let deadlineStart = ContinuousClock.now + .milliseconds(300)
        while liveChildCount() > 0 && ContinuousClock.now < deadlineStart {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(liveChildCount() == 0)

        let synthPool = SpeechEnginePool(
            reading: SpeechWorkerLaunch(executableURL: workerURL, arguments: ["fake-reading", "--hang-request"]),
            dictation: SpeechWorkerLaunch(executableURL: workerURL, arguments: ["fake-dictation"])
        )
        try await synthPool.synthesizer.prepare()
        let synthTask = Task {
            let stream = synthPool.synthesizer.synthesize(
                SynthesisRequest(text: "Hang", voice: "af_heart", language: .english)
            )
            do {
                for try await _ in stream {}
            } catch {}
        }
        try await Task.sleep(nanoseconds: 80_000_000)
        synthTask.cancel()
        await synthPool.shutdown()
        #expect(liveChildCount() == 0)

        let preparer = WorkerModelPreparer(
            executableURL: workerURL,
            arguments: { _, _ in ["fake-reading", "--hang-start"] }
        )
        let prepDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ahampo-prep-quit-\(UUID().uuidString)", isDirectory: true)
        let prepTask = Task {
            try? await preparer.prepare(.reading, directory: prepDir)
        }
        try await Task.sleep(nanoseconds: 80_000_000)
        prepTask.cancel()
        await prepTask.value
        #expect(liveChildCount() == 0)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ahampo-dl-quit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let realLibrary = ModelLibrary(configuration: ModelLibraryConfiguration(
            modelRoot: tempRoot,
            searchLocations: [],
            baseURL: URL(string: "http://127.0.0.1:1")!,
            fluidAudioCaches: [],
            huggingFaceCaches: []
        ))
        let dlTask = Task {
            _ = try? await realLibrary.prepare(.reading, using: preparer.preparer)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        dlTask.cancel()
        await dlTask.value
        #expect(liveChildCount() == 0)
    }

    private static func locateSpeechWorkerURL() throws -> URL {
        let fm = FileManager.default
        let candidates: [URL] = [
            URL(fileURLWithPath: CommandLine.arguments[0])
                .resolvingSymlinksInPath()
                .deletingLastPathComponent()
                .appendingPathComponent("ahampo-speech"),
            URL(fileURLWithPath: fm.currentDirectoryPath)
                .appendingPathComponent(".build/debug/ahampo-speech"),
            URL(fileURLWithPath: fm.currentDirectoryPath)
                .appendingPathComponent(".build/out/Products/Debug/ahampo-speech"),
        ]
        for url in candidates {
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        throw NSError(
            domain: "WiringFollowUpTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "ahampo-speech executable not found"]
        )
    }
}
