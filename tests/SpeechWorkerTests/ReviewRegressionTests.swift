import Foundation
import Testing
@testable import AmapoaniSpeech

private func executableScript(_ text: String) throws -> URL {
    let directory = try WorkerFixture.temporaryDirectory(prefix: "amapoani-script")
    let url = directory.appendingPathComponent("worker.sh")
    try Data(text.utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

private let readyBytes = "'\\001\\001\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000'"

private func stalledFirstChunk(
    pool: SpeechEnginePool,
    text: String
) async throws -> AsyncThrowingStream<SpeechAudioChunk, Error> {
    let stream = pool.synthesizer.synthesize(SynthesisRequest(text: text))
    do {
        var iterator = stream.makeAsyncIterator()
        let first = try await iterator.next()
        #expect(first != nil)
    }
    return stream
}

@Suite("Review regression faults", .serialized)
struct ReviewRegressionTests {
    @Test("writing a frame to a closed pipe throws instead of raising SIGPIPE")
    func writeFrameToClosedPipeThrows() throws {
        let pipe = Pipe()
        try pipe.fileHandleForReading.close()
        let frame = SpeechWorkerFrame(
            kind: .synthesize, requestID: 1, payload: Data([1, 2, 3]))
        do {
            try SpeechWorkerFrameCodec.writeFrame(frame, to: pipe.fileHandleForWriting)
            Issue.record("write to a closed pipe should throw")
        } catch let error as SpeechWorkerFrameError {
            guard case .writeFailed = error else {
                Issue.record("wrong frame error \(error)")
                return
            }
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test("an EPIPE write reports a worker failure and leaves the app alive")
    func brokenPipeReportsWorkerFailure() async throws {
        let script = try executableScript(
            "#!/bin/sh\nexec 0<&-\nprintf \(readyBytes)\nsleep 10\n")
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        let pool = SpeechEnginePool(
            reading: SpeechWorkerLaunch(executableURL: script, arguments: []),
            dictation: SpeechWorkerLaunch(executableURL: script, arguments: []))
        defer { Task { await pool.shutdown() } }
        try await pool.synthesizer.prepare()
        #expect(await pool.status(for: .reading) == .ready)
        do {
            _ = try await WorkerFixture.collect(
                pool.synthesizer.synthesize(SynthesisRequest(text: "Dead worker.")))
            Issue.record("write to a dead worker should fail")
        } catch let error as SpeechError {
            #expect(error.errorDescription?.lowercased().contains("write") == true)
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect(await pool.status(for: .reading) == .failed)
        #expect(await pool.failure(for: .reading) != nil)
        await pool.shutdown()
    }

    @Test("fifty worker cycles close descriptors and leave no zombies")
    func fiftyWorkerCyclesCloseDescriptors() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("cycles.log")
        let parent = getpid()
        let baseline = openFileDescriptorCount()
        for index in 0..<50 {
            switch index % 3 {
            case 0:
                let pool = SpeechEnginePool(
                    reading: try WorkerFixture.fakeLaunch(
                        "fake-reading",
                        arguments: [
                            "--record-launch", log.path, "--chunk-count", "1",
                            "--samples-per-chunk", "240",
                        ]),
                    dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
                try await pool.synthesizer.prepare()
                _ = try await WorkerFixture.collect(
                    pool.synthesizer.synthesize(SynthesisRequest(text: "Cycle \(index).")))
                await pool.unload(reading: true, dictation: true)
            case 1:
                let pool = SpeechEnginePool(
                    reading: try WorkerFixture.fakeLaunch(
                        "fake-reading",
                        arguments: ["--crash-on-request", "--record-launch", log.path]),
                    dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
                try await pool.synthesizer.prepare()
                do {
                    _ = try await WorkerFixture.collect(
                        pool.synthesizer.synthesize(SynthesisRequest(text: "Crash \(index).")))
                    Issue.record("crash cycle \(index) should fail")
                } catch {
                    #expect(error is SpeechError)
                }
                await pool.unload(reading: true, dictation: true)
            default:
                let before = WorkerFixture.launchedPIDs(at: log).count
                let pool = SpeechEnginePool(
                    reading: try WorkerFixture.fakeLaunch(
                        "fake-reading",
                        arguments: ["--hang-start", "--record-launch", log.path]),
                    dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
                let prepare = Task { try await pool.synthesizer.prepare() }
                let launched = await WorkerFixture.waitForCondition {
                    WorkerFixture.launchedPIDs(at: log).count > before
                }
                #expect(launched)
                prepare.cancel()
                _ = try? await prepare.value
                await pool.unload(reading: true, dictation: true)
            }
        }
        let finalDescriptors = openFileDescriptorCount()
        let pids = WorkerFixture.launchedPIDs(at: log)
        #expect(pids.count == 50)
        #expect(pids.allSatisfy { !WorkerFixture.processIsAlive($0) })
        #expect(zombieChildCount(parent: parent) == 0)
        #expect(finalDescriptors <= baseline + 2)
    }

    @Test("back-pressure bounds buffered audio and drops no chunks")
    func backpressureBoundsBufferedAudio() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading",
                arguments: [
                    "--chunk-count", "600", "--samples-per-chunk", "24000",
                    "--record-launch", log.path,
                ]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        defer { Task { await pool.shutdown() } }
        try await pool.synthesizer.prepare()
        let workerPID = try #require(WorkerFixture.launchedPIDs(at: log).first)
        let workerBaseline = processResidentMB(workerPID)
        let clientBaseline = currentResidentMB()
        let stream = pool.synthesizer.synthesize(SynthesisRequest(text: "Long reading."))
        var iterator = stream.makeAsyncIterator()
        let first = try #require(try await iterator.next())
        try await Task.sleep(nanoseconds: 800_000_000)
        let clientHeld = currentResidentMB() - clientBaseline
        let workerHeld = processResidentMB(workerPID) - workerBaseline
        if ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MEASURE"] == "1" {
            print(
                String(
                    format: "MEASURE backpressure_client_delta_mb=%.1f backpressure_worker_delta_mb=%.1f",
                    clientHeld, workerHeld))
        }
        let limit = WorkerFixture.isThreadSanitized ? 200.0 : 30.0
        #expect(clientHeld < limit)
        var count = 1
        var totalSamples = first.samples.count
        var previousEnd = first.startTime + first.duration
        while let chunk = try await iterator.next() {
            count += 1
            totalSamples += chunk.samples.count
            #expect(abs(chunk.startTime - previousEnd) < 0.001)
            previousEnd = chunk.startTime + chunk.duration
        }
        #expect(count == 600)
        #expect(totalSamples == 600 * 24000)
        await pool.shutdown()
    }

    @Test("cancel and stop work at once while audio is back-pressured")
    func backpressureCancelAndStop() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading",
                arguments: [
                    "--chunk-count", "600", "--samples-per-chunk", "24000",
                    "--record-launch", log.path,
                ]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        let pid = try #require(WorkerFixture.launchedPIDs(at: log).first)
        let clientBaseline = currentResidentMB()
        var stalled: AsyncThrowingStream<SpeechAudioChunk, Error>? =
            try await stalledFirstChunk(pool: pool, text: "Stalled reading.")
        try await Task.sleep(nanoseconds: 800_000_000)
        #expect(stalled != nil)
        #expect(
            currentResidentMB() - clientBaseline
                < (WorkerFixture.isThreadSanitized ? 200.0 : 30.0))
        let cancelStart = ContinuousClock.now
        stalled = nil
        var next: AsyncThrowingStream<SpeechAudioChunk, Error>? = pool.synthesizer.synthesize(
            SynthesisRequest(text: "After cancel."))
        var nextChunks = 0
        if let stream = next {
            for try await _ in stream {
                nextChunks += 1
                break
            }
        }
        let cancelElapsed = WorkerFixture.seconds(ContinuousClock.now - cancelStart)
        #expect(nextChunks == 1)
        #expect(cancelElapsed < WorkerFixture.timingLimit(0.5))
        next = nil
        try await Task.sleep(nanoseconds: UInt64(50_000_000 * min(WorkerFixture.timeoutScale, 5)))
        var stopStalled: AsyncThrowingStream<SpeechAudioChunk, Error>? =
            try await stalledFirstChunk(pool: pool, text: "Stalled before stop.")
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(stopStalled != nil)
        let stopStart = ContinuousClock.now
        await pool.unload(reading: true, dictation: true)
        let stopElapsed = WorkerFixture.seconds(ContinuousClock.now - stopStart)
        #expect(stopElapsed < WorkerFixture.timingLimit(0.5))
        #expect(!WorkerFixture.processIsAlive(pid))
        #expect(await pool.status(for: .reading) == .unloaded)
        stopStalled = nil
    }

    @Test("loading worker exits within one second when its input closes")
    func loadingWorkerExitsOnInputClose() async throws {
        let worker = try RunningWorker(arguments: [
            "fake-reading", "--hang-start", "--ignore-sigterm",
        ])
        try await Task.sleep(nanoseconds: UInt64(100_000_000 * min(WorkerFixture.timeoutScale, 5)))
        let start = ContinuousClock.now
        worker.closeInput()
        let status = try await worker.waitForExit(timeoutSeconds: 1)
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(status == 0)
        #expect(elapsed < WorkerFixture.timingLimit(1.0))
    }

    @Test("loading worker exits within one second when its parent is killed")
    func loadingWorkerExitsWhenParentKilled() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("orphan.log")
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = [
            "-c", "\"$1\" \"$2\" --hang-start --ignore-sigterm --record-launch \"$3\" & sleep 30",
            "sh", try WorkerFixture.requireWorker().path, "fake-reading", log.path,
        ]
        let input = Pipe()
        shell.standardInput = input
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
        let launched = await WorkerFixture.waitForCondition {
            !WorkerFixture.launchedPIDs(at: log).isEmpty
        }
        let pid = try #require(WorkerFixture.launchedPIDs(at: log).first)
        defer {
            if WorkerFixture.processIsAlive(pid) {
                Darwin.kill(pid, SIGKILL)
            }
            try? input.fileHandleForWriting.close()
        }
        #expect(launched)
        Darwin.kill(shell.processIdentifier, SIGKILL)
        shell.waitUntilExit()
        let start = ContinuousClock.now
        let exited = await WorkerFixture.waitForCondition(
            timeoutNanoseconds: UInt64(1_000_000_000 * WorkerFixture.timeoutScale)
        ) {
            !WorkerFixture.processIsAlive(pid)
        }
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(exited)
        #expect(elapsed < WorkerFixture.timingLimit(1.0))
    }

    @Test("sixty minutes of fake dictation streams in audio frames and measures memory")
    func sixtyMinuteFakeDictation() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let expected = 16_000 * 60 * 60
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: try WorkerFixture.fakeLaunch(
                "fake-dictation",
                arguments: [
                    "--expect-samples", String(expected), "--record-launch", log.path,
                ]))
        defer { Task { await pool.shutdown() } }
        try await pool.transcriber.prepare()
        let workerPID = try #require(WorkerFixture.launchedPIDs(at: log).first)
        let peakWorker = TestBox<Double>(0)
        let sampler = Task {
            while !Task.isCancelled {
                let value = processResidentMB(workerPID)
                peakWorker.mutate { if value > $0 { $0 = value } }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        let clientBefore = currentResidentMB()
        let samples = [Float](repeating: 0.05, count: expected)
        let request = TranscriptionRequest(samples: samples)
        let result = try await pool.transcriber.transcribe(request)
        sampler.cancel()
        _ = await sampler.value
        #expect(result == FakeSpeechTranscriber.defaultResult)
        let clientAfter = currentResidentMB()
        if ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MEASURE"] == "1" {
            print(
                String(
                    format: "MEASURE sixty_minute_dictation_client_rss_mb=%.1f sixty_minute_dictation_worker_peak_rss_mb=%.1f",
                    clientAfter, peakWorker.get()))
        }
        #expect(clientAfter > clientBefore)
        #expect(peakWorker.get() > 0)
        await pool.shutdown()
    }

    @Test("blocking pipe I/O does not occupy cooperative threads")
    func blockingIOLeavesCooperativeThreadsFree() async throws {
        let script = try executableScript("#!/bin/sh\nprintf \(readyBytes)\nexec sleep 30\n")
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        var pools: [SpeechEnginePool] = []
        var requests: [Task<TranscriptionResult, Error>] = []
        for _ in 0..<20 {
            let pool = SpeechEnginePool(
                reading: SpeechWorkerLaunch(executableURL: script, arguments: []),
                dictation: SpeechWorkerLaunch(executableURL: script, arguments: []))
            try await pool.transcriber.prepare()
            pools.append(pool)
        }
        let samples = [Float](repeating: 0.1, count: 300_000)
        for pool in pools {
            let request = TranscriptionRequest(samples: samples)
            requests.append(Task { try await pool.transcriber.transcribe(request) })
        }
        try await Task.sleep(nanoseconds: 250_000_000)
        let start = ContinuousClock.now
        let probe = Task.detached(priority: .high) { () -> Int in
            var total = 0
            for index in 0..<10_000 { total &+= index }
            return total
        }
        let value = await probe.value
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(value == 49_995_000)
        #expect(elapsed < WorkerFixture.timingLimit(1.0))
        for pool in pools {
            await pool.shutdown()
        }
        for request in requests {
            _ = try? await request.value
        }
    }

    @Test("resetFailure opens the circuit for the next user try")
    func resetFailureAllowsNextTry() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading",
                arguments: ["--crash-on-request", "--record-launch", log.path]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        for index in 0..<3 {
            do {
                _ = try await WorkerFixture.collect(
                    pool.synthesizer.synthesize(SynthesisRequest(text: "Crash \(index).")))
                Issue.record("crash request \(index) should fail")
            } catch {
                #expect(error is SpeechError)
            }
        }
        #expect(await pool.status(for: .reading) == .failed)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 3)
        do {
            _ = try await WorkerFixture.collect(
                pool.synthesizer.synthesize(SynthesisRequest(text: "Circuit open.")))
            Issue.record("circuit should refuse")
        } catch {
            #expect(error is SpeechError)
        }
        #expect(WorkerFixture.launchedPIDs(at: log).count == 3)
        await pool.resetFailure(for: .reading)
        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(await pool.failure(for: .reading) == nil)
        do {
            _ = try await WorkerFixture.collect(
                pool.synthesizer.synthesize(SynthesisRequest(text: "Try again.")))
        } catch {
            #expect(error is SpeechError)
        }
        #expect(WorkerFixture.launchedPIDs(at: log).count == 4)
        await pool.shutdown()
    }

    @Test("normal-run timing limits stay at 500 ms while sanitizer timeouts scale")
    func timingLimitsStayNormal() {
        if !WorkerFixture.isThreadSanitized {
            #expect(WorkerFixture.timingLimit(0.5) == 0.5)
            #expect(WorkerFixture.timeoutScale == 1)
        } else {
            #expect(WorkerFixture.timingLimit(0.5) > 0.5)
            #expect(WorkerFixture.timeoutScale > 1)
        }
    }
}
