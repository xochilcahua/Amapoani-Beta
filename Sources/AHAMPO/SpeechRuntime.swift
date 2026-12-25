import Darwin
import Foundation
import Synchronization
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech

actor ManagedModelLibrary: ModelLibraryControlling {
    private var library: ModelLibrary
    private var forwardTask: Task<Void, Never>?
    private var forwardingStarted = false
    private var continuations: [UUID: AsyncStream<(ModelCapability, ModelState)>.Continuation] = [:]
    private let currentRootBox: Mutex<URL>

    init(configuration: ModelLibraryConfiguration) {
        self.library = ModelLibrary(configuration: configuration)
        self.currentRootBox = Mutex(configuration.modelRoot)
    }

    deinit {
        forwardTask?.cancel()
    }

    func reconfigure(configuration: ModelLibraryConfiguration) async {
        forwardTask?.cancel()
        forwardTask = nil
        forwardingStarted = false
        library = ModelLibrary(configuration: configuration)
        currentRootBox.withLock { $0 = configuration.modelRoot }
        await ensureForwardingStarted()
    }

    private func ensureForwardingStarted() async {
        guard !forwardingStarted else { return }
        forwardingStarted = true
        let stream = await library.updates()
        forwardTask = Task { [weak self] in
            for await update in stream {
                guard !Task.isCancelled else { break }
                await self?.broadcast(update)
            }
        }
    }

    private func broadcast(_ update: (ModelCapability, ModelState)) {
        for continuation in continuations.values {
            continuation.yield(update)
        }
    }

    func state(for capability: ModelCapability) async -> ModelState {
        await library.state(for: capability)
    }

    func updates() async -> AsyncStream<(ModelCapability, ModelState)> {
        await ensureForwardingStarted()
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
        await ensureForwardingStarted()
        return await library.refresh(capability)
    }

    @discardableResult
    func prepare(
        _ capability: ModelCapability,
        using preparer: @escaping ModelPreparer
    ) async throws -> ModelState {
        await ensureForwardingStarted()
        return try await library.prepare(capability, using: preparer)
    }

    func remove(_ capability: ModelCapability) async throws {
        await ensureForwardingStarted()
        try await library.remove(capability)
    }

    func preparedBuild(for capability: ModelCapability) async -> String? {
        await library.preparedBuild(for: capability)
    }

    func notice(for capability: ModelCapability) async -> String? {
        await library.notice(for: capability)
    }

    nonisolated func assetDirectory(for capability: ModelCapability) -> URL {
        currentRootBox.withLock { $0 }
            .appendingPathComponent(capability.folderName, isDirectory: true)
    }

    func diskUsage(for capability: ModelCapability) async -> Int64 {
        await library.diskUsage(for: capability)
    }

    func updateSearchLocations(_ locations: [URL]) async {
        await library.updateSearchLocations(locations)
    }

    func currentSearchLocations() async -> [URL] {
        await library.currentSearchLocations()
    }
}

actor ManagedSpeechEnginePool {
    private var pool: SpeechEnginePool

    init(pool: SpeechEnginePool) {
        self.pool = pool
    }

    func currentPool() -> SpeechEnginePool {
        pool
    }

    func replace(with next: SpeechEnginePool) async {
        let old = pool
        pool = next
        await old.shutdown()
    }

    func unload(reading: Bool, dictation: Bool) async {
        await pool.unload(reading: reading, dictation: dictation)
    }

    func status(for role: SpeechWorkerRole) async -> SpeechEngineStatus {
        await pool.status(for: role)
    }

    func workerPID(for role: SpeechWorkerRole) async -> pid_t? {
        await pool.workerPID(for: role)
    }

    func resetFailure(for role: SpeechWorkerRole) async {
        await pool.resetFailure(for: role)
    }

    func shutdown() async {
        await pool.shutdown()
    }
}

final class ForwardingSpeechSynthesizer: SpeechSynthesizer, Sendable {
    private let managedPool: ManagedSpeechEnginePool

    init(managedPool: ManagedSpeechEnginePool) {
        self.managedPool = managedPool
    }

    func prepare() async throws {
        let pool = await managedPool.currentPool()
        try await pool.synthesizer.prepare()
    }

    func synthesize(_ request: SynthesisRequest) -> AsyncThrowingStream<SpeechAudioChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let pool = await managedPool.currentPool()
                do {
                    for try await chunk in pool.synthesizer.synthesize(request) {
                        if Task.isCancelled {
                            continuation.finish(throwing: CancellationError())
                            return
                        }
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

final class ForwardingSpeechTranscriber: SpeechTranscriber, Sendable {
    private let managedPool: ManagedSpeechEnginePool

    init(managedPool: ManagedSpeechEnginePool) {
        self.managedPool = managedPool
    }

    func prepare() async throws {
        let pool = await managedPool.currentPool()
        try await pool.transcriber.prepare()
    }

    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        let pool = await managedPool.currentPool()
        return try await pool.transcriber.transcribe(request)
    }
}

@MainActor
final class DynamicDictationCapture: DictationCapturing {
    private let device: any AudioInputDevice
    private let defaults: UserDefaults
    private var capture: AudioCapture

    var onFramesLost: ((Int) -> Void)? {
        didSet { capture.onFramesLost = onFramesLost }
    }

    var onTimeLimitReached: (() -> Void)? {
        didSet { capture.onTimeLimitReached = onTimeLimitReached }
    }

    var onStateChange: ((AudioCaptureState) -> Void)? {
        didSet { capture.onStateChange = onStateChange }
    }

    init(device: any AudioInputDevice, defaults: UserDefaults) {
        self.device = device
        self.defaults = defaults
        let minutes = Preferences(defaults: defaults).dictationMinutes
        self.capture = AudioCapture(device: device, timeLimitMinutes: minutes)
    }

    var frameCount: Int { capture.frameCount }
    var droppedFrames: Int { capture.droppedFrames }

    func resume() throws {
        if capture.state == .idle {
            syncTimeLimitIfNeeded()
        }
        try capture.resume()
    }

    func pause() {
        capture.pause()
    }

    func reset() {
        capture.reset()
        syncTimeLimitIfNeeded()
    }

    func samples(in range: Range<Int>?) -> [Float] {
        capture.samples(in: range)
    }

    private func syncTimeLimitIfNeeded() {
        let desired = Preferences(defaults: defaults).dictationMinutes
        guard desired != capture.timeLimitMinutes else { return }
        let replacement = AudioCapture(device: device, timeLimitMinutes: desired)
        replacement.onFramesLost = onFramesLost
        replacement.onTimeLimitReached = onTimeLimitReached
        replacement.onStateChange = onStateChange
        capture = replacement
    }
}

final class LiveModelPreparationProvider: SettingsModelPreparationProviding, Sendable {
    private let workerURL: URL
    private let managedPool: ManagedSpeechEnginePool

    init(workerURL: URL, managedPool: ManagedSpeechEnginePool) {
        self.workerURL = workerURL
        self.managedPool = managedPool
    }

    func preparer(for capability: ModelCapability) -> ModelPreparer {
        let url = workerURL
        let pool = managedPool
        return { cap, directory in
            await pool.unload(reading: cap == .reading, dictation: cap == .dictation)
            try await WorkerModelPreparer(executableURL: url).prepare(cap, directory: directory)
        }
    }
}

@MainActor
final class LiveSpeechRuntime: SpeechWorkerControlling, SettingsModelChangeGuard {
    let bundleIdentifier: String
    let defaults: UserDefaults
    let workerURL: URL
    let modelLibrary: ManagedModelLibrary
    let managedPool: ManagedSpeechEnginePool
    let synthesizer: any SpeechSynthesizer
    let transcriber: any SpeechTranscriber
    let preparationProvider: LiveModelPreparationProvider
    var canModifyHandler: (() -> Bool)?

    private let baseURL: URL
    private let fluidAudioCaches: [URL]?
    private let huggingFaceCaches: [URL]?
    private let modelRootOverride: URL?
    private let searchLocationsOverride: [URL]?

    init(
        bundleIdentifier: String,
        defaults: UserDefaults,
        workerURL: URL? = nil,
        modelRootOverride: URL? = nil,
        searchLocationsOverride: [URL]? = nil,
        baseURL: URL = ModelLibraryConfiguration.defaultBaseURL,
        fluidAudioCaches: [URL]? = nil,
        huggingFaceCaches: [URL]? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.defaults = defaults
        let resolvedWorkerURL = workerURL ?? Self.resolveWorkerURL()
        self.workerURL = resolvedWorkerURL
        self.baseURL = baseURL
        self.fluidAudioCaches = fluidAudioCaches
        self.huggingFaceCaches = huggingFaceCaches
        self.modelRootOverride = modelRootOverride
        self.searchLocationsOverride = searchLocationsOverride


        let config = Self.makeLibraryConfiguration(
            bundleIdentifier: bundleIdentifier,
            defaults: defaults,
            modelRootOverride: modelRootOverride,
            searchLocationsOverride: searchLocationsOverride,
            baseURL: baseURL,
            fluidAudioCaches: fluidAudioCaches,
            huggingFaceCaches: huggingFaceCaches
        )
        let library = ManagedModelLibrary(configuration: config)
        self.modelLibrary = library

        let pool = Self.makePool(workerURL: resolvedWorkerURL, library: library)
        let managed = ManagedSpeechEnginePool(pool: pool)
        self.managedPool = managed
        self.synthesizer = ForwardingSpeechSynthesizer(managedPool: managed)
        self.transcriber = ForwardingSpeechTranscriber(managedPool: managed)
        self.preparationProvider = LiveModelPreparationProvider(
            workerURL: resolvedWorkerURL,
            managedPool: managed
        )
    }

    static func resolveWorkerURL() -> URL {
        let executableURL: URL
        if let url = Bundle.main.executableURL {
            executableURL = url.resolvingSymlinksInPath()
        } else {
            executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        }
        return executableURL
            .deletingLastPathComponent()
            .appendingPathComponent("ahampo-speech")
    }

    static func makeLibraryConfiguration(
        bundleIdentifier: String,
        defaults: UserDefaults,
        modelRootOverride: URL?,
        searchLocationsOverride: [URL]?,
        baseURL: URL,
        fluidAudioCaches: [URL]?,
        huggingFaceCaches: [URL]?
    ) -> ModelLibraryConfiguration {
        let preferences = Preferences(defaults: defaults)
        let root = modelRootOverride
            ?? URL(fileURLWithPath: preferences.modelFolder, isDirectory: true)
        let searchLocations = searchLocationsOverride
            ?? preferences.modelSearchLocations.map { URL(fileURLWithPath: $0, isDirectory: true) }

        return ModelLibraryConfiguration(
            modelRoot: root,
            searchLocations: searchLocations,
            baseURL: baseURL,
            fluidAudioCaches: fluidAudioCaches,
            huggingFaceCaches: huggingFaceCaches
        )
    }

    private static func makePool(
        workerURL: URL,
        library: ManagedModelLibrary
    ) -> SpeechEnginePool {
        let readingDir = library.assetDirectory(for: .reading)
        let dictationDir = library.assetDirectory(for: .dictation)
        let readingLaunch = SpeechWorkerLaunch(
            executableURL: workerURL,
            arguments: ["reading", readingDir.path],
            preparation: {
                let state = await library.state(for: .reading)
                if state != .ready {
                    _ = try await library.prepare(.reading, using: WorkerModelPreparer(executableURL: workerURL).preparer)
                }
            }
        )
        let dictationLaunch = SpeechWorkerLaunch(
            executableURL: workerURL,
            arguments: ["dictation", dictationDir.path],
            preparation: {
                let state = await library.state(for: .dictation)
                if state != .ready {
                    _ = try await library.prepare(.dictation, using: WorkerModelPreparer(executableURL: workerURL).preparer)
                }
            }
        )
        return SpeechEnginePool(reading: readingLaunch, dictation: dictationLaunch)
    }

    func reconfigureModelFolder(_ url: URL) async {
        await reloadConfigurationForModelFolderChange()
    }

    func reloadConfigurationForModelFolderChange() async {
        await managedPool.unload(reading: true, dictation: true)
        let config = Self.makeLibraryConfiguration(
            bundleIdentifier: bundleIdentifier,
            defaults: defaults,
            modelRootOverride: modelRootOverride,
            searchLocationsOverride: searchLocationsOverride,
            baseURL: baseURL,
            fluidAudioCaches: fluidAudioCaches,
            huggingFaceCaches: huggingFaceCaches
        )
        await modelLibrary.reconfigure(configuration: config)
        _ = await modelLibrary.refresh(.reading)
        _ = await modelLibrary.refresh(.dictation)
        let nextPool = Self.makePool(workerURL: workerURL, library: modelLibrary)
        await managedPool.replace(with: nextPool)
    }

    func unload(reading: Bool, dictation: Bool) {
        let pool = managedPool
        Task {
            await pool.unload(reading: reading, dictation: dictation)
        }
    }

    func resetFailure(for role: SpeechWorkerRole) async {
        await managedPool.resetFailure(for: role)
    }

    func unloadAndWait(reading: Bool = true, dictation: Bool = true) async {
        await managedPool.unload(reading: reading, dictation: dictation)
        if reading && dictation {
            let deadline = ContinuousClock.now + .milliseconds(300)
            while !Self.liveChildPIDs().isEmpty && ContinuousClock.now < deadline {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            if !Self.liveChildPIDs().isEmpty {
                Self.reapSurvivingChildProcesses()
            }
        }
    }

    func shutdownSynchronously(timeoutSeconds: Double = 0.6) {
        let pool = managedPool
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            await pool.shutdown()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + timeoutSeconds)
        Self.reapSurvivingChildProcesses()
    }

    static func reapSurvivingChildProcesses() {
        let initial = liveChildPIDs()
        guard !initial.isEmpty else { return }
        for pid in initial {
            Darwin.kill(pid, SIGTERM)
        }
        let deadline = Date().addingTimeInterval(0.15)
        while Date() < deadline {
            if liveChildPIDs().isEmpty { return }
            Thread.sleep(forTimeInterval: 0.01)
        }
        for pid in liveChildPIDs() {
            Darwin.kill(pid, SIGKILL)
        }
        let killDeadline = Date().addingTimeInterval(0.15)
        while Date() < killDeadline {
            if liveChildPIDs().isEmpty { return }
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    static func liveChildPIDs() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 64)
        let bytes = Int32(pids.count * MemoryLayout<pid_t>.size)
        let count = proc_listchildpids(getpid(), &pids, bytes)
        guard count > 0 else { return [] }
        var alive: [pid_t] = []
        for index in 0..<Int(count) {
            let pid = pids[index]
            if pid > 0 && Darwin.kill(pid, 0) == 0 {
                alive.append(pid)
            }
        }
        return alive
    }

    func canModifyModels() -> Bool {
        canModifyHandler?() ?? true
    }

    func willModifyModel(_ capability: ModelCapability?) {
        unload(
            reading: capability == nil || capability == .reading,
            dictation: capability == nil || capability == .dictation
        )
    }

    func prepareForModelChange(_ capability: ModelCapability?) async {
        await managedPool.unload(
            reading: capability == nil || capability == .reading,
            dictation: capability == nil || capability == .dictation
        )
    }
}
