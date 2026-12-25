import Darwin
import Foundation

public struct SpeechWorkerTimeouts: Equatable, Sendable {
    public var startupSeconds: Double
    public var transcriptionBaseSeconds: Double
    public var transcriptionAudioMultiplier: Double
    public var readingSegmentSeconds: Double

    public static let `default` = SpeechWorkerTimeouts(
        startupSeconds: 180.0,
        transcriptionBaseSeconds: 60.0,
        transcriptionAudioMultiplier: 2.0,
        readingSegmentSeconds: 60.0
    )

    public init(
        startupSeconds: Double = 180.0,
        transcriptionBaseSeconds: Double = 60.0,
        transcriptionAudioMultiplier: Double = 2.0,
        readingSegmentSeconds: Double = 60.0
    ) {
        self.startupSeconds = startupSeconds
        self.transcriptionBaseSeconds = transcriptionBaseSeconds
        self.transcriptionAudioMultiplier = transcriptionAudioMultiplier
        self.readingSegmentSeconds = readingSegmentSeconds
    }

    public func transcriptionTimeoutSeconds(sampleCount: Int, sampleRate: Int) -> Double {
        let audioSeconds = sampleRate > 0 ? Double(sampleCount) / Double(sampleRate) : 0
        return max(0, transcriptionBaseSeconds + transcriptionAudioMultiplier * audioSeconds)
    }
}

actor SpeechRequestToken {
    private var requestID: UInt64?
    private var cancelled = false

    func set(_ requestID: UInt64) -> Bool {
        self.requestID = requestID
        return cancelled
    }

    func cancel() -> UInt64? {
        cancelled = true
        return requestID
    }
}

actor SpeechEnginePoolCore {
    private struct WorkerInstance {
        let generation: UInt64
        let process: Process
        let writer: SpeechWorkerPipeWriter
        let output: FileHandle
        let pid: pid_t
        var readerDone: WorkerLatch?
    }

    private struct Role {
        let launch: SpeechWorkerLaunch
        var status: SpeechEngineStatus = .unloaded
        var failure: SpeechError?
        var circuitOpen = false
        var crashTimes: [UInt64] = []
        var instance: WorkerInstance?
        var nextGeneration: UInt64 = 0
        var startupID: UInt64?
        var nextStartupID: UInt64 = 0
        var startupTask: Task<Void, Never>?
        var startupTimeoutTask: Task<Void, Never>?
        var statusWaiters: [UInt64: CheckedContinuation<Void, Error>] = [:]
        var activeSynth: [UInt64: SpeechWorkerSynthesisChannel] = [:]
        var synthTimeouts: [UInt64: Task<Void, Never>] = [:]
        var activeTranscribe: [UInt64: CheckedContinuation<TranscriptionResult, Error>] = [:]
        var transcribeTimeouts: [UInt64: Task<Void, Never>] = [:]
        var cancelledTranscribe: Set<UInt64> = []
        var nextRequestID: UInt64 = 0
    }

    private let clock: any MonotonicClock
    private let crashWindowMilliseconds: UInt64
    private let maximumCrashes: Int
    private let timeouts: SpeechWorkerTimeouts
    private var roles: [SpeechWorkerRole: Role]
    private var nextWaiterID: UInt64 = 0

    init(
        reading: SpeechWorkerLaunch,
        dictation: SpeechWorkerLaunch,
        clock: any MonotonicClock,
        crashWindowMilliseconds: UInt64,
        maximumCrashes: Int,
        timeouts: SpeechWorkerTimeouts = .default
    ) {
        self.clock = clock
        self.crashWindowMilliseconds = crashWindowMilliseconds
        self.maximumCrashes = maximumCrashes
        self.timeouts = timeouts
        self.roles = [
            .reading: Role(launch: reading),
            .dictation: Role(launch: dictation),
        ]
    }

    func prepare(_ role: SpeechWorkerRole) async throws {
        while true {
            try Task.checkCancellation()
            guard let state = roles[role] else {
                throw SpeechError.engineFailure("Unknown speech worker role")
            }
            switch state.status {
            case .ready:
                if state.instance != nil { return }
                roles[role]?.status = .unloaded
            case .loading:
                try await waitForLoadingChange(role)
            case .unloaded:
                ensureStartupRunning(role)
                try await waitForLoadingChange(role)
            case .failed:
                if state.circuitOpen {
                    throw state.failure ?? SpeechError.engineFailure("Speech worker failed")
                }
                ensureStartupRunning(role)
                try await waitForLoadingChange(role)
            }
        }
    }

    func status(for role: SpeechWorkerRole) -> SpeechEngineStatus {
        roles[role]?.status ?? .unloaded
    }

    func workerPID(for role: SpeechWorkerRole) -> pid_t? {
        roles[role]?.instance?.pid
    }

    func failure(for role: SpeechWorkerRole) -> SpeechError? {
        roles[role]?.failure
    }

    func resetFailure(for role: SpeechWorkerRole) async {
        guard var state = roles[role] else { return }
        switch state.status {
        case .unloaded, .failed:
            state.failure = nil
            state.circuitOpen = false
            state.crashTimes.removeAll()
            state.startupID = nil
            state.startupTask?.cancel()
            state.startupTask = nil
            state.startupTimeoutTask?.cancel()
            state.startupTimeoutTask = nil
            state.status = .unloaded
            let waiters = state.statusWaiters
            state.statusWaiters.removeAll()
            roles[role] = state
            for (_, waiter) in waiters {
                waiter.resume()
            }
        case .ready:
            state.failure = nil
            state.circuitOpen = false
            state.crashTimes.removeAll()
            state.startupID = nil
            roles[role] = state
        case .loading:
            let instance = state.instance
            let startupTask = state.startupTask
            let startupTimeout = state.startupTimeoutTask
            let waiters = state.statusWaiters
            state.instance = nil
            state.startupTask = nil
            state.startupTimeoutTask = nil
            state.statusWaiters.removeAll()
            state.startupID = nil
            state.failure = nil
            state.circuitOpen = false
            state.crashTimes.removeAll()
            state.status = .unloaded
            roles[role] = state
            startupTimeout?.cancel()
            startupTask?.cancel()
            if let instance {
                await stopProcess(instance)
            }
            for (_, waiter) in waiters {
                waiter.resume(throwing: CancellationError())
            }
        }
    }

    func unload(reading: Bool, dictation: Bool) async {
        if reading {
            await detachForUnload(.reading)
        }
        if dictation {
            await detachForUnload(.dictation)
        }
    }

    func synthesize(
        _ request: SynthesisRequest,
        token: SpeechRequestToken,
        continuation: AsyncThrowingStream<SpeechAudioChunk, Error>.Continuation
    ) async {
        do {
            try await prepare(.reading)
            try Task.checkCancellation()
            let requestID = allocateRequestID(.reading)
            let alreadyCancelled = await token.set(requestID)
            if alreadyCancelled || Task.isCancelled {
                continuation.finish(throwing: CancellationError())
                return
            }
            let frame: SpeechWorkerFrame
            do {
                frame = try SpeechWorkerFrame.synthesize(requestID: requestID, request: request)
            } catch {
                throw SpeechError.engineFailure(error.localizedDescription)
            }
            guard let state = roles[.reading],
                state.status == .ready,
                let instance = state.instance
            else {
                throw SpeechError.engineFailure("Speech worker is not ready")
            }
            let channel = SpeechWorkerSynthesisChannel(continuation: continuation)
            await channel.start()
            roles[.reading]?.activeSynth[requestID] = channel
            scheduleSynthTimeout(
                role: .reading, requestID: requestID, generation: instance.generation)
            do {
                try await instance.writer.write(frame)
            } catch {
                roles[.reading]?.synthTimeouts.removeValue(forKey: requestID)?.cancel()
                if let active = roles[.reading]?.activeSynth.removeValue(forKey: requestID) {
                    await active.abort(speechError(error))
                }
                await reportWriteFailure(
                    role: .reading, generation: instance.generation, error: error)
            }
        } catch is CancellationError {
            continuation.finish(throwing: CancellationError())
        } catch {
            continuation.finish(throwing: speechError(error))
        }
    }

    func cancelSynthesis(token: SpeechRequestToken) async {
        guard let requestID = await token.cancel() else { return }
        roles[.reading]?.synthTimeouts.removeValue(forKey: requestID)?.cancel()
        if let active = roles[.reading]?.activeSynth.removeValue(forKey: requestID) {
            await active.cancel()
            await sendCancel(role: .reading, requestID: requestID)
        }
    }

    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        try await prepare(.dictation)
        try Task.checkCancellation()
        let requestID = allocateRequestID(.dictation)
        guard let state = roles[.dictation],
            state.status == .ready,
            let instance = state.instance
        else {
            throw SpeechError.engineFailure("Speech worker is not ready")
        }
        let generation = instance.generation
        let timeoutSeconds = timeouts.transcriptionTimeoutSeconds(
            sampleCount: request.samples.count, sampleRate: request.sampleRate)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<TranscriptionResult, Error>) in
                if roles[.dictation]?.cancelledTranscribe.remove(requestID) != nil {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                roles[.dictation]?.activeTranscribe[requestID] = continuation
                scheduleTranscribeTimeout(
                    role: .dictation,
                    requestID: requestID,
                    generation: generation,
                    seconds: timeoutSeconds)
                Task {
                    await self.sendTranscription(
                        request, role: .dictation, requestID: requestID, generation: generation)
                }
            }
        } onCancel: {
            Task {
                await self.cancelTranscription(role: .dictation, requestID: requestID)
            }
        }
    }

    private func ensureStartupRunning(_ role: SpeechWorkerRole) {
        guard let startupID = beginStartup(role) else { return }
        roles[role]?.startupTask = Task {
            await self.runStartup(role, startupID: startupID)
        }
    }

    private func beginStartup(_ role: SpeechWorkerRole) -> UInt64? {
        guard var state = roles[role], state.status != .loading, state.status != .ready else {
            return nil
        }
        if state.status == .failed && state.circuitOpen { return nil }
        state.nextStartupID += 1
        let startupID = state.nextStartupID
        state.startupID = startupID
        state.status = .loading
        state.failure = nil
        roles[role] = state
        return startupID
    }

    private func runStartup(_ role: SpeechWorkerRole, startupID: UInt64) async {
        guard let launch = roles[role]?.launch else {
            abortStartupBeforeSpawn(
                role, startupID: startupID,
                failure: SpeechError.engineFailure("Unknown speech worker role"))
            return
        }
        do {
            try await launch.preparation()
            try Task.checkCancellation()
        } catch {
            if error is CancellationError {
                abortStartupBeforeSpawn(role, startupID: startupID, failure: nil)
                return
            }
            let mapped = speechError(error)
            abortStartupBeforeSpawn(role, startupID: startupID, failure: mapped)
            return
        }
        guard roles[role]?.startupID == startupID, roles[role]?.status == .loading else {
            return
        }

        let process = Process()
        process.executableURL = launch.executableURL
        process.arguments = launch.arguments
        process.environment = SpeechWorkerEnvironment.filtered(
            ProcessInfo.processInfo.environment)
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            try? inputPipe.fileHandleForReading.close()
            try? inputPipe.fileHandleForWriting.close()
            try? outputPipe.fileHandleForReading.close()
            try? outputPipe.fileHandleForWriting.close()
            let mapped = SpeechError.engineFailure(error.localizedDescription)
            abortStartupBeforeSpawn(role, startupID: startupID, failure: mapped, countCrash: true)
            return
        }
        try? inputPipe.fileHandleForReading.close()
        try? outputPipe.fileHandleForWriting.close()

        let writer = SpeechWorkerPipeWriter(handle: inputPipe.fileHandleForWriting)
        writer.start()

        guard roles[role]?.startupID == startupID, roles[role]?.status == .loading else {
            let stale = WorkerInstance(
                generation: 0,
                process: process,
                writer: writer,
                output: outputPipe.fileHandleForReading,
                pid: process.processIdentifier,
                readerDone: nil)
            await stopProcess(stale)
            return
        }

        let generation = (roles[role]?.nextGeneration ?? 0) + 1
        let done = WorkerLatch()
        let instance = WorkerInstance(
            generation: generation,
            process: process,
            writer: writer,
            output: outputPipe.fileHandleForReading,
            pid: process.processIdentifier,
            readerDone: done)
        roles[role]?.nextGeneration = generation
        roles[role]?.instance = instance
        scheduleStartupTimeout(role: role, startupID: startupID, generation: generation)
        startReader(
            role: role, generation: generation,
            handle: outputPipe.fileHandleForReading, done: done)
    }

    private func startReader(
        role: SpeechWorkerRole,
        generation: UInt64,
        handle: FileHandle,
        done: WorkerLatch
    ) {
        Thread { [self] in
            var readError: Error?
            do {
                while let frame = try SpeechWorkerFrameCodec.readFrame(from: handle) {
                    let semaphore = DispatchSemaphore(value: 0)
                    Task {
                        await self.handleFrame(role, generation: generation, frame: frame)
                        semaphore.signal()
                    }
                    semaphore.wait()
                }
            } catch {
                readError = error
            }
            try? handle.close()
            done.finish()
            let error = readError
            Task {
                await self.outputClosed(role, generation: generation, error: error)
            }
        }.start()
    }

    private func handleFrame(
        _ role: SpeechWorkerRole,
        generation: UInt64,
        frame: SpeechWorkerFrame
    ) async {
        guard let state = roles[role], state.instance?.generation == generation else { return }
        switch frame.kind {
        case .ready:
            guard state.status == .loading else { return }
            var next = state
            next.status = .ready
            next.failure = nil
            next.startupID = nil
            next.startupTask = nil
            next.startupTimeoutTask?.cancel()
            next.startupTimeoutTask = nil
            roles[role] = next
            resumeStatusWaiters(role)
        case .chunk:
            guard let channel = roles[role]?.activeSynth[frame.requestID] else { return }
            roles[role]?.synthTimeouts.removeValue(forKey: frame.requestID)?.cancel()
            do {
                let chunk = try frame.decodedChunk()
                _ = await channel.enqueue(chunk)
                if roles[role]?.activeSynth[frame.requestID] != nil,
                    roles[role]?.instance?.generation == generation
                {
                    scheduleSynthTimeout(
                        role: role, requestID: frame.requestID, generation: generation)
                }
            } catch {
                if let removed = roles[role]?.activeSynth.removeValue(forKey: frame.requestID) {
                    await removed.fail(SpeechError.engineFailure(error.localizedDescription))
                }
                await sendCancel(role: role, requestID: frame.requestID)
            }
        case .end:
            roles[role]?.synthTimeouts.removeValue(forKey: frame.requestID)?.cancel()
            guard let channel = roles[role]?.activeSynth.removeValue(forKey: frame.requestID) else {
                return
            }
            await channel.finish()
        case .result:
            roles[role]?.transcribeTimeouts.removeValue(forKey: frame.requestID)?.cancel()
            guard let active = roles[role]?.activeTranscribe.removeValue(forKey: frame.requestID)
            else { return }
            do {
                active.resume(returning: try frame.decodedResult())
            } catch {
                active.resume(throwing: SpeechError.engineFailure(error.localizedDescription))
            }
        case .error:
            let error = (try? frame.decodedError())
                ?? SpeechError.engineFailure("Malformed speech worker error")
            if state.status == .loading {
                await failStartup(role: role, generation: generation, error: error, countCrash: true)
                return
            }
            roles[role]?.synthTimeouts.removeValue(forKey: frame.requestID)?.cancel()
            if let channel = roles[role]?.activeSynth.removeValue(forKey: frame.requestID) {
                await channel.fail(error)
                return
            }
            roles[role]?.transcribeTimeouts.removeValue(forKey: frame.requestID)?.cancel()
            if let active = roles[role]?.activeTranscribe.removeValue(forKey: frame.requestID) {
                active.resume(throwing: error)
            }
        case .cancel, .synthesize, .transcribe, .shutdown, .audio:
            return
        }
    }

    private func outputClosed(
        _ role: SpeechWorkerRole,
        generation: UInt64,
        error: Error?
    ) async {
        guard let state = roles[role], state.instance?.generation == generation else { return }
        if state.status == .loading {
            let failure =
                error.map { speechError($0) }
                ?? SpeechError.engineFailure("Speech worker closed before ready")
            await failStartup(role: role, generation: generation, error: failure, countCrash: true)
            return
        }
        guard state.status == .ready else { return }
        let crash = error.map { speechError($0) }
            ?? SpeechError.engineFailure("Speech worker exited unexpectedly")
        await workerExited(role, generation: generation, error: crash)
    }

    private func workerExited(
        _ role: SpeechWorkerRole,
        generation: UInt64,
        error: SpeechError,
        countCrash: Bool = true
    ) async {
        guard let current = roles[role],
            current.status == .ready,
            let instance = current.instance,
            instance.generation == generation
        else { return }
        var next = current
        next.instance = nil
        if countCrash {
            let terminal = recordCrash(&next)
            next.circuitOpen = terminal
            if terminal {
                next.failure = SpeechError.engineFailure(
                    "Speech worker failed \(maximumCrashes) times within \(crashWindowMilliseconds) ms")
            } else {
                next.failure = error
            }
        } else {
            next.failure = error
        }
        next.status = .failed
        let synth = next.activeSynth
        next.activeSynth.removeAll()
        let synthTimeouts = next.synthTimeouts
        next.synthTimeouts.removeAll()
        let transcribe = next.activeTranscribe
        next.activeTranscribe.removeAll()
        let transcribeTimeouts = next.transcribeTimeouts
        next.transcribeTimeouts.removeAll()
        next.cancelledTranscribe.removeAll()
        roles[role] = next
        for (_, timeout) in synthTimeouts {
            timeout.cancel()
        }
        for (_, timeout) in transcribeTimeouts {
            timeout.cancel()
        }
        await stopProcess(instance)
        for (_, channel) in synth {
            await channel.fail(error)
        }
        for (_, continuation) in transcribe {
            continuation.resume(throwing: error)
        }
        resumeStatusWaiters(role, throwing: error)
    }

    private func failStartup(
        role: SpeechWorkerRole,
        generation: UInt64,
        error: SpeechError,
        countCrash: Bool
    ) async {
        guard let current = roles[role],
            current.status == .loading,
            let instance = current.instance,
            instance.generation == generation
        else { return }
        var next = current
        next.instance = nil
        next.startupID = nil
        next.startupTask = nil
        let startupTimeout = next.startupTimeoutTask
        next.startupTimeoutTask = nil
        let failure = markStartupFailure(&next, error: error, countCrash: countCrash)
        roles[role] = next
        startupTimeout?.cancel()
        await stopProcess(instance)
        resumeStatusWaiters(role, throwing: failure)
    }

    private func abortStartupBeforeSpawn(
        _ role: SpeechWorkerRole,
        startupID: UInt64,
        failure: SpeechError?,
        countCrash: Bool = false
    ) {
        guard var state = roles[role],
            state.status == .loading,
            state.startupID == startupID
        else { return }
        state.startupID = nil
        state.startupTask = nil
        state.startupTimeoutTask?.cancel()
        state.startupTimeoutTask = nil
        if let failure {
            let finalError = markStartupFailure(&state, error: failure, countCrash: countCrash)
            roles[role] = state
            resumeStatusWaiters(role, throwing: finalError)
        } else {
            state.status = .unloaded
            state.failure = nil
            roles[role] = state
            resumeStatusWaiters(role, throwing: CancellationError())
        }
    }

    private func markStartupFailure(
        _ state: inout Role,
        error: SpeechError,
        countCrash: Bool
    ) -> SpeechError {
        if countCrash {
            let now = clock.nowMilliseconds()
            state.crashTimes = state.crashTimes.filter {
                $0 <= now && now - $0 < crashWindowMilliseconds
            }
            state.crashTimes.append(now)
            if state.crashTimes.count >= maximumCrashes {
                state.circuitOpen = true
                let terminal = SpeechError.engineFailure(
                    "Speech worker failed \(maximumCrashes) times within \(crashWindowMilliseconds) ms"
                )
                state.failure = terminal
                state.status = .failed
                return terminal
            }
        }
        state.failure = error
        state.status = .failed
        return error
    }

    private func recordCrash(_ state: inout Role) -> Bool {
        let now = clock.nowMilliseconds()
        state.crashTimes = state.crashTimes.filter {
            $0 <= now && now - $0 < crashWindowMilliseconds
        }
        state.crashTimes.append(now)
        return state.crashTimes.count >= maximumCrashes
    }

    private func detachForUnload(_ role: SpeechWorkerRole) async {
        guard var state = roles[role] else { return }
        let instance = state.instance
        let startupTask = state.startupTask
        let startupTimeout = state.startupTimeoutTask
        let indexedWaiters = state.statusWaiters
        state.statusWaiters.removeAll()
        startGenerationReset(&state)
        let synth = state.activeSynth
        state.activeSynth.removeAll()
        let synthTimeouts = state.synthTimeouts
        state.synthTimeouts.removeAll()
        let transcribe = state.activeTranscribe
        state.activeTranscribe.removeAll()
        let transcribeTimeouts = state.transcribeTimeouts
        state.transcribeTimeouts.removeAll()
        state.cancelledTranscribe.removeAll()
        roles[role] = state
        startupTimeout?.cancel()
        startupTask?.cancel()
        for (_, timeout) in synthTimeouts {
            timeout.cancel()
        }
        for (_, timeout) in transcribeTimeouts {
            timeout.cancel()
        }
        let stopped = SpeechError.engineFailure("Speech worker unloaded")
        for (_, channel) in synth {
            await channel.abort(stopped)
        }
        if let instance {
            await stopProcess(instance)
        }
        for (_, waiter) in indexedWaiters {
            waiter.resume(throwing: stopped)
        }
        for (_, continuation) in transcribe {
            continuation.resume(throwing: stopped)
        }
    }

    private func startGenerationReset(_ state: inout Role) {
        state.instance = nil
        state.status = .unloaded
        state.failure = nil
        state.circuitOpen = false
        state.crashTimes.removeAll()
        state.startupID = nil
        state.startupTask = nil
        state.startupTimeoutTask = nil
    }

    private func waitForLoadingChange(_ role: SpeechWorkerRole) async throws {
        guard let state = roles[role] else { return }
        if state.status != .loading {
            if state.status == .failed, let failure = state.failure {
                throw failure
            }
            return
        }
        nextWaiterID += 1
        let waiterID = nextWaiterID
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                guard roles[role]?.status == .loading else {
                    if roles[role]?.status == .failed, let failure = roles[role]?.failure {
                        continuation.resume(throwing: failure)
                    } else {
                        continuation.resume()
                    }
                    return
                }
                roles[role]?.statusWaiters[waiterID] = continuation
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(role: role, waiterID: waiterID)
            }
        }
    }

    private func cancelWaiter(role: SpeechWorkerRole, waiterID: UInt64) {
        guard let waiter = roles[role]?.statusWaiters.removeValue(forKey: waiterID) else { return }
        waiter.resume(throwing: CancellationError())
    }

    private func resumeStatusWaiters(_ role: SpeechWorkerRole, throwing error: Error? = nil) {
        guard let waiters = roles[role]?.statusWaiters, !waiters.isEmpty else { return }
        roles[role]?.statusWaiters.removeAll()
        for (_, waiter) in waiters {
            if let error {
                waiter.resume(throwing: error)
            } else {
                waiter.resume()
            }
        }
    }

    private func scheduleStartupTimeout(
        role: SpeechWorkerRole,
        startupID: UInt64,
        generation: UInt64
    ) {
        roles[role]?.startupTimeoutTask?.cancel()
        let ns = Self.nanoseconds(fromSeconds: timeouts.startupSeconds)
        roles[role]?.startupTimeoutTask = Task {
            do {
                try await Task.sleep(nanoseconds: ns)
            } catch {
                return
            }
            await self.handleStartupTimeout(
                role: role, startupID: startupID, generation: generation)
        }
    }

    private func handleStartupTimeout(
        role: SpeechWorkerRole,
        startupID: UInt64,
        generation: UInt64
    ) async {
        guard let state = roles[role],
            state.status == .loading,
            state.startupID == startupID,
            state.instance?.generation == generation
        else { return }
        await failStartup(
            role: role,
            generation: generation,
            error: SpeechError.engineFailure("Speech worker start timed out"),
            countCrash: false)
    }

    private func scheduleSynthTimeout(
        role: SpeechWorkerRole,
        requestID: UInt64,
        generation: UInt64
    ) {
        roles[role]?.synthTimeouts[requestID]?.cancel()
        let ns = Self.nanoseconds(fromSeconds: timeouts.readingSegmentSeconds)
        roles[role]?.synthTimeouts[requestID] = Task {
            do {
                try await Task.sleep(nanoseconds: ns)
            } catch {
                return
            }
            await self.handleSynthTimeout(
                role: role, requestID: requestID, generation: generation)
        }
    }

    private func handleSynthTimeout(
        role: SpeechWorkerRole,
        requestID: UInt64,
        generation: UInt64
    ) async {
        guard roles[role]?.activeSynth[requestID] != nil,
            roles[role]?.instance?.generation == generation
        else { return }
        await workerExited(
            role,
            generation: generation,
            error: SpeechError.engineFailure("Speech worker reading timed out"),
            countCrash: false)
    }

    private func scheduleTranscribeTimeout(
        role: SpeechWorkerRole,
        requestID: UInt64,
        generation: UInt64,
        seconds: Double
    ) {
        roles[role]?.transcribeTimeouts[requestID]?.cancel()
        let ns = Self.nanoseconds(fromSeconds: seconds)
        roles[role]?.transcribeTimeouts[requestID] = Task {
            do {
                try await Task.sleep(nanoseconds: ns)
            } catch {
                return
            }
            await self.handleTranscribeTimeout(
                role: role, requestID: requestID, generation: generation)
        }
    }

    private func handleTranscribeTimeout(
        role: SpeechWorkerRole,
        requestID: UInt64,
        generation: UInt64
    ) async {
        guard roles[role]?.activeTranscribe[requestID] != nil,
            roles[role]?.instance?.generation == generation
        else { return }
        await workerExited(
            role,
            generation: generation,
            error: SpeechError.engineFailure("Speech worker transcription timed out"),
            countCrash: false)
    }

    private static func nanoseconds(fromSeconds seconds: Double) -> UInt64 {
        let clamped = max(0, seconds)
        let scaled = clamped * 1_000_000_000.0
        if scaled >= Double(UInt64.max / 2) {
            return UInt64.max / 2
        }
        return UInt64(scaled)
    }

    private func allocateRequestID(_ role: SpeechWorkerRole) -> UInt64 {
        guard var state = roles[role] else { return 1 }
        state.nextRequestID += 1
        let requestID = state.nextRequestID
        roles[role] = state
        return requestID
    }

    private func sendTranscription(
        _ request: TranscriptionRequest,
        role: SpeechWorkerRole,
        requestID: UInt64,
        generation: UInt64
    ) async {
        do {
            guard let instance = roles[role]?.instance, instance.generation == generation else {
                throw SpeechError.engineFailure("Speech worker is not running")
            }
            let metadata = try SpeechWorkerFrame.transcribeMetadata(
                requestID: requestID, request: request)
            try await instance.writer.write(metadata)
            let samples = request.samples
            let chunkSize = SpeechWorkerFrame.maximumAudioFrameSampleCount
            var index = 0
            while index < samples.count {
                guard roles[role]?.activeTranscribe[requestID] != nil,
                    roles[role]?.instance?.generation == generation
                else { return }
                let end = min(index + chunkSize, samples.count)
                let frame = try SpeechWorkerFrame.audio(
                    requestID: requestID, samples: samples[index..<end])
                try await instance.writer.write(frame)
                index = end
            }
            guard roles[role]?.activeTranscribe[requestID] != nil,
                roles[role]?.instance?.generation == generation
            else { return }
            try await instance.writer.write(SpeechWorkerFrame(kind: .end, requestID: requestID))
        } catch {
            if error is CancellationError {
                await cancelTranscription(role: role, requestID: requestID)
                return
            }
            if let continuation = roles[role]?.activeTranscribe.removeValue(forKey: requestID) {
                continuation.resume(throwing: speechError(error))
            }
            await reportWriteFailure(role: role, generation: generation, error: error)
        }
    }

    private func cancelTranscription(role: SpeechWorkerRole, requestID: UInt64) async {
        roles[role]?.transcribeTimeouts.removeValue(forKey: requestID)?.cancel()
        if let continuation = roles[role]?.activeTranscribe.removeValue(forKey: requestID) {
            continuation.resume(throwing: CancellationError())
            await sendCancel(role: role, requestID: requestID)
        } else {
            roles[role]?.cancelledTranscribe.insert(requestID)
        }
    }

    private func sendCancel(role: SpeechWorkerRole, requestID: UInt64) async {
        guard let instance = roles[role]?.instance else { return }
        do {
            try await instance.writer.write(SpeechWorkerFrame.cancel(requestID: requestID))
        } catch {
            await reportWriteFailure(
                role: role, generation: instance.generation, error: error)
        }
    }

    private func reportWriteFailure(
        role: SpeechWorkerRole,
        generation: UInt64,
        error: Error
    ) async {
        guard let state = roles[role],
            state.status == .ready,
            let instance = state.instance,
            instance.generation == generation
        else { return }
        await workerExited(role, generation: generation, error: speechError(error))
    }

    private func stopProcess(_ instance: WorkerInstance) async {
        instance.writer.stop()
        if !(await waitForExit(instance.process, milliseconds: 75)) {
            if instance.process.isRunning {
                instance.process.terminate()
            }
            if !(await waitForExit(instance.process, milliseconds: 150)) {
                if instance.process.isRunning {
                    Darwin.kill(instance.pid, SIGKILL)
                }
                _ = await waitForExit(instance.process, milliseconds: 200)
            }
        }
        _ = await waitUntil({ instance.writer.isFinished }, milliseconds: 100)
        if let done = instance.readerDone {
            _ = await waitUntil({ done.isFinished }, milliseconds: 100)
        } else {
            try? instance.output.close()
        }
    }

    private func waitForExit(_ process: Process, milliseconds: UInt64) async -> Bool {
        let deadline = ContinuousClock.now
            + .nanoseconds(Int64(milliseconds) * 1_000_000)
        while true {
            if !process.isRunning {
                return true
            }
            if ContinuousClock.now >= deadline {
                return false
            }
            try? await Task.sleep(nanoseconds: 3_000_000)
        }
    }

    private func waitUntil(
        _ condition: @escaping @Sendable () -> Bool,
        milliseconds: UInt64
    ) async -> Bool {
        let deadline = ContinuousClock.now
            + .nanoseconds(Int64(milliseconds) * 1_000_000)
        while true {
            if condition() { return true }
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    private func speechError(_ error: Error) -> SpeechError {
        if let speech = error as? SpeechError { return speech }
        if let frame = error as? SpeechWorkerFrameError {
            return SpeechError.engineFailure(frame.errorDescription ?? "Speech worker write failed")
        }
        return SpeechError.engineFailure(error.localizedDescription)
    }
}

public final class WorkerSpeechSynthesizer: SpeechSynthesizer, Sendable {
    private let core: SpeechEnginePoolCore

    init(core: SpeechEnginePoolCore) {
        self.core = core
    }

    public func prepare() async throws {
        try await core.prepare(.reading)
    }

    public func synthesize(_ request: SynthesisRequest) -> AsyncThrowingStream<SpeechAudioChunk, Error> {
        AsyncThrowingStream(
            bufferingPolicy: .bufferingOldest(1)
        ) { continuation in
            let token = SpeechRequestToken()
            let task = Task {
                await core.synthesize(request, token: token, continuation: continuation)
            }
            continuation.onTermination = { [core] _ in
                task.cancel()
                Task {
                    await core.cancelSynthesis(token: token)
                }
            }
        }
    }
}

public final class WorkerSpeechTranscriber: SpeechTranscriber, Sendable {
    private let core: SpeechEnginePoolCore

    init(core: SpeechEnginePoolCore) {
        self.core = core
    }

    public func prepare() async throws {
        try await core.prepare(.dictation)
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        try await core.transcribe(request)
    }
}

public final class SpeechEnginePool: Sendable {
    private let core: SpeechEnginePoolCore
    public let synthesizer: any SpeechSynthesizer
    public let transcriber: any SpeechTranscriber

    public init(
        reading: SpeechWorkerLaunch,
        dictation: SpeechWorkerLaunch,
        clock: any MonotonicClock = SystemMonotonicClock(),
        crashWindowMilliseconds: UInt64 = 60_000,
        maximumCrashes: Int = 3,
        timeouts: SpeechWorkerTimeouts = .default
    ) {
        let core = SpeechEnginePoolCore(
            reading: reading,
            dictation: dictation,
            clock: clock,
            crashWindowMilliseconds: crashWindowMilliseconds,
            maximumCrashes: maximumCrashes,
            timeouts: timeouts)
        self.core = core
        self.synthesizer = WorkerSpeechSynthesizer(core: core)
        self.transcriber = WorkerSpeechTranscriber(core: core)
    }

    public func status(for role: SpeechWorkerRole) async -> SpeechEngineStatus {
        await core.status(for: role)
    }

    public func workerPID(for role: SpeechWorkerRole) async -> pid_t? {
        await core.workerPID(for: role)
    }

    public func failure(for role: SpeechWorkerRole) async -> SpeechError? {
        await core.failure(for: role)
    }

    public func unload(reading: Bool = true, dictation: Bool = true) async {
        await core.unload(reading: reading, dictation: dictation)
    }

    public func resetFailure(for role: SpeechWorkerRole) async {
        await core.resetFailure(for: role)
    }

    public func shutdown() async {
        await core.unload(reading: true, dictation: true)
    }
}
