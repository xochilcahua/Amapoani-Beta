import Foundation
import Synchronization
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop

private final class DeliveryRace: Sendable {
    private let claimed = Mutex(false)

    func claim() -> Bool {
        claimed.withLock { value in
            if value { return false }
            value = true
            return true
        }
    }
}

private final class DeliveryCommit: Sendable {
    private let committed = Mutex(false)

    func mark() {
        committed.withLock { $0 = true }
    }

    var isCommitted: Bool {
        committed.withLock { $0 }
    }
}

enum DictationDiagnostic: Equatable, Sendable {
    case previewSettled(range: Range<Int>, text: String)
    case segmentCut(range: Range<Int>)
    case segmentRetried(range: Range<Int>)
    case foreignTextRepaired(original: String, repaired: String)
}

@MainActor
private final class DictationSession {
    enum Phase {
        case preparing
        case recording
        case paused
        case finishing
        case timeLimitFinishing
        case awaitingDelivery
        case delivering
        case failed
        case ended
    }

    let taskID: SpeechTaskID
    let expanded: Bool
    let staysInDraft: Bool
    let generation: UInt64
    let language: AmapoaniCore.SpeechLanguage
    let timeLimitNotifier: DictationTimeLimitNotifier?
    var phase: Phase = .preparing
    var capturedDestination: Destination?
    var resolvedDestination: DictationDestination = .none
    var analyzer = DictationSegmentAnalyzer()
    var activeSegmentStart = 0
    var committedFrame = 0
    var pendingSegmentRanges: [Range<Int>] = []
    var segmentWorker: Task<Void, Never>?
    var segmentWorkerRunning = false
    var previewTask: Task<Void, Never>?
    var previewInFlight = false
    var previewToken: UInt64 = 0
    var lastPreviewRequestedFrame = 0
    var lastPreviewText = ""
    var tickTask: Task<Void, Never>?
    var finalTask: Task<Void, Never>?
    var deliveryTask: Task<Void, Never>?
    var prepTask: Task<Void, Never>?
    var destinationTask: Task<Void, Never>?
    var destinationAnswer: DestinationCapture?
    var destinationTimedOut = false
    var audioEpoch: UInt64 = 0
    var captureStarted = false
    var retainedEnd: Int?
    var pauseBeforeStart = false
    var lastElapsedMilliseconds: UInt64 = 0
    var timeLimitTriggered = false
    var hasCommittedText = false
    var hasSpeechText = false

    init(
        taskID: SpeechTaskID,
        expanded: Bool,
        staysInDraft: Bool,
        generation: UInt64,
        language: AmapoaniCore.SpeechLanguage,
        timeLimitNotifier: DictationTimeLimitNotifier? = nil
    ) {
        self.taskID = taskID
        self.expanded = expanded
        self.staysInDraft = staysInDraft
        self.generation = generation
        self.language = language
        self.timeLimitNotifier = timeLimitNotifier
    }
}

@MainActor
public final class DictationCoordinator: DictationCoordinating {
    public var onEvent: ((DictationCoordinatorEvent) -> Void)?
    var onDiagnostic: ((DictationDiagnostic) -> Void)?
    var isLiveWorkInFlight: Bool {
        guard let session = active else { return false }
        return session.previewInFlight
            || session.segmentWorkerRunning
            || !session.pendingSegmentRanges.isEmpty
    }
    private let transcriber: any SpeechTranscriber
    private let capture: any DictationCapturing
    private let deliverer: any Delivering
    private let clock: any DictationClock
    private let languageProvider: @MainActor () -> AmapoaniCore.SpeechLanguage
    private let microphonePermission: @MainActor () async -> Bool
    private let timeLimitSound: (any DictationSoundPlaying)?
    private let deliveryTimeoutSeconds: Double
    private var active: DictationSession?
    private var nextGeneration: UInt64 = 0
    private let tickMilliseconds: UInt64 = 50
    private let previewMinimumFrames = 5_600
    private let previewStepFrames = 4_800
    private let maximumRepairGain: Float = 1_000
    private let sampleRate = 16_000

    public init(
        transcriber: any SpeechTranscriber,
        capture: any DictationCapturing,
        deliverer: any Delivering,
        clock: any DictationClock = SystemDictationClock(),
        language: @escaping @MainActor () -> AmapoaniCore.SpeechLanguage = { .automatic },
        microphonePermission: @escaping @MainActor () async -> Bool = {
            await DictationMicrophonePermission.request()
        },
        timeLimitSound: (any DictationSoundPlaying)? = nil,
        deliveryTimeoutSeconds: Double = 15
    ) {
        self.transcriber = transcriber
        self.capture = capture
        self.deliverer = deliverer
        self.clock = clock
        self.languageProvider = language
        self.microphonePermission = microphonePermission
        self.timeLimitSound = timeLimitSound
        self.deliveryTimeoutSeconds = deliveryTimeoutSeconds
    }

    public func start(_ start: DictationStart) {
        if let existing = active {
            if existing.phase == .awaitingDelivery, existing.deliveryTask == nil {
                active = nil
            } else {
                return
            }
        }
        nextGeneration &+= 1
        let session = DictationSession(
            taskID: start.taskID,
            expanded: start.expanded,
            staysInDraft: start.staysInDraft,
            generation: nextGeneration,
            language: languageProvider(),
            timeLimitNotifier: timeLimitSound.map { DictationTimeLimitNotifier(sound: $0) }
        )
        active = session
        let deliverer = self.deliverer
        session.destinationTask = Task { @MainActor [weak self, weak session] in
            let answer = await deliverer.captureDestination()
            guard let self, let session else { return }
            self.destinationArrived(session, answer)
        }
        session.prepTask = Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            await self.prepareAndStart(session)
        }
    }

    public func pause(taskID: SpeechTaskID) {
        guard let session = active, session.taskID == taskID else { return }
        switch session.phase {
        case .recording:
            session.phase = .paused
            session.tickTask?.cancel()
            session.tickTask = nil
            if session.captureStarted {
                capture.pause()
            }
            updateElapsed(session)
            maybeStartPreview(session, force: true)
        case .preparing:
            session.pauseBeforeStart = true
        default:
            break
        }
    }

    public func resume(taskID: SpeechTaskID) {
        guard let session = active, session.taskID == taskID else { return }
        switch session.phase {
        case .paused:
            do {
                try capture.resume()
                session.phase = .recording
                startTicker(session)
            } catch {
                handleFatalRecordingIssue(
                    session,
                    message: Self.message(for: error),
                    recordingKept: capture.frameCount > session.committedFrame)
            }
        case .preparing:
            session.pauseBeforeStart = false
        default:
            break
        }
    }

    public var isAwaitingStart: Bool {
        active?.phase == .preparing
    }

    public func finish(taskID: SpeechTaskID) {
        guard let session = active, session.taskID == taskID else { return }
        switch session.phase {
        case .preparing:
            endWithoutKeeping(session, message: "No speech detected.")
        case .recording, .paused:
            beginFinishing(session)
        case .timeLimitFinishing:
            session.finalTask?.cancel()
            session.finalTask = nil
            session.audioEpoch &+= 1
            session.phase = .finishing
            let end = capture.frameCount
            session.retainedEnd = end
            let epoch = session.audioEpoch
            session.finalTask = Task { @MainActor [weak self, weak session] in
                guard let self, let session else { return }
                await self.runFinalTranscription(session, end: end, epoch: epoch, timeLimit: false)
            }
        default:
            break
        }
    }

    public func cancel(taskID: SpeechTaskID) {
        guard let session = active, session.taskID == taskID else { return }
        session.phase = .ended
        session.audioEpoch &+= 1
        cancelTaskHandles(session)
        releaseCapture(session)
        _ = session.timeLimitNotifier?.recordingEnded(.cancel, captureStopped: true)
        active = nil
    }

    public func retry(taskID: SpeechTaskID) {
        guard let session = active, session.taskID == taskID, session.phase == .failed else {
            return
        }
        session.phase = .finishing
        let end = session.retainedEnd ?? capture.frameCount
        session.retainedEnd = end
        session.audioEpoch &+= 1
        let epoch = session.audioEpoch
        session.finalTask = Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            await self.runFinalTranscription(session, end: end, epoch: epoch, timeLimit: false)
        }
    }

    public func discard(taskID: SpeechTaskID) {
        guard let session = active, session.taskID == taskID, session.phase == .failed else {
            return
        }
        session.phase = .ended
        session.audioEpoch &+= 1
        cancelTaskHandles(session)
        releaseCapture(session)
        active = nil
    }

    public func deliver(taskID: SpeechTaskID, text: String) {
        guard let session = active, session.taskID == taskID else { return }
        guard session.phase == .awaitingDelivery, session.deliveryTask == nil else { return }
        guard let destination = session.capturedDestination else {
            session.phase = .ended
            active = nil
            emit(.deliveryCompleted(
                taskID: session.taskID,
                outcome: .failed(message: "Original field changed. You can insert into Draft.")))
            return
        }
        session.phase = .delivering
        session.deliveryTask = Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            await self.runDelivery(session, destination: destination, text: text)
        }
    }

    private func prepareAndStart(_ session: DictationSession) async {
        guard active === session, session.phase == .preparing, !Task.isCancelled else { return }
        let allowed = await microphonePermission()
        guard active === session, session.phase == .preparing, !Task.isCancelled else { return }
        guard allowed else {
            AppLog.microphone.error("microphone permission refused")
            endWithoutKeeping(session, message: "Allow microphone access in System Settings.")
            return
        }
        emit(.microphoneAnswered(taskID: session.taskID))
        capture.onFramesLost = nil
        capture.onTimeLimitReached = nil
        capture.onStateChange = nil
        installCaptureCallbacks(session)
        do {
            try capture.resume()
        } catch {
            AppLog.microphone.error("recording failed to start")
            endWithoutKeeping(session, message: Self.message(for: error))
            return
        }
        AppLog.microphone.notice("recording started")
        session.captureStarted = true
        if session.pauseBeforeStart {
            session.phase = .paused
            capture.pause()
            updateElapsed(session)
        } else {
            session.phase = .recording
        }
        startTicker(session)
        emit(.recordingStarted(taskID: session.taskID))
    }

    private func destinationArrived(_ session: DictationSession, _ answer: DestinationCapture) {
        guard active === session, session.phase != .ended else { return }
        guard session.destinationAnswer == nil, !session.destinationTimedOut else { return }
        session.destinationAnswer = answer
        session.destinationTask = nil
        let destination = resolvedDestination(for: answer, session: session)
        session.resolvedDestination = destination
        emit(.destinationResolved(taskID: session.taskID, destination: destination))
    }

    private func waitForDestinationAnswer(_ session: DictationSession) async {
        guard session.destinationAnswer == nil, !session.destinationTimedOut else { return }
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while session.destinationAnswer == nil,
              ContinuousClock.now < deadline,
              active === session,
              !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        guard session.destinationAnswer == nil else { return }
        session.destinationTimedOut = true
        session.destinationTask?.cancel()
        session.destinationTask = nil
        session.resolvedDestination = .draft
        emit(.destinationResolved(taskID: session.taskID, destination: .draft))
    }

    private func resolvedDestination(
        for captureResult: DestinationCapture,
        session: DictationSession
    ) -> DictationDestination {
        switch captureResult {
        case .destination(let destination):
            guard !session.staysInDraft else { return .draft }
            session.capturedDestination = destination
            let name = destination.application.localizedName ?? "original app"
            return .verified(label: "Into " + name)
        case .none:
            return .draft
        case .unavailable, .permissionMissing, .protectedField, .secureInput:
            return .unavailable
        }
    }

    private func installCaptureCallbacks(_ session: DictationSession) {
        let taskID = session.taskID
        let generation = session.generation
        capture.onFramesLost = { [weak self] count in
            Task { @MainActor [weak self] in
                self?.framesLost(count, taskID: taskID, generation: generation)
            }
        }
        capture.onTimeLimitReached = { [weak self] in
            Task { @MainActor [weak self] in
                self?.timeLimitReached(taskID: taskID, generation: generation)
            }
        }
        capture.onStateChange = { [weak self] state in
            Task { @MainActor [weak self] in
                self?.captureStateChanged(state, taskID: taskID, generation: generation)
            }
        }
    }

    private func startTicker(_ session: DictationSession) {
        guard session.tickTask == nil else { return }
        let taskID = session.taskID
        let generation = session.generation
        session.tickTask = Task { @MainActor [weak self, weak session] in
            while !Task.isCancelled {
                guard let self, let session else { return }
                guard self.active === session,
                      session.taskID == taskID,
                      session.generation == generation else { return }
                await self.clock.sleep(milliseconds: self.tickMilliseconds)
                if Task.isCancelled { return }
                guard self.active === session,
                      session.taskID == taskID,
                      session.generation == generation else { return }
                self.tick(session)
            }
        }
    }

    private func tick(_ session: DictationSession) {
        guard session.phase == .recording else { return }
        updateElapsed(session)
        processRecordingAudio(session)
        maybeStartPreview(session, force: false)
    }

    private func updateElapsed(_ session: DictationSession) {
        let frames = capture.frameCount
        let milliseconds = UInt64(max(0, frames)) * 1_000 / UInt64(sampleRate)
        guard milliseconds != session.lastElapsedMilliseconds else { return }
        session.lastElapsedMilliseconds = milliseconds
        emit(.elapsed(taskID: session.taskID, milliseconds: milliseconds))
    }

    private func processRecordingAudio(_ session: DictationSession) {
        let available = capture.frameCount
        while active === session, session.phase == .recording {
            let cut = session.analyzer.cut(available: available) { range in
                capture.samples(in: range)
            }
            guard let cut else { break }
            let segmentStart = session.activeSegmentStart
            guard cut > segmentStart, cut <= available else { break }
            session.activeSegmentStart = cut
            session.analyzer.reset(segmentStart: cut)
            cancelPreview(session)
            session.lastPreviewRequestedFrame = cut
            session.lastPreviewText = ""
            session.pendingSegmentRanges.append(segmentStart..<cut)
            onDiagnostic?(.segmentCut(range: segmentStart..<cut))
            startSegmentWorker(session)
        }
    }

    private func startSegmentWorker(_ session: DictationSession) {
        guard !session.segmentWorkerRunning, !session.pendingSegmentRanges.isEmpty else { return }
        guard session.phase == .recording || session.phase == .paused else { return }
        session.segmentWorkerRunning = true
        let epoch = session.audioEpoch
        session.segmentWorker = Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            await self.runSegmentWorker(session, epoch: epoch)
        }
    }

    private func runSegmentWorker(_ session: DictationSession, epoch: UInt64) async {
        defer {
            session.segmentWorkerRunning = false
            session.segmentWorker = nil
            if active === session,
               session.audioEpoch == epoch,
               session.phase == .recording || session.phase == .paused {
                if !session.pendingSegmentRanges.isEmpty {
                    startSegmentWorker(session)
                } else {
                    maybeStartPreview(session, force: false)
                }
            }
        }
        while active === session,
              session.audioEpoch == epoch,
              !Task.isCancelled,
              !session.pendingSegmentRanges.isEmpty {
            guard session.phase == .recording || session.phase == .paused else { return }
            let range = session.pendingSegmentRanges.removeFirst()
            let samples = capture.samples(in: range)
            guard !samples.isEmpty else {
                session.committedFrame = max(session.committedFrame, range.upperBound)
                continue
            }
            guard samples.contains(where: { $0 != 0 }) else {
                session.committedFrame = max(session.committedFrame, range.upperBound)
                continue
            }
            var retried = false
            let prepared = QuietAudioGain.prepare(samples)
            while true {
                let request = TranscriptionRequest(
                    samples: prepared,
                    sampleRate: sampleRate,
                    language: transcriptionLanguage(session.language))
                do {
                    let result = try await transcriber.transcribe(request)
                    guard active === session,
                          session.audioEpoch == epoch,
                          !Task.isCancelled else { return }
                    guard session.phase == .recording || session.phase == .paused else { return }
                    var text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    text = await repairedText(
                        text,
                        samples: prepared,
                        language: session.language,
                        session: session,
                        epoch: epoch)
                    guard active === session,
                          session.audioEpoch == epoch,
                          !Task.isCancelled else { return }
                    guard session.phase == .recording || session.phase == .paused else { return }
                    session.committedFrame = max(session.committedFrame, range.upperBound)
                    if !text.isEmpty {
                        session.hasCommittedText = true
                        session.hasSpeechText = true
                        emit(.segment(taskID: session.taskID, text: text))
                    }
                    break
                } catch is CancellationError {
                    return
                } catch {
                    guard active === session,
                          session.audioEpoch == epoch,
                          !Task.isCancelled else { return }
                    guard session.phase == .recording || session.phase == .paused else { return }
                    guard !retried else {
                        handleEngineFailureWhileRecording(session, error: error)
                        return
                    }
                    retried = true
                    onDiagnostic?(.segmentRetried(range: range))
                }
            }
        }
    }

    private func cancelPreview(_ session: DictationSession) {
        session.previewToken &+= 1
        session.previewInFlight = false
        session.previewTask?.cancel()
        session.previewTask = nil
    }

    private func maybeStartPreview(_ session: DictationSession, force: Bool) {
        guard session.expanded, !session.previewInFlight else { return }
        guard !session.segmentWorkerRunning, session.pendingSegmentRanges.isEmpty else { return }
        guard session.phase == .recording || session.phase == .paused else { return }
        let available = capture.frameCount
        let start = session.activeSegmentStart
        let length = available - start
        guard length >= previewMinimumFrames else { return }
        let sinceLast = available - session.lastPreviewRequestedFrame
        guard sinceLast >= previewStepFrames || (force && sinceLast > 0) else { return }
        let samples = capture.samples(in: start..<available)
        guard !samples.isEmpty else { return }
        session.lastPreviewRequestedFrame = available
        guard samples.contains(where: { $0 != 0 }) else {
            if !session.lastPreviewText.isEmpty {
                session.lastPreviewText = ""
                emit(.preview(taskID: session.taskID, text: ""))
            }
            return
        }
        session.previewInFlight = true
        session.previewToken &+= 1
        let token = session.previewToken
        let language = session.language
        let previewRange = start..<available
        session.previewTask = Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            let request = TranscriptionRequest(
                samples: QuietAudioGain.prepare(samples),
                sampleRate: self.sampleRate,
                language: self.transcriptionLanguage(language))
            do {
                let result = try await self.transcriber.transcribe(request)
                guard self.active === session,
                      session.previewToken == token,
                      !Task.isCancelled else { return }
                guard session.phase == .recording || session.phase == .paused else { return }
                session.previewInFlight = false
                session.previewTask = nil
                let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                self.onDiagnostic?(.previewSettled(range: previewRange, text: text))
                if text != session.lastPreviewText {
                    session.lastPreviewText = text
                    self.emit(.preview(taskID: session.taskID, text: text))
                }
                guard self.active === session else { return }
                if session.phase == .recording || session.phase == .paused {
                    self.maybeStartPreview(session, force: false)
                }
            } catch is CancellationError {
                guard self.active === session, session.previewToken == token else { return }
                session.previewInFlight = false
                session.previewTask = nil
            } catch {
                guard self.active === session,
                      session.previewToken == token else { return }
                guard session.phase == .recording || session.phase == .paused else { return }
                session.previewInFlight = false
                session.previewTask = nil
            }
        }
    }

    private func beginFinishing(_ session: DictationSession) {
        guard session.phase == .recording || session.phase == .paused else { return }
        session.phase = .finishing
        session.tickTask?.cancel()
        session.tickTask = nil
        cancelPreview(session)
        session.audioEpoch &+= 1
        session.segmentWorker?.cancel()
        session.segmentWorkerRunning = false
        session.segmentWorker = nil
        session.pendingSegmentRanges.removeAll()
        if session.captureStarted {
            capture.pause()
        }
        updateElapsed(session)
        let end = capture.frameCount
        session.retainedEnd = end
        let epoch = session.audioEpoch
        session.finalTask = Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            await self.runFinalTranscription(session, end: end, epoch: epoch, timeLimit: false)
        }
    }

    private func runFinalTranscription(
        _ session: DictationSession,
        end: Int,
        epoch: UInt64,
        timeLimit: Bool
    ) async {
        let range = session.committedFrame..<max(session.committedFrame, end)
        let samples = range.isEmpty ? [] : capture.samples(in: range)
        var trimmed = ""
        let hasSpeech: Bool
        if end < 4_800, !session.hasCommittedText {
            hasSpeech = false
        } else {
            hasSpeech = samples.contains { $0 != 0 }
        }
        let shouldTranscribe = hasSpeech
        if shouldTranscribe {
            let prepared = QuietAudioGain.prepare(samples)
            let request = TranscriptionRequest(
                samples: prepared,
                sampleRate: sampleRate,
                language: transcriptionLanguage(session.language))
            do {
                let result = try await transcriber.transcribe(request)
                guard active === session,
                      session.audioEpoch == epoch,
                      !Task.isCancelled else { return }
                trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                trimmed = await repairedText(
                    trimmed,
                    samples: prepared,
                    language: session.language,
                    session: session,
                    epoch: epoch)
            } catch is CancellationError {
                return
            } catch {
                guard active === session,
                      session.audioEpoch == epoch,
                      !Task.isCancelled else { return }
                handleFinalFailure(session, error: error, end: end)
                return
            }
        }
        guard active === session,
              session.audioEpoch == epoch,
              !Task.isCancelled else { return }
        await waitForDestinationAnswer(session)
        guard active === session,
              session.audioEpoch == epoch,
              !Task.isCancelled else { return }
        if !trimmed.isEmpty {
            session.hasSpeechText = true
        }
        let expectsDelivery = !session.staysInDraft
            && session.resolvedDestination.isVerified
            && session.capturedDestination != nil
        if timeLimit, !expectsDelivery || !session.hasSpeechText {
            if !trimmed.isEmpty {
                session.hasCommittedText = true
                session.hasSpeechText = true
                session.committedFrame = max(session.committedFrame, end)
                emit(.segment(taskID: session.taskID, text: trimmed))
            }
            releaseCapture(session)
            let soundMessage = session.timeLimitNotifier?.recordingEnded(.timeLimit, captureStopped: true)
            let message: String
            if let soundMessage {
                message = soundMessage
            } else {
                message = session.hasSpeechText
                    ? "Time limit reached. Finish to keep the transcript."
                    : "No speech detected."
            }
            endWithoutKeeping(session, message: message)
            return
        }
        guard session.hasSpeechText else {
            releaseCapture(session)
            _ = session.timeLimitNotifier?.recordingEnded(.stop, captureStopped: true)
            endWithoutKeeping(session, message: "No speech detected.")
            return
        }
        session.finalTask = nil
        releaseCapture(session)
        _ = session.timeLimitNotifier?.recordingEnded(timeLimit ? .timeLimit : .stop, captureStopped: true)
        session.phase = expectsDelivery ? .awaitingDelivery : .ended
        emit(.dictationFinished(taskID: session.taskID, remainingText: trimmed))
        if expectsDelivery {
            if active === session,
               session.phase == .awaitingDelivery,
               session.deliveryTask == nil {
                scheduleAwaitingDeliveryCleanup(session)
            }
        } else if active === session {
            active = nil
        }
    }

    private func scheduleAwaitingDeliveryCleanup(_ session: DictationSession) {
        Task { @MainActor [weak self, weak session] in
            await Task.yield()
            guard let self, let session else { return }
            guard self.active === session,
                  session.phase == .awaitingDelivery,
                  session.deliveryTask == nil else { return }
            self.active = nil
        }
    }

    private func handleFinalFailure(
        _ session: DictationSession,
        error: Error,
        end: Int
    ) {
        guard active === session else { return }
        session.phase = .failed
        session.retainedEnd = end
        session.finalTask = nil
        emit(.failed(
            taskID: session.taskID,
            message: Self.message(for: error),
            recordingKept: true))
    }

    private func handleEngineFailureWhileRecording(
        _ session: DictationSession,
        error: Error
    ) {
        session.audioEpoch &+= 1
        session.tickTask?.cancel()
        session.tickTask = nil
        cancelPreview(session)
        session.segmentWorker?.cancel()
        session.segmentWorkerRunning = false
        session.segmentWorker = nil
        session.pendingSegmentRanges.removeAll()
        if session.captureStarted {
            capture.pause()
        }
        updateElapsed(session)
        let end = capture.frameCount
        session.retainedEnd = end
        session.phase = .failed
        emit(.failed(
            taskID: session.taskID,
            message: Self.message(for: error),
            recordingKept: true))
    }

    private func handleFatalRecordingIssue(
        _ session: DictationSession,
        message: String,
        recordingKept: Bool
    ) {
        guard active === session else { return }
        guard session.phase == .recording || session.phase == .paused else { return }
        if !recordingKept {
            endWithoutKeeping(session, message: message)
            return
        }
        session.audioEpoch &+= 1
        session.tickTask?.cancel()
        session.tickTask = nil
        cancelPreview(session)
        session.segmentWorker?.cancel()
        session.segmentWorkerRunning = false
        session.segmentWorker = nil
        session.pendingSegmentRanges.removeAll()
        if session.captureStarted {
            capture.pause()
        }
        let end = capture.frameCount
        session.retainedEnd = end
        session.phase = .failed
        emit(.failed(taskID: session.taskID, message: message, recordingKept: true))
    }

    private func framesLost(_ count: Int, taskID: SpeechTaskID, generation: UInt64) {
        guard count > 0,
              let session = active,
              session.taskID == taskID,
              session.generation == generation else { return }
        guard session.phase == .recording || session.phase == .paused else { return }
        handleFatalRecordingIssue(
            session,
            message: "Some audio was lost. Your recording is still here.",
            recordingKept: capture.frameCount > session.committedFrame)
    }

    private func timeLimitReached(taskID: SpeechTaskID, generation: UInt64) {
        guard let session = active,
              session.taskID == taskID,
              session.generation == generation else { return }
        guard session.phase == .recording || session.phase == .paused else { return }
        guard !session.timeLimitTriggered else { return }
        session.timeLimitTriggered = true
        session.phase = .timeLimitFinishing
        session.tickTask?.cancel()
        session.tickTask = nil
        cancelPreview(session)
        session.audioEpoch &+= 1
        session.segmentWorker?.cancel()
        session.segmentWorkerRunning = false
        session.segmentWorker = nil
        session.pendingSegmentRanges.removeAll()
        if session.captureStarted {
            capture.pause()
        }
        updateElapsed(session)
        let end = capture.frameCount
        session.retainedEnd = end
        let epoch = session.audioEpoch
        session.finalTask = Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            await self.runFinalTranscription(session, end: end, epoch: epoch, timeLimit: true)
        }
    }

    private func captureStateChanged(
        _ state: AudioCaptureState,
        taskID: SpeechTaskID,
        generation: UInt64
    ) {
        guard state == .inputUnavailable,
              let session = active,
              session.taskID == taskID,
              session.generation == generation else { return }
        guard session.phase == .recording || session.phase == .paused else { return }
        handleFatalRecordingIssue(
            session,
            message: "No microphone is available.",
            recordingKept: capture.frameCount > session.committedFrame)
    }

    private func runDelivery(
        _ session: DictationSession,
        destination: Destination,
        text: String
    ) async {
        let deliverer = self.deliverer
        let check = await deliveryStep(
            { await deliverer.checkDestination(destination) },
            fallback: .unavailable)
        guard active === session,
              session.phase == .delivering,
              !Task.isCancelled else { return }
        if check != .verified {
            completeDelivery(session, outcome: Self.outcome(for: check))
            return
        }
        let result = await deliverySendStep(deliverer, destination: destination, text: text)
        guard active === session,
              session.phase == .delivering,
              !Task.isCancelled else { return }
        completeDelivery(session, outcome: Self.outcome(for: result))
    }

    private func deliverySendStep(
        _ deliverer: any Delivering,
        destination: Destination,
        text: String
    ) async -> DeliveryResult {
        let race = DeliveryRace()
        let commit = DeliveryCommit()
        let nanoseconds = UInt64(max(0, deliveryTimeoutSeconds) * 1_000_000_000)
        return await withCheckedContinuation {
            (continuation: CheckedContinuation<DeliveryResult, Never>) in
            let work = Task { @MainActor in
                let value = await deliverer.deliver(text, to: destination) {
                    commit.mark()
                }
                if race.claim() {
                    continuation.resume(returning: value)
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: nanoseconds)
                if commit.isCommitted {
                    let grace = UInt64(DesktopTimeouts.confirmation * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: grace)
                }
                if race.claim() {
                    work.cancel()
                    continuation.resume(returning: .failed(.cancelled))
                }
            }
        }
    }

    private func deliveryStep<T: Sendable>(
        _ operation: @escaping @MainActor () async -> T,
        fallback: T
    ) async -> T {
        let race = DeliveryRace()
        let nanoseconds = UInt64(max(0, deliveryTimeoutSeconds) * 1_000_000_000)
        return await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            let work = Task { @MainActor in
                let value = await operation()
                if race.claim() {
                    continuation.resume(returning: value)
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: nanoseconds)
                if race.claim() {
                    work.cancel()
                    continuation.resume(returning: fallback)
                }
            }
        }
    }

    private func completeDelivery(_ session: DictationSession, outcome: DeliveryOutcome) {
        guard active === session else { return }
        session.deliveryTask = nil
        session.phase = .ended
        active = nil
        emit(.deliveryCompleted(taskID: session.taskID, outcome: outcome))
    }

    private func endWithoutKeeping(_ session: DictationSession, message: String) {
        guard active === session else { return }
        session.phase = .ended
        session.audioEpoch &+= 1
        session.prepTask?.cancel()
        session.tickTask?.cancel()
        session.tickTask = nil
        cancelPreview(session)
        session.segmentWorker?.cancel()
        session.segmentWorkerRunning = false
        session.segmentWorker = nil
        session.pendingSegmentRanges.removeAll()
        session.finalTask = nil
        session.destinationTask?.cancel()
        session.destinationTask = nil
        releaseCapture(session)
        active = nil
        emit(.failed(taskID: session.taskID, message: message, recordingKept: false))
    }

    private func cancelTaskHandles(_ session: DictationSession) {
        session.prepTask?.cancel()
        session.tickTask?.cancel()
        session.tickTask = nil
        cancelPreview(session)
        session.segmentWorker?.cancel()
        session.segmentWorkerRunning = false
        session.segmentWorker = nil
        session.finalTask?.cancel()
        session.finalTask = nil
        session.deliveryTask?.cancel()
        session.deliveryTask = nil
        session.destinationTask?.cancel()
        session.destinationTask = nil
        session.pendingSegmentRanges.removeAll()
    }

    private func releaseCapture(_ session: DictationSession) {
        capture.onFramesLost = nil
        capture.onTimeLimitReached = nil
        capture.onStateChange = nil
        capture.reset()
        session.captureStarted = false
    }

    private func amplifiedSamples(_ samples: [Float]) -> [Float] {
        var peak: Float = 0
        for sample in samples {
            let magnitude = abs(sample)
            if magnitude > peak { peak = magnitude }
        }
        guard peak > 0, peak < 0.5 else { return [] }
        let gain = min(0.5 / peak, maximumRepairGain)
        guard gain > 1 else { return [] }
        return samples.map { $0 * gain }
    }

    private func repairedText(
        _ text: String,
        samples: [Float],
        language: AmapoaniCore.SpeechLanguage,
        session: DictationSession,
        epoch: UInt64
    ) async -> String {
        guard ForeignLanguageGuard.isForeign(text) else { return text }
        let amplified = amplifiedSamples(samples)
        guard !amplified.isEmpty else { return text }
        let request = TranscriptionRequest(
            samples: amplified,
            sampleRate: sampleRate,
            language: transcriptionLanguage(language))
        do {
            let result = try await transcriber.transcribe(request)
            guard active === session,
                  session.audioEpoch == epoch,
                  !Task.isCancelled else { return text }
            let second = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !second.isEmpty, !ForeignLanguageGuard.isForeign(second) else { return text }
            onDiagnostic?(.foreignTextRepaired(original: text, repaired: second))
            return second
        } catch {
            return text
        }
    }

    private func transcriptionLanguage(
        _ language: AmapoaniCore.SpeechLanguage
    ) -> AmapoaniSpeech.SpeechLanguage? {
        switch language {
        case .automatic:
            return nil
        case .english:
            return .english
        case .spanish:
            return .spanish
        }
    }
    private func emit(_ event: DictationCoordinatorEvent) {
        onEvent?(event)
    }

    private static func outcome(for check: DestinationCheck) -> DeliveryOutcome {
        switch check {
        case .verified:
            return .confirmed
        case .focusChanged, .destinationChanged, .none, .unavailable:
            return .failed(message: "Original field changed. You can insert into Draft.")
        case .permissionMissing:
            return .failed(message: "Allow Amapoani in Privacy & Security to insert text.")
        case .protectedField, .secureInput:
            return .failed(message: "Amapoani can’t insert text into a protected field.")
        }
    }

    private static func outcome(for result: DeliveryResult) -> DeliveryOutcome {
        switch result {
        case .delivered:
            return .confirmed
        case .unverified:
            return .failed(message: "Couldn’t confirm insertion. The transcript is still here.")
        case .failed(let failure):
            switch failure {
            case .focusChanged, .destinationChanged, .unavailable:
                return .failed(message: "Original field changed. You can insert into Draft.")
            case .permissionMissing:
                return .failed(message: "Allow Amapoani in Privacy & Security to insert text.")
            case .protectedField, .secureInput:
                return .failed(message: "Amapoani can’t insert text into a protected field.")
            case .clipboardProtected:
                return .failed(message: "Delivery stopped because the clipboard is protected.")
            case .clipboardSnapshotFailed:
                return .failed(message: "Delivery stopped because Amapoani couldn’t save the clipboard.")
            case .clipboardUnavailable:
                return .failed(message: "Allow Amapoani to read the clipboard in Settings → Access.")
            case .cancelled:
                return .failed(message: "Delivery was cancelled.")
            }
        }
    }

    private static func message(for error: Error) -> String {
        if let speech = error as? SpeechError, let description = speech.errorDescription, !description.isEmpty {
            return description
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription, !description.isEmpty {
            return description
        }
        return "Couldn’t finish dictation. Press Retry to try again."
    }
}
