import AVFoundation
import AppKit
import Darwin
import Foundation
import Synchronization
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniFeatures
import AmapoaniSpeech

struct RealModelSelfTestStep: Codable {
    let name: String
    let ok: Bool
    let durationMs: Int
    let detail: String?
}

struct RealModelSelfTestReport: Codable {
    let ok: Bool
    let reason: String?
    let bundleIdentifier: String
    let executable: String
    let durationMs: Int
    let steps: [RealModelSelfTestStep]
}

@MainActor
final class SelfTestSilentTimeLimitSound: DictationSoundPlaying {
    var playCount = 0
    func playTimeLimitSound() {
        playCount += 1
    }
}

final class SelfTestInMemoryPasteboard: AmapoaniDesktop.Pasteboard {
    private struct State: Sendable {
        var snapshot: ClipboardSnapshot = ClipboardSnapshot(items: [])
        var changeCount: Int = 1
    }

    private let state = Mutex(State())

    var changeCount: Int {
        state.withLock { $0.changeCount }
    }

    var isAccessRestricted: Bool { false }

    func read() -> ClipboardReadResult {
        state.withLock { current in
            current.snapshot.isEmpty ? .empty : .snapshot(current.snapshot)
        }
    }

    func string() -> String? {
        state.withLock { $0.snapshot.string(forType: ClipboardOwner.textType) }
    }

    func clearContents(expectedChangeCount: Int) -> PasteboardWriteResult {
        state.withLock { current in
            guard current.changeCount == expectedChangeCount else {
                return .changeCountMismatch
            }
            current.snapshot = ClipboardSnapshot(items: [])
            current.changeCount += 1
            return .written(changeCount: current.changeCount)
        }
    }

    func write(_ snapshot: ClipboardSnapshot, expectedChangeCount: Int) -> PasteboardWriteResult {
        state.withLock { current in
            guard current.changeCount == expectedChangeCount else {
                return .changeCountMismatch
            }
            current.snapshot = snapshot
            current.changeCount += 1
            return .written(changeCount: current.changeCount)
        }
    }
}

final class SelfTestFakeDeliverer: Delivering {
    private let delivered = Mutex<[String]>([])
    private let destination: Destination

    init() {
        let app = DesktopApplication(
            processIdentifier: 99999,
            bundleIdentifier: "local.ahampo.selftest.editor",
            localizedName: "SelfTestEditor",
            bundleURL: nil
        )
        self.destination = Destination(
            application: app,
            window: AccessibilityElement(1),
            field: AccessibilityElement(2),
            contents: "",
            range: TextRange(location: 0, length: 0),
            insertion: .accessibility
        )
    }

    var deliveredTexts: [String] {
        delivered.withLock { $0 }
    }

    func captureDestination() async -> DestinationCapture {
        .destination(destination)
    }

    func checkDestination(_ destination: Destination) async -> DestinationCheck {
        .verified
    }

    func deliver(_ text: String, to destination: Destination) async -> DeliveryResult {
        delivered.withLock { $0.append(text) }
        return .delivered
    }
}

@MainActor
final class SelfTestControllableSelection: ShellSelection {
    var selection: SelectionReading = .empty
    private let destinationOwner: InvocationDestinationOwner

    init(destinationOwner: InvocationDestinationOwner) {
        self.destinationOwner = destinationOwner
    }

    func readSelection() async -> SelectionReading {
        selection
    }

    func captureDestination() async -> DestinationCapture {
        await destinationOwner.captureDestination()
    }

    func captureDestination(for invocationID: InvocationID) async -> DestinationCapture {
        await destinationOwner.captureDestination(for: invocationID.rawValue)
    }

    func endInvocation() {
        let owner = destinationOwner
        Task { await owner.endInvocation() }
    }

    func endInvocation(_ invocationID: InvocationID) {
        let owner = destinationOwner
        let raw = invocationID.rawValue
        Task { await owner.endInvocation(raw) }
    }
}

enum SelfTestDictationView: CaseIterable {
    case small
    case expandedWithKeyboard
    case expandedWithoutKeyboard
}

enum RealModelSelfTestRunner {
    private struct LoadedWAV {
        let samples: [Float]
        let format: AudioFormat
    }

    private struct SplitMix64 {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func nextInt(upperBound: Int) -> Int {
            Int(next() % UInt64(max(1, upperBound)))
        }
    }

    @MainActor
    static func run(
        modelFolders: [URL],
        audioFile: URL?,
        soakMinutes: Double? = nil
    ) async -> Int32 {
        let totalStart = nowMs()
        let executableURL = resolveExecutableURL()
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "local.ahampo.selftest"
        var steps: [RealModelSelfTestStep] = []

        let suiteName = "local.ahampo.selftest.real.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            emitReport(
                ok: false,
                reason: "could not create temporary preferences suite",
                bundleIdentifier: bundleIdentifier,
                executable: executableURL.path,
                durationMs: elapsedMs(since: totalStart),
                steps: steps
            )
            return EXIT_FAILURE
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempModelRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ahampo-selftest-models-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempModelRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempModelRoot) }

        let loadedAudio: LoadedWAV
        do {
            guard let audioFile else {
                throw NSError(
                    domain: "RealModelSelfTest",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "missing --audio <file> argument"]
                )
            }
            loadedAudio = try loadWAV(at: audioFile)
        } catch {
            steps.append(RealModelSelfTestStep(
                name: "loadAudio",
                ok: false,
                durationMs: elapsedMs(since: totalStart),
                detail: error.localizedDescription
            ))
            emitReport(
                ok: false,
                reason: error.localizedDescription,
                bundleIdentifier: bundleIdentifier,
                executable: executableURL.path,
                durationMs: elapsedMs(since: totalStart),
                steps: steps
            )
            return EXIT_FAILURE
        }

        let inputDevice = FakeAudioInputDevice(format: loadedAudio.format)
        let outputDevice = FakeAudioOutputDevice()
        let fakePasteboard = SelfTestInMemoryPasteboard()
        let fakeDeliverer = SelfTestFakeDeliverer()
        var selectionController: SelfTestControllableSelection?

        var expandedSearchLocations: [URL] = []
        let fm = FileManager.default
        for folder in modelFolders {
            expandedSearchLocations.append(folder)
            if let children = try? fm.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for child in children {
                    if (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        expandedSearchLocations.append(child)
                    }
                }
            }
        }

        var overrides = LiveRuntimeOverrides()
        overrides.defaults = defaults
        overrides.bundleIdentifier = "local.ahampo.selftest"
        overrides.hasInstalledAppRunning = true
        overrides.focusPolicy = .editingOnly
        overrides.headless = true
        overrides.modelRoot = tempModelRoot
        overrides.searchLocations = expandedSearchLocations
        overrides.baseURL = URL(string: "http://127.0.0.1:1")!
        overrides.fluidAudioCaches = []
        overrides.huggingFaceCaches = []
        overrides.inputDevice = inputDevice
        overrides.outputDevice = outputDevice
        overrides.pasteboard = fakePasteboard
        overrides.deliverer = fakeDeliverer
        overrides.selectionFactory = { owner in
            let sel = SelfTestControllableSelection(destinationOwner: owner)
            selectionController = sel
            return sel
        }
        overrides.shortcuts = SelfTestShortcuts()
        overrides.microphoneKey = SelfTestMicrophoneKey()
        overrides.terminator = SelfTestTerminator()
        overrides.microphonePermission = { true }
        overrides.timeLimitSound = SelfTestSilentTimeLimitSound()
        overrides.createSettingsWindow = false

        let launchBaselineMB = physicalFootprintMB(pid: getpid())
        steps.append(RealModelSelfTestStep(
            name: "launchFootprint",
            ok: true,
            durationMs: elapsedMs(since: totalStart),
            detail: String(format: "mainMB=%.1f", launchBaselineMB)
        ))

        let composition = Composition.makeLive(
            statusMenuAdapter: StatusMenuAdapter(),
            overrides: overrides
        )
        let shell = composition.shell
        shell.start()

        var advanceOutput = true
        let outputDriver = Task { @MainActor in
            while !Task.isCancelled {
                if advanceOutput, outputDevice.isRunning {
                    outputDevice.advance(frames: 4_800)
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
        defer { outputDriver.cancel() }

        func recordStep(_ name: String, _ body: () async throws -> String?) async -> Bool {
            let start = nowMs()
            do {
                let detail = try await body()
                steps.append(RealModelSelfTestStep(
                    name: name,
                    ok: true,
                    durationMs: elapsedMs(since: start),
                    detail: detail
                ))
                return true
            } catch {
                steps.append(RealModelSelfTestStep(
                    name: name,
                    ok: false,
                    durationMs: elapsedMs(since: start),
                    detail: error.localizedDescription
                ))
                return false
            }
        }

        let prepReadOK = await recordStep("prepareReading") {
            let state = try await composition.speechRuntime.modelLibrary.prepare(
                .reading,
                using: composition.speechRuntime.preparationProvider.preparer(for: .reading)
            )
            guard state == .ready else {
                throw failure("reading model state was \(state)")
            }
            return "ready"
        }

        let prepDictOK = await recordStep("prepareDictation") {
            let state = try await composition.speechRuntime.modelLibrary.prepare(
                .dictation,
                using: composition.speechRuntime.preparationProvider.preparer(for: .dictation)
            )
            guard state == .ready else {
                throw failure("dictation model state was \(state)")
            }
            let ready = await waitUntil(timeoutSeconds: 5) { shell.modelsReady }
            guard ready else {
                throw failure("shell.modelsReady did not become true")
            }
            return "ready"
        }

        if prepReadOK {
            _ = await recordStep("readEnglish") {
                let sentences = "The morning sun rose over the quiet hills. Local speech is ready to read aloud."
                return try await runReading(
                    text: sentences,
                    shell: shell,
                    selection: selectionController,
                    outputDevice: outputDevice,
                    verifyWith: prepDictOK ? composition.speechRuntime.transcriber : nil,
                    verifyLanguage: .english
                )
            }

            _ = await recordStep("readSpanish") {
                let sentences = "El sol de la mañana salió sobre las colinas tranquilas. La lectura local está lista para comenzar."
                return try await runReading(
                    text: sentences,
                    shell: shell,
                    selection: selectionController,
                    outputDevice: outputDevice,
                    verifyWith: prepDictOK ? composition.speechRuntime.transcriber : nil,
                    verifyLanguage: .spanish
                )
            }

            _ = await recordStep("seekAndPause") {
                advanceOutput = false
                defer { advanceOutput = true }
                selectionController?.selection = .text(
                    "First sentence for seeking and pausing cleanly. Second sentence keeps audio playing while we seek and pause."
                )
                shell.handle(.readAloud)
                let playing = await waitUntil(timeoutSeconds: 15) {
                    shell.store.state.reading?.phase == .playing && !outputDevice.scheduledSlices.isEmpty
                }
                guard playing else {
                    throw failure("reading did not reach playing: \(shell.store.state.message)")
                }
                shell.handle(.seek(toMilliseconds: 500))
                await Task.yield()
                shell.handle(.togglePlayback)
                let paused = await waitUntil(timeoutSeconds: 2) {
                    shell.store.state.reading?.phase == .paused
                }
                guard paused else {
                    throw failure("reading did not pause")
                }
                shell.handle(.stopPlayback)
                let stopped = await waitUntil(timeoutSeconds: 2) {
                    shell.store.state.activity == .none
                }
                guard stopped else {
                    throw failure("reading did not stop")
                }
                return "seeked and paused"
            }
        }

        if prepDictOK {
            _ = await recordStep("dictateToDestination") {
                try await runDictation(
                    .small,
                    audio: loadedAudio,
                    composition: composition,
                    inputDevice: inputDevice,
                    deliverer: fakeDeliverer
                )
            }

            _ = await recordStep("dictateToDraft") {
                try await runDictation(
                    .expandedWithKeyboard,
                    audio: loadedAudio,
                    composition: composition,
                    inputDevice: inputDevice,
                    deliverer: fakeDeliverer
                )
            }

            _ = await recordStep("dictateExpandedToDestination") {
                try await runDictation(
                    .expandedWithoutKeyboard,
                    audio: loadedAudio,
                    composition: composition,
                    inputDevice: inputDevice,
                    deliverer: fakeDeliverer
                )
            }
        }

        if prepReadOK && prepDictOK {
            _ = await recordStep("modelsReadyFootprint") {
                let snapshot = await measureFootprintSnapshot(pool: composition.speechRuntime.managedPool)
                let deltaMB = snapshot.mainMB - launchBaselineMB
                return String(
                    format: "mainMB=%.1f readingWorkerMB=%.1f dictationWorkerMB=%.1f totalMB=%.1f mainDeltaFromLaunchMB=%.1f",
                    snapshot.mainMB, snapshot.readingWorkerMB, snapshot.dictationWorkerMB, snapshot.totalMB, deltaMB
                )
            }
        }

        let unloadOK = await recordStep("unload") {
            await composition.speechRuntime.unloadAndWait(reading: true, dictation: true)
            let readStatus = await composition.speechRuntime.managedPool.status(for: .reading)
            let dictStatus = await composition.speechRuntime.managedPool.status(for: .dictation)
            guard readStatus == .unloaded, dictStatus == .unloaded else {
                throw failure("workers did not unload: reading=\(readStatus.rawValue), dictation=\(dictStatus.rawValue)")
            }
            let children = SelfTestRunner.countChildProcesses()
            guard children == 0 else {
                throw failure("\(children) child processes remained after unload")
            }
            let afterUnloadMB = physicalFootprintMB(pid: getpid())
            return String(
                format: "0 children, mainMB=%.1f mainDeltaFromLaunchMB=%.1f",
                afterUnloadMB, afterUnloadMB - launchBaselineMB
            )
        }

        if prepReadOK && prepDictOK && unloadOK {
            _ = await recordStep("reuseAfterUnload") {
                _ = try await runReading(
                    text: "Workers started again without an error.",
                    shell: shell,
                    selection: selectionController,
                    outputDevice: outputDevice
                )
                let kept = try await runDictation(
                    .expandedWithKeyboard,
                    audio: loadedAudio,
                    composition: composition,
                    inputDevice: inputDevice,
                    deliverer: fakeDeliverer
                )
                _ = try await runDictation(
                    .expandedWithoutKeyboard,
                    audio: loadedAudio,
                    composition: composition,
                    inputDevice: inputDevice,
                    deliverer: fakeDeliverer
                )
                return kept
            }
        }

        if prepReadOK && prepDictOK && unloadOK, let soakMinutes, soakMinutes > 0 {
            _ = await recordStep("soak") {
                var rng = SplitMix64(state: 0xA4A9_0A41_2026_1223)
                _ = try await runReading(
                    text: "Warm up round for the soak check.",
                    shell: shell,
                    selection: selectionController,
                    outputDevice: outputDevice
                )
                _ = try await runDictation(
                    .expandedWithKeyboard,
                    audio: loadedAudio,
                    composition: composition,
                    inputDevice: inputDevice,
                    deliverer: fakeDeliverer
                )

                let soakStartSnapshot = await measureFootprintSnapshot(pool: composition.speechRuntime.managedPool)
                var peakMainMB = soakStartSnapshot.mainMB
                var peakReadingWorkerMB = soakStartSnapshot.readingWorkerMB
                var peakDictationWorkerMB = soakStartSnapshot.dictationWorkerMB
                var reads = 0
                var dictations = 0
                var seeks = 0
                var cancels = 0
                var unloads = 0

                let endTime = ContinuousClock.now + .milliseconds(Int(soakMinutes * 60_000.0))
                while ContinuousClock.now < endTime {
                    let action = rng.nextInt(upperBound: 5)
                    switch action {
                    case 0:
                        let text = (rng.nextInt(upperBound: 2) == 0)
                            ? "The quiet wind moved across the valley."
                            : "El viento tranquilo pasó por el valle."
                        _ = try await runReading(
                            text: text,
                            shell: shell,
                            selection: selectionController,
                            outputDevice: outputDevice
                        )
                        reads += 1
                    case 1:
                        _ = try await runDictation(
                            SelfTestDictationView.allCases[rng.nextInt(upperBound: SelfTestDictationView.allCases.count)],
                            audio: loadedAudio,
                            composition: composition,
                            inputDevice: inputDevice,
                            deliverer: fakeDeliverer
                        )
                        dictations += 1
                    case 2:
                        advanceOutput = false
                        selectionController?.selection = .text(
                            "Seeking during the soak run keeps audio moving cleanly."
                        )
                        shell.handle(.readAloud)
                        let playing = await waitUntil(timeoutSeconds: 15) {
                            shell.store.state.reading?.phase == .playing && !outputDevice.scheduledSlices.isEmpty
                        }
                        advanceOutput = true
                        guard playing else {
                            throw failure("soak seek did not start playing: \(shell.store.state.message)")
                        }
                        shell.handle(.seek(toMilliseconds: 250))
                        await Task.yield()
                        shell.handle(.stopPlayback)
                        guard await waitUntil(timeoutSeconds: 5, { shell.store.state.activity == .none }) else {
                            throw failure("soak seek did not stop")
                        }
                        seeks += 1
                    case 3:
                        if rng.nextInt(upperBound: 2) == 0 {
                            selectionController?.selection = .text(
                                "Cancelling a reading mid-flight should leave the shell idle."
                            )
                            shell.handle(.readAloud)
                            try? await Task.sleep(nanoseconds: 60_000_000)
                            shell.handle(.cancelSpeechTask)
                        } else {
                            shell.handle(.expand)
                            shell.handle(.startDictation)
                            _ = await waitUntil(timeoutSeconds: 5) { inputDevice.isRunning }
                            try? await Task.sleep(nanoseconds: 40_000_000)
                            shell.handle(.cancelDictation)
                        }
                        guard await waitUntil(timeoutSeconds: 5, { shell.store.state.activity == .none }) else {
                            throw failure("soak cancel did not return to idle")
                        }
                        cancels += 1
                    default:
                        let mode = rng.nextInt(upperBound: 3)
                        let unloadRead = mode == 0 || mode == 2
                        let unloadDict = mode == 1 || mode == 2
                        await composition.speechRuntime.unloadAndWait(
                            reading: unloadRead,
                            dictation: unloadDict
                        )
                        if unloadRead && unloadDict {
                            let children = SelfTestRunner.countChildProcesses()
                            guard children == 0 else {
                                throw failure("soak unload left \(children) child processes")
                            }
                        }
                        unloads += 1
                    }
                    let snapshot = await measureFootprintSnapshot(pool: composition.speechRuntime.managedPool)
                    if snapshot.mainMB > peakMainMB {
                        peakMainMB = snapshot.mainMB
                    }
                    if snapshot.readingWorkerMB > peakReadingWorkerMB {
                        peakReadingWorkerMB = snapshot.readingWorkerMB
                    }
                    if snapshot.dictationWorkerMB > peakDictationWorkerMB {
                        peakDictationWorkerMB = snapshot.dictationWorkerMB
                    }
                }

                let finalSnapshot = await measureFootprintSnapshot(pool: composition.speechRuntime.managedPool)
                let deltaFromLaunchMB = finalSnapshot.mainMB - launchBaselineMB
                let deltaDuringSoakMB = finalSnapshot.mainMB - soakStartSnapshot.mainMB
                let summary = String(
                    format: "reads=%d dictations=%d seeks=%d cancels=%d unloads=%d launchMainMB=%.1f soakStartMainMB=%.1f peakMainMB=%.1f finalMainMB=%.1f deltaFromLaunchMB=%.1f deltaDuringSoakMB=%.1f peakReadingWorkerMB=%.1f peakDictationWorkerMB=%.1f",
                    reads, dictations, seeks, cancels, unloads,
                    launchBaselineMB, soakStartSnapshot.mainMB, peakMainMB, finalSnapshot.mainMB,
                    deltaFromLaunchMB, deltaDuringSoakMB, peakReadingWorkerMB, peakDictationWorkerMB
                )
                guard deltaDuringSoakMB <= 50.0, deltaFromLaunchMB <= 60.0 else {
                    throw failure("memory growth exceeded limit: \(summary)")
                }
                return summary
            }
        }

        _ = await recordStep("quit") {
            composition.settingsController.stop()
            shell.prepareForQuit()
            composition.speechRuntime.shutdownSynchronously(timeoutSeconds: 1.0)
            let children = SelfTestRunner.countChildProcesses()
            guard children == 0 else {
                throw failure("\(children) child processes survived quit")
            }
            return "0 children"
        }

        let failedStep = steps.first(where: { !$0.ok })
        let ok = failedStep == nil
        let reason = failedStep.map { "\($0.name): \($0.detail ?? "failed")" }
        emitReport(
            ok: ok,
            reason: reason,
            bundleIdentifier: bundleIdentifier,
            executable: executableURL.path,
            durationMs: elapsedMs(since: totalStart),
            steps: steps
        )
        return ok ? EXIT_SUCCESS : EXIT_FAILURE
    }

    @MainActor
    private static func runDictation(
        _ view: SelfTestDictationView,
        audio: LoadedWAV,
        composition: LiveComposition,
        inputDevice: FakeAudioInputDevice,
        deliverer: SelfTestFakeDeliverer
    ) async throws -> String {
        let shell = composition.shell
        let earlierDraft = "Earlier note"
        composition.capsuleHost.headlessHasKeyboard = view == .expandedWithKeyboard
        defer { composition.capsuleHost.headlessHasKeyboard = false }
        shell.handle(view == .small ? .collapse : .expand)
        shell.handle(.clearDraft)
        shell.handle(.changeDraft(
            text: earlierDraft,
            selection: TextRange(location: earlierDraft.utf16.count, length: 0)
        ))
        let deliveredBefore = deliverer.deliveredTexts.count
        shell.handle(.startDictation)
        guard await waitUntil(timeoutSeconds: 10, { inputDevice.isRunning }) else {
            throw failure("\(view) microphone did not start: \(shell.store.state.message)")
        }
        await feedAudio(audio, to: inputDevice)
        shell.handle(.finishDictation)
        guard await waitUntil(timeoutSeconds: 30, { shell.store.state.activity == .none }) else {
            throw failure("\(view) dictation did not finish: \(shell.store.state.message)")
        }
        let delivered = Array(deliverer.deliveredTexts.dropFirst(deliveredBefore))
        let draft = shell.store.state.draft
        guard draft.hasPrefix(earlierDraft) else {
            throw failure("\(view) dictation changed the earlier draft")
        }
        let kept = draft.dropFirst(earlierDraft.count).trimmingCharacters(in: .whitespacesAndNewlines)
        if view == .expandedWithKeyboard {
            guard delivered.isEmpty else {
                throw failure("\(view) dictation was delivered \(delivered.count) times instead of staying in the draft")
            }
            guard !kept.isEmpty else {
                throw failure("\(view) dictation left no words in the draft (message: \(shell.store.state.message))")
            }
            return kept
        }
        guard delivered.count == 1, let text = delivered.first,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw failure("\(view) dictation was delivered \(delivered.count) times instead of once (message: \(shell.store.state.message))")
        }
        guard draft == earlierDraft else {
            throw failure("\(view) dictation left delivered words in the draft")
        }
        return text
    }

    @MainActor
    private static func runReading(
        text: String,
        shell: AppShell,
        selection: SelfTestControllableSelection?,
        outputDevice: FakeAudioOutputDevice,
        verifyWith transcriber: (any SpeechTranscriber)? = nil,
        verifyLanguage: AmapoaniSpeech.SpeechLanguage? = nil
    ) async throws -> String {
        let slicesBefore = outputDevice.scheduledSlices.count
        selection?.selection = .text(text)
        shell.handle(.readAloud)
        let started = await waitUntil(timeoutSeconds: 20) {
            shell.store.state.reading?.phase == .playing
        }
        guard started else {
            throw failure("reading did not start playing: \(shell.store.state.message)")
        }
        let finished = await waitUntil(timeoutSeconds: 20) {
            shell.store.state.activity == .none
        }
        guard finished else {
            throw failure("reading did not finish: \(shell.store.state.message)")
        }
        let newSlices = Array(outputDevice.scheduledSlices.dropFirst(slicesBefore))
        guard !newSlices.isEmpty else {
            throw failure("no audio slices scheduled")
        }
        guard let transcriber else {
            return "\(newSlices.count) slices"
        }
        let sampleRate = newSlices[0].sampleRate
        var floatSamples: [Float] = []
        for slice in newSlices {
            let start = max(0, min(slice.offset, slice.samples.count))
            let end = max(start, min(start + slice.count, slice.samples.count))
            floatSamples.reserveCapacity(floatSamples.count + (end - start))
            for i in start..<end {
                floatSamples.append(Float(slice.samples[i]) / 32_767.0)
            }
        }
        let resampler = try AudioResampler(
            inputFormat: AudioFormat(sampleRate: Double(sampleRate), channels: 1),
            outputSampleRate: 16_000
        )
        let samples16k = resampler.process(floatSamples)
        let transcription = try await transcriber.transcribe(
            TranscriptionRequest(
                samples: samples16k,
                sampleRate: 16_000,
                language: verifyLanguage
            )
        )
        let heard = transcription.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let recall = wordRecall(expected: text, actual: heard)
        let percent = Int((recall * 100.0).rounded())
        guard recall >= 0.6 else {
            throw failure("audio mismatch (\(percent)%): heard \"\(heard)\"")
        }
        return "\(newSlices.count) slices, \(percent)% match: \"\(heard)\""
    }

    private static func wordRecall(expected: String, actual: String) -> Double {
        let expectedWords = normalizedWords(expected)
        guard !expectedWords.isEmpty else { return 1.0 }
        let actualSet = Set(normalizedWords(actual))
        let matched = expectedWords.filter { actualSet.contains($0) }.count
        return Double(matched) / Double(expectedWords.count)
    }

    private static func normalizedWords(_ text: String) -> [String] {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private struct FootprintSnapshot {
        let mainMB: Double
        let readingWorkerMB: Double
        let dictationWorkerMB: Double

        var totalMB: Double {
            mainMB + readingWorkerMB + dictationWorkerMB
        }
    }

    private static func measureFootprintSnapshot(pool: ManagedSpeechEnginePool) async -> FootprintSnapshot {
        let mainMB = physicalFootprintMB(pid: getpid())
        let readingPID = await pool.workerPID(for: .reading)
        let dictationPID = await pool.workerPID(for: .dictation)
        let readingMB = readingPID.map { physicalFootprintMB(pid: $0) } ?? 0
        let dictationMB = dictationPID.map { physicalFootprintMB(pid: $0) } ?? 0
        return FootprintSnapshot(
            mainMB: mainMB,
            readingWorkerMB: readingMB,
            dictationWorkerMB: dictationMB
        )
    }

    private static func physicalFootprintMB(pid: pid_t) -> Double {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer -> Int32 in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rusagePtr)
            }
        }
        guard result == 0 else { return 0 }
        return Double(usage.ri_phys_footprint) / (1024.0 * 1024.0)
    }

    @MainActor
    private static func feedAudio(_ wav: LoadedWAV, to device: FakeAudioInputDevice) async {
        let chunkSize = max(1, Int(wav.format.sampleRate) / 10)
        var offset = 0
        while offset < wav.samples.count {
            let end = min(offset + chunkSize, wav.samples.count)
            device.emit(Array(wav.samples[offset..<end]), format: wav.format)
            offset = end
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
    }

    private static func loadWAV(at url: URL) throws -> LoadedWAV {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw failure("empty or unreadable audio file: \(url.path)")
        }
        try file.read(into: buffer)
        guard let channelData = buffer.floatChannelData else {
            throw failure("audio file has no float channel data: \(url.path)")
        }
        let frames = Int(buffer.frameLength)
        let channels = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: frames)
        if channels == 1 {
            let ptr = channelData[0]
            for i in 0..<frames {
                mono[i] = ptr[i]
            }
        } else {
            let scale = 1.0 / Float(max(1, channels))
            for i in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels {
                    sum += channelData[c][i]
                }
                mono[i] = sum * scale
            }
        }
        return LoadedWAV(
            samples: mono,
            format: AudioFormat(sampleRate: format.sampleRate, channels: 1)
        )
    }

    @MainActor
    private static func waitUntil(
        timeoutSeconds: Double,
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(timeoutSeconds * 1_000))
        while !condition() && ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return condition()
    }

    private static func resolveExecutableURL() -> URL {
        if let url = Bundle.main.executableURL {
            return url.resolvingSymlinksInPath()
        }
        return URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    }

    private static func nowMs() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000
    }

    private static func elapsedMs(since start: UInt64) -> Int {
        Int(nowMs() - start)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(
            domain: "RealModelSelfTest",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    private static func emitReport(
        ok: Bool,
        reason: String?,
        bundleIdentifier: String,
        executable: String,
        durationMs: Int,
        steps: [RealModelSelfTestStep]
    ) {
        let report = RealModelSelfTestReport(
            ok: ok,
            reason: reason,
            bundleIdentifier: bundleIdentifier,
            executable: executable,
            durationMs: durationMs,
            steps: steps
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(report),
           let line = String(data: data, encoding: .utf8) {
            print(line)
        } else {
            print("{\"ok\":false,\"reason\":\"failed to encode real-model self-test report\"}")
        }
        fflush(stdout)
    }
}
