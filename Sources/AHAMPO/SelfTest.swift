import AVFoundation
import AppKit
import Darwin
import Foundation
import Synchronization
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniFeatures
import AmapoaniSpeech

@MainActor
private final class SelfTestClipboard: ShellClipboard {
    func readText() async -> ClipboardTextResult { .empty }
    func copyText(_ text: String) async -> ClipboardWriteResult { .copied }
}

@MainActor
private final class SelfTestSelection: ShellSelection {
    func readSelection() async -> SelectionReading { .empty }
    func captureDestination() async -> DestinationCapture { .none }
    func endInvocation() {}
}

@MainActor
final class SelfTestShortcuts: ShellShortcuts {
    func setHandlers(
        summon: @escaping @MainActor @Sendable () -> Void,
        microphone: @escaping @MainActor @Sendable () -> Void
    ) {}
    func bindSummon(option: Int) -> Bool { true }
    func bindMicrophone(_ enabled: Bool) -> Bool { true }
    func unbindAll() {}
}

@MainActor
final class SelfTestMicrophoneKey: ShellMicrophoneKey {
    var status: MicrophoneKey.Status { .off }
    func configure(_ enabled: Bool) async -> MicrophoneKey.Status { .off }
    func releaseOnQuit() {}
}

@MainActor
private final class SelfTestClock: ShellClock {
    var nowMilliseconds: UInt64 {
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000
    }
    func scheduleIdleCheck(
        afterMilliseconds delay: UInt64,
        action: @escaping @MainActor @Sendable () -> Void
    ) {}
    func cancelIdleCheck() {}
}

@MainActor
private final class SelfTestStatusMenu: StatusMenuPresenting {
    func updateStatusMenu(_ state: StatusMenuState) {}
}

@MainActor
final class SelfTestTerminator: AppTerminating {
    func terminate() {}
}

@MainActor
private final class SelfTestReadingCoordinator: ReadingCoordinating {
    var onEvent: ((ReadingCoordinatorEvent) -> Void)?
    func start(_ start: ReadingStart) {}
    func pause(taskID: SpeechTaskID) {}
    func resume(taskID: SpeechTaskID) {}
    func stop(taskID: SpeechTaskID) {}
    func seek(taskID: SpeechTaskID, toMilliseconds: UInt64) {}
    func setSpeed(taskID: SpeechTaskID, percent: Int) {}
}

@MainActor
private final class SelfTestDictationCoordinator: DictationCoordinating {
    var onEvent: ((DictationCoordinatorEvent) -> Void)?
    func start(_ start: DictationStart) {}
    func pause(taskID: SpeechTaskID) {}
    func resume(taskID: SpeechTaskID) {}
    func finish(taskID: SpeechTaskID) {}
    func cancel(taskID: SpeechTaskID) {}
    func retry(taskID: SpeechTaskID) {}
    func discard(taskID: SpeechTaskID) {}
    func deliver(taskID: SpeechTaskID, text: String) {}
}

@MainActor
private final class SelfTestSpeechWorkers: SpeechWorkerControlling {
    func unload(reading: Bool, dictation: Bool) {}
}

@MainActor
private final class SelfTestSettingsPresenter: SettingsPresenting {
    func show(openModels: Bool) {}
    func updateMicrophoneKeyStatus(_ status: MicrophoneKey.Status) {}
    func refreshPreferences() {}
}

private enum SelfTestError: Error, Sendable {
    case timedOut
    case failed(String)

    var reason: String {
        switch self {
        case .timedOut: return "speech worker timed out"
        case .failed(let message): return message
        }
    }
}

struct SelfTestReport: Codable {
    struct Resources: Codable {
        let appIconLoaded: Bool
        let iconsLoaded: Int
        let voiceSamplesLoaded: Int
    }

    struct Worker: Codable {
        let found: Bool
        let started: Bool
        let readingChunks: Int
        let dictationCompleted: Bool
        let unloaded: Bool
        let remainingChildren: Int
        let mode: String
    }

    struct Shell: Codable {
        let realCapsuleHost: Bool
        let panelVisible: Bool
        let panelKey: Bool
        let mainQueueResponded: Bool
        let statesChecked: Bool
        let finalState: String
    }

    let ok: Bool
    let reason: String?
    let bundleIdentifier: String
    let cwd: String
    let executable: String
    let resources: Resources
    let licensesPresent: Bool
    let speechWorker: Worker
    let shell: Shell
    let durationMs: Int
}

@MainActor
final class SelfTestAppDelegate: NSObject, NSApplicationDelegate {
    private final class DoneFlag: Sendable {
        private let state = Mutex(false)
        func isSet() -> Bool { state.withLock { $0 } }
        func mark() { state.withLock { $0 = true } }
    }

    nonisolated private static let mainLoopTimeoutSeconds: TimeInterval = 15.0
    nonisolated private static let realModelTimeoutSeconds: TimeInterval = 300.0
    private let finished = DoneFlag()
    private let waitForSIGTERM: Bool
    private let modelFolders: [URL]
    private let audioFile: URL?
    private let soakMinutes: Double?
    private var terminationSignal: TerminationSignalHandler?

    init(
        waitForSIGTERM: Bool = false,
        modelFolders: [URL] = [],
        audioFile: URL? = nil,
        soakMinutes: Double? = nil
    ) {
        self.waitForSIGTERM = waitForSIGTERM
        self.modelFolders = modelFolders
        self.audioFile = audioFile
        self.soakMinutes = soakMinutes
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if waitForSIGTERM {
            let handler = TerminationSignalHandler(source: SystemTerminationSignalSource()) {
                NSApp.terminate(nil)
            }
            handler.start()
            terminationSignal = handler
            print("{\"ready\":true}")
            fflush(stdout)
            return
        }

        let doneFlag = finished
        let timeout: TimeInterval
        if modelFolders.isEmpty {
            timeout = Self.mainLoopTimeoutSeconds
        } else {
            timeout = max(Self.realModelTimeoutSeconds, (soakMinutes ?? 0) * 60.0 + 180.0)
        }
        let watchdog = Thread {
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if doneFlag.isSet() {
                    return
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
            if !doneFlag.isSet() {
                let message = "{\"ok\":false,\"reason\":\"main loop blocked\"}\n"
                message.withCString { pointer in
                    _ = Darwin.write(STDOUT_FILENO, pointer, strlen(pointer))
                }
                Darwin._exit(EXIT_FAILURE)
            }
        }
        watchdog.name = "local.ahampo.selftest.watchdog"
        watchdog.start()

        let folders = modelFolders
        let audio = audioFile
        let soak = soakMinutes
        DispatchQueue.main.async { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let status: Int32
                if folders.isEmpty {
                    status = await SelfTestRunner.run(mainQueueResponded: true)
                } else {
                    status = await RealModelSelfTestRunner.run(
                        modelFolders: folders,
                        audioFile: audio,
                        soakMinutes: soak
                    )
                }
                self.finished.mark()
                exit(status)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        terminationSignal?.stop()
        terminationSignal = nil
        if waitForSIGTERM {
            print("{\"ok\":true,\"signal\":\"SIGTERM\",\"terminatedCleanly\":true}")
            fflush(stdout)
        }
    }
}

enum SelfTestRunner {
    static let workerTimeoutSeconds: Double = 5.0

    static func run(mainQueueResponded: Bool = false) async -> Int32 {
        let started = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let executableURL = Self.resolveExecutableURL()
        let cwd = FileManager.default.currentDirectoryPath
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "unknown"

        let (resources, resourceReason) = checkResources(executableURL: executableURL)
        let (licensesPresent, licenseReason) = checkLicenses(executableURL: executableURL)
        let (worker, workerReason) = await checkSpeechWorkerPool(executableURL: executableURL)
        let (shellCheck, shellReason) = await checkShellWithRealHost(mainQueueResponded: mainQueueResponded)

        let inAppBundle = Bundle.main.bundleURL.pathExtension == "app"
        let failureReason: String?
        if let resourceReason {
            failureReason = resourceReason
        } else if inAppBundle, let licenseReason {
            failureReason = licenseReason
        } else if let workerReason {
            failureReason = workerReason
        } else if let shellReason {
            failureReason = shellReason
        } else {
            failureReason = nil
        }

        let ok = failureReason == nil
        let elapsedMs = Int((clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - started) / 1_000_000)
        let report = SelfTestReport(
            ok: ok,
            reason: failureReason,
            bundleIdentifier: bundleIdentifier,
            cwd: cwd,
            executable: executableURL.path,
            resources: resources,
            licensesPresent: licensesPresent,
            speechWorker: worker,
            shell: shellCheck,
            durationMs: elapsedMs
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(report),
           let line = String(data: data, encoding: .utf8) {
            print(line)
        } else {
            print("{\"ok\":false,\"reason\":\"failed to encode self-test report\"}")
        }
        fflush(stdout)
        return ok ? EXIT_SUCCESS : EXIT_FAILURE
    }

    private static func resolveExecutableURL() -> URL {
        if let url = Bundle.main.executableURL {
            return url.resolvingSymlinksInPath()
        }
        return URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    }

    private static func checkResources(executableURL: URL) -> (SelfTestReport.Resources, String?) {
        let uiBundle = AppResourceBundle.locate(executableURL: executableURL)
        let bundles = [uiBundle, Bundle.main].compactMap { $0 }

        func findURL(name: String, ext: String, subdirectory: String?) -> URL? {
            for bundle in bundles {
                if let subdirectory,
                   let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory) {
                    return url
                }
                if let url = bundle.url(forResource: name, withExtension: ext) {
                    return url
                }
            }
            return nil
        }

        var missing: String?
        let appIconURL = findURL(name: "AppIcon", ext: "icns", subdirectory: nil)
        let appIconLoaded = appIconURL.flatMap { try? Data(contentsOf: $0) }.map { !$0.isEmpty } ?? false
        if !appIconLoaded && missing == nil {
            missing = "missing resource: AppIcon.icns"
        }

        var iconsLoaded = 0
        for name in BrandIcon.iconNames {
            if let url = findURL(name: name, ext: "png", subdirectory: "Icons"),
               let data = try? Data(contentsOf: url), !data.isEmpty {
                iconsLoaded += 1
            } else if missing == nil {
                missing = "missing resource: Icons/\(name).png"
            }
        }

        var voiceSamplesLoaded = 0
        for voice in ReadingVoice.allCases {
            if let url = findURL(name: voice.filename, ext: "m4a", subdirectory: "VoiceSamples"),
               let file = try? AVAudioFile(forReading: url),
               file.length > 0 {
                voiceSamplesLoaded += 1
            } else if missing == nil {
                missing = "missing resource: VoiceSamples/\(voice.filename).m4a"
            }
        }

        return (
            SelfTestReport.Resources(
                appIconLoaded: appIconLoaded,
                iconsLoaded: iconsLoaded,
                voiceSamplesLoaded: voiceSamplesLoaded
            ),
            missing
        )
    }

    private static func checkLicenses(executableURL: URL) -> (Bool, String?) {
        let fm = FileManager.default
        let base: URL
        if let resourceURL = Bundle.main.resourceURL, Bundle.main.bundleURL.pathExtension == "app" {
            base = resourceURL
        } else {
            return (true, nil)
        }
        let required = ["LICENSE", "NOTICE", "THIRD_PARTY.md", "BRAND.md", "licenses"]
        for name in required {
            if !fm.fileExists(atPath: base.appendingPathComponent(name).path) {
                return (false, "missing license file: \(name)")
            }
        }
        return (true, nil)
    }

    private static func checkSpeechWorkerPool(executableURL: URL) async -> (SelfTestReport.Worker, String?) {
        let workerURL = executableURL.deletingLastPathComponent().appendingPathComponent("ahampo-speech")
        guard FileManager.default.isExecutableFile(atPath: workerURL.path) else {
            return (
                SelfTestReport.Worker(
                    found: false,
                    started: false,
                    readingChunks: 0,
                    dictationCompleted: false,
                    unloaded: false,
                    remainingChildren: 0,
                    mode: "fake"
                ),
                "missing speech worker: ahampo-speech"
            )
        }

        let pool = SpeechEnginePool(
            reading: SpeechWorkerLaunch(
                executableURL: workerURL,
                arguments: ["fake-reading", "--chunk-count", "1", "--samples-per-chunk", "2400"]
            ),
            dictation: SpeechWorkerLaunch(
                executableURL: workerURL,
                arguments: ["fake-dictation"]
            )
        )

        final class ProbeState: Sendable {
            struct Snapshot: Sendable {
                var started = false
                var readingChunks = 0
                var dictationCompleted = false
                var unloaded = false
            }
            private let box = Mutex(Snapshot())
            func update(_ body: (inout Snapshot) -> Void) { box.withLock { body(&$0) } }
            func snapshot() -> Snapshot { box.withLock { $0 } }
        }

        let probe = ProbeState()
        let timeoutNanoseconds = UInt64(workerTimeoutSeconds * 1_000_000_000)

        var errorReason: String?
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await pool.synthesizer.prepare()
                    probe.update { $0.started = true }
                    let request = SynthesisRequest(
                        text: "Hello",
                        voice: "af_heart",
                        language: .english
                    )
                    var chunks = 0
                    for try await chunk in pool.synthesizer.synthesize(request) {
                        if !chunk.samples.isEmpty {
                            chunks += 1
                        }
                    }
                    guard chunks > 0 else {
                        throw SelfTestError.failed("fake reading returned no audio chunks")
                    }
                    probe.update { $0.readingChunks = chunks }

                    try await pool.transcriber.prepare()
                    let transcription = try await pool.transcriber.transcribe(
                        TranscriptionRequest(
                            samples: [Float](repeating: 0.01, count: 1_600),
                            sampleRate: 16_000,
                            language: .english
                        )
                    )
                    guard !transcription.text.isEmpty || transcription.words.isEmpty else {
                        throw SelfTestError.failed("fake dictation returned malformed result")
                    }
                    probe.update { $0.dictationCompleted = true }

                    await pool.unload(reading: true, dictation: true)
                    let readingStatus = await pool.status(for: .reading)
                    let dictationStatus = await pool.status(for: .dictation)
                    guard readingStatus == .unloaded, dictationStatus == .unloaded else {
                        throw SelfTestError.failed("speech workers did not report unloaded")
                    }
                    probe.update { $0.unloaded = true }
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: timeoutNanoseconds)
                    throw SelfTestError.timedOut
                }
                guard let _ = try await group.next() else {
                    group.cancelAll()
                    return
                }
                group.cancelAll()
            }
        } catch let error as SelfTestError {
            errorReason = error.reason
            await shutdownWithBound(pool)
        } catch {
            errorReason = "speech worker failed: \(error.localizedDescription)"
            await shutdownWithBound(pool)
        }

        let remaining = countChildProcesses()
        if errorReason == nil && remaining > 0 {
            errorReason = "speech worker process still running after unload"
        }

        let snap = probe.snapshot()
        return (
            SelfTestReport.Worker(
                found: true,
                started: snap.started,
                readingChunks: snap.readingChunks,
                dictationCompleted: snap.dictationCompleted,
                unloaded: snap.unloaded,
                remainingChildren: remaining,
                mode: "fake"
            ),
            errorReason
        )
    }

    private static func shutdownWithBound(_ pool: SpeechEnginePool) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await pool.shutdown()
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            _ = await group.next()
            group.cancelAll()
        }
    }

    static func countChildProcesses() -> Int {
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

    @MainActor
    private static func checkShellWithRealHost(mainQueueResponded: Bool) async -> (SelfTestReport.Shell, String?) {
        let suiteName = "local.ahampo.selftest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return (
                SelfTestReport.Shell(
                    realCapsuleHost: false,
                    panelVisible: false,
                    panelKey: false,
                    mainQueueResponded: mainQueueResponded,
                    statesChecked: false,
                    finalState: "unavailable"
                ),
                "shell self-test failed: could not create temporary preferences suite"
            )
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let capsuleHost = CapsuleWindowHost(
            defaults: defaults,
            focusPolicy: .editingOnly,
            headless: true
        )
        let shell = AppShell(dependencies: AppShellDependencies(
            reading: SelfTestReadingCoordinator(),
            readingPreparation: ReadingRequestPreparer(
                settings: { ReadingSettings.load(from: defaults) }),
            dictation: SelfTestDictationCoordinator(),
            workers: SelfTestSpeechWorkers(),
            clipboard: SelfTestClipboard(),
            selection: SelfTestSelection(),
            shortcuts: SelfTestShortcuts(),
            microphoneKey: SelfTestMicrophoneKey(),
            clock: SelfTestClock(),
            settings: SelfTestSettingsPresenter(),
            capsule: capsuleHost,
            statusMenu: SelfTestStatusMenu(),
            terminator: SelfTestTerminator(),
            defaults: defaults,
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.selftest",
                hasInstalledAppRunning: true,
                modelsReady: false,
                focusPolicy: .editingOnly
            )
        ))
        capsuleHost.onAction = { [weak shell] action in
            shell?.handle(action)
        }
        capsuleHost.onAppearanceChanged = { [weak shell] in
            shell?.handleAppearanceChanged()
        }

        shell.start()
        shell.handlePreferencesChanged()
        await Task.yield()
        shell.handle(.expand)
        shell.handle(.changeDraft(text: "Self test", selection: TextRange(location: 9, length: 0)))
        let echoed = shell.store.state.draft == "Self test"
            && capsuleHost.capsuleView.lastAppliedState?.text == "Self test"
        shell.handle(.clearDraft)
        shell.handle(.hide)
        let panelVisible = capsuleHost.panel.isVisible
        let panelKey = capsuleHost.panel.isKeyWindow
        let finalState = shell.store.viewState.state.rawValue

        let reason: String?
        if !mainQueueResponded {
            reason = "main loop blocked"
        } else if panelVisible || panelKey {
            reason = "shell self-test failed: headless panel became visible or key"
        } else if !echoed {
            reason = "shell self-test failed: draft echo mismatch"
        } else if finalState != CapsuleState.idle.rawValue {
            reason = "shell self-test failed: unexpected final state \(finalState)"
        } else {
            reason = nil
        }

        return (
            SelfTestReport.Shell(
                realCapsuleHost: true,
                panelVisible: panelVisible,
                panelKey: panelKey,
                mainQueueResponded: mainQueueResponded,
                statesChecked: echoed,
                finalState: finalState
            ),
            reason
        )
    }
}
