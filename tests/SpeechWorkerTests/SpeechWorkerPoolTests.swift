import Foundation
import Testing
@testable import AmapoaniSpeech

private func waitForStatus(
    _ pool: SpeechEnginePool,
    _ role: SpeechWorkerRole,
    _ expected: SpeechEngineStatus,
    timeoutSeconds: Double = 2
) async -> Bool {
    let scaled = timeoutSeconds * WorkerFixture.timeoutScale
    let deadline = ContinuousClock.now + .nanoseconds(Int64(scaled * 1_000_000_000))
    while ContinuousClock.now < deadline {
        if await pool.status(for: role) == expected { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return await pool.status(for: role) == expected
}

private func waitForPID(in file: URL, timeoutSeconds: Double = 2) async -> pid_t? {
    let ok = await WorkerFixture.waitForCondition(timeoutNanoseconds: UInt64(timeoutSeconds * 1_000_000_000)) {
        !WorkerFixture.launchedPIDs(at: file).isEmpty
    }
    guard ok else { return nil }
    return WorkerFixture.launchedPIDs(at: file).first
}

private func recordingWorkerScript(in directory: URL, log: URL) throws -> URL {
    let url = directory.appendingPathComponent("recording-worker.sh")
    let worker = try WorkerFixture.requireWorker().path
    let text = "#!/bin/sh\necho $$ >> \"\(log.path)\"\nexec \"\(worker)\" \"$@\"\n"
    try Data(text.utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

private func hungWorkerScript(in directory: URL, log: URL) throws -> URL {
    let url = directory.appendingPathComponent("hung-worker.sh")
    let text = "#!/bin/sh\necho $$ >> \"\(log.path)\"\ntrap '' TERM\nprintf '\\001\\001\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000'\nexec sleep 30\n"
    try Data(text.utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

@Suite("Speech engine pool", .serialized)
struct SpeechWorkerPoolTests {
    @Test("reading and dictation clients satisfy the speech protocols")
    func protocolClients() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let readingLog = directory.appendingPathComponent("reading.log")
        let dictationLog = directory.appendingPathComponent("dictation.log")
        let reading = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: ["--record-launch", readingLog.path, "--delay-ready", "60"])
        let dictation = try WorkerFixture.fakeLaunch(
            "fake-dictation", arguments: ["--record-launch", dictationLog.path])
        let pool = SpeechEnginePool(reading: reading, dictation: dictation)

        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(await pool.status(for: .dictation) == .unloaded)
        let prepare = Task { try await pool.synthesizer.prepare() }
        #expect(await waitForStatus(pool, .reading, .loading))
        try await prepare.value
        #expect(await pool.status(for: .reading) == .ready)

        let text = "Hello from the worker pool."
        let chunks = try await WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: text)))
        #expect(!chunks.isEmpty)
        #expect(chunks.allSatisfy { $0.sampleRate == 24_000 })
        #expect(chunks.flatMap(\.words).contains { $0.range.substring(in: text) == "Hello" })

        try await pool.transcriber.prepare()
        #expect(await pool.status(for: .dictation) == .ready)
        let result = try await pool.transcriber.transcribe(
            TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600)))
        #expect(result == FakeSpeechTranscriber.defaultResult)
        #expect(WorkerFixture.launchedPIDs(at: readingLog).count == 1)
        #expect(WorkerFixture.launchedPIDs(at: dictationLog).count == 1)

        await pool.shutdown()
        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(await pool.status(for: .dictation) == .unloaded)
        let readingPIDs = WorkerFixture.launchedPIDs(at: readingLog)
        let dictationPIDs = WorkerFixture.launchedPIDs(at: dictationLog)
        #expect(readingPIDs.allSatisfy { !WorkerFixture.processIsAlive($0) })
        #expect(dictationPIDs.allSatisfy { !WorkerFixture.processIsAlive($0) })
    }

    @Test("two concurrent preparations spawn one worker")
    func concurrentPrepare() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let gate = TestGate()
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: ["--record-launch", log.path],
            preparation: { await gate.enter() })
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        let first = Task { try await pool.synthesizer.prepare() }
        await gate.waitUntilEntered()
        #expect(await pool.status(for: .reading) == .loading)
        let second = Task { try await pool.synthesizer.prepare() }
        try await Task.sleep(nanoseconds: 20_000_000)
        await gate.release()
        try await first.value
        try await second.value
        #expect(await pool.status(for: .reading) == .ready)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("cancelling during start-up cancels only that caller and unload stops the start")
    func cancelDuringStartupPreventsSpawn() async throws {
        let gate = TestGate()
        let launch = SpeechWorkerLaunch(
            executableURL: URL(fileURLWithPath: "/nonexistent/ahampo-speech"),
            arguments: ["fake-reading"],
            preparation: { await gate.enter() })
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        let task = Task { try await pool.synthesizer.prepare() }
        await gate.waitUntilEntered()
        #expect(await pool.status(for: .reading) == .loading)
        task.cancel()
        var cancelled = false
        do {
            try await task.value
            Issue.record("prepare should have been cancelled")
        } catch is CancellationError {
            cancelled = true
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect(cancelled)
        #expect(await pool.status(for: .reading) == .loading)
        await pool.unload(reading: true, dictation: false)
        await gate.release()
        #expect(await pool.status(for: .reading) == .unloaded)
    }

    @Test("cancelling one of two waiters leaves the other worker starting")
    func cancelOneWaiter() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let gate = TestGate()
        let script = try recordingWorkerScript(in: directory, log: log)
        let launch = SpeechWorkerLaunch(
            executableURL: script,
            arguments: ["fake-reading"],
            preparation: { await gate.enter() })
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        let first = Task { try await pool.synthesizer.prepare() }
        await gate.waitUntilEntered()
        let second = Task { try await pool.synthesizer.prepare() }
        try await Task.sleep(nanoseconds: 20_000_000)
        first.cancel()
        await gate.release()
        var cancelled = false
        do {
            try await first.value
            Issue.record("first waiter should have been cancelled")
        } catch is CancellationError {
            cancelled = true
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect(cancelled)
        try await second.value
        #expect(await pool.status(for: .reading) == .ready)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("cancelling while the worker loads cancels only that caller and unload stops the process")
    func cancelWhileLoading() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading", arguments: ["--hang-start", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        let task = Task { try await pool.synthesizer.prepare() }
        let pid = try #require(await waitForPID(in: log))
        #expect(await waitForStatus(pool, .reading, .loading))
        task.cancel()
        var cancelled = false
        do {
            try await task.value
            Issue.record("prepare should have been cancelled")
        } catch is CancellationError {
            cancelled = true
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect(cancelled)
        #expect(await pool.status(for: .reading) == .loading)
        let start = ContinuousClock.now
        await pool.unload(reading: true, dictation: false)
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(elapsed < WorkerFixture.timingLimit(0.75))
        #expect(!WorkerFixture.processIsAlive(pid))
        #expect(await pool.status(for: .reading) == .unloaded)
    }

    @Test("a hung worker is gone within 500 ms")
    func hungWorkerStop() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let script = try hungWorkerScript(in: directory, log: log)
        let pool = SpeechEnginePool(
            reading: SpeechWorkerLaunch(executableURL: script, arguments: []),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        let prepare = Task { try await pool.synthesizer.prepare() }
        let pid = try #require(await waitForPID(in: log))
        try await prepare.value
        #expect(await pool.status(for: .reading) == .ready)
        let start = ContinuousClock.now
        await pool.unload(reading: true, dictation: true)
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(elapsed < WorkerFixture.timingLimit(0.5))
        #expect(!WorkerFixture.processIsAlive(pid))
        #expect(await pool.status(for: .reading) == .unloaded)
    }

    @Test("stopping while waiting for a hung request ends it within 500 ms")
    func stopWhileWaitingHungRequest() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: ["--hang-request", "--ignore-sigterm", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        let pid = try #require(WorkerFixture.launchedPIDs(at: log).first)
        let request = Task {
            try await WorkerFixture.collect(
                pool.synthesizer.synthesize(SynthesisRequest(text: "Hang please.")))
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        let start = ContinuousClock.now
        await pool.unload(reading: true, dictation: false)
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(elapsed < WorkerFixture.timingLimit(0.5))
        #expect(!WorkerFixture.processIsAlive(pid))
        #expect(await pool.status(for: .reading) == .unloaded)
        let result = await request.result
        #expect(throws: SpeechError.self) {
            try result.get()
        }
    }

    @Test("pool stops only processes it started")
    func stopsOnlyOwnProcesses() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let direct = try RunningWorker(arguments: ["fake-reading"])
        #expect(try #require(try await direct.readFrame()).kind == .ready)
        let directPID = direct.process.processIdentifier
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading", arguments: ["--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        let poolPID = try #require(WorkerFixture.launchedPIDs(at: log).first)
        #expect(poolPID != directPID)
        await pool.unload(reading: true, dictation: true)
        #expect(!WorkerFixture.processIsAlive(poolPID))
        #expect(WorkerFixture.processIsAlive(directPID))
        #expect(direct.process.isRunning)
        direct.closeInput()
        #expect(try await direct.waitForExit() == 0)
    }

    @Test("a crashed worker is replaced and the next request succeeds")
    func crashReplacement() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("crashed-once")
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: [
                "--crash-on-request-once", marker.path, "--record-launch", log.path,
            ])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        do {
            _ = try await WorkerFixture.collect(
                pool.synthesizer.synthesize(SynthesisRequest(text: "Crash once.")))
            Issue.record("first request should fail after the worker crash")
        } catch {
            #expect(error is SpeechError)
        }
        #expect(await pool.status(for: .reading) == .failed)
        let firstPIDs = WorkerFixture.launchedPIDs(at: log)
        #expect(firstPIDs.count == 1)
        let chunks = try await WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: "Recovered.")))
        #expect(!chunks.isEmpty)
        #expect(await pool.status(for: .reading) == .ready)
        let pids = WorkerFixture.launchedPIDs(at: log)
        #expect(pids.count == 2)
        #expect(pids[0] != pids[1])
        #expect(!WorkerFixture.processIsAlive(pids[0]))
        await pool.shutdown()
    }

    @Test("three crashes in a minute report failed and stop restarting")
    func threeCrashesFail() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: ["--crash-on-request", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        for index in 0..<3 {
            do {
                _ = try await WorkerFixture.collect(
                    pool.synthesizer.synthesize(SynthesisRequest(text: "Crash \(index).")))
                Issue.record("request \(index) should fail after crash")
            } catch {
                #expect(error is SpeechError)
            }
        }
        #expect(await pool.status(for: .reading) == .failed)
        #expect(await pool.failure(for: .reading) != nil)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 3)
        do {
            _ = try await WorkerFixture.collect(
                pool.synthesizer.synthesize(SynthesisRequest(text: "No more restarts.")))
            Issue.record("circuit breaker should refuse")
        } catch {
            #expect(error is SpeechError)
        }
        #expect(await pool.status(for: .reading) == .failed)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 3)
    }

    @Test("crash window uses the injected clock")
    func crashWindowClock() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let clock = TestMonotonicClock(1_000)
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: ["--crash-on-request", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"),
            clock: clock)
        try await pool.synthesizer.prepare()
        func crashingRequest(_ index: Int) async {
            do {
                _ = try await WorkerFixture.collect(
                    pool.synthesizer.synthesize(SynthesisRequest(text: "Crash \(index).")))
                Issue.record("request should fail after crash")
            } catch {
                #expect(error is SpeechError)
            }
        }
        await crashingRequest(0)
        await crashingRequest(1)
        clock.advance(by: 60_001)
        await crashingRequest(2)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 3)
        #expect(await pool.status(for: .reading) == .failed)
        await crashingRequest(3)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 4)
        await crashingRequest(4)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 5)
        #expect(await pool.status(for: .reading) == .failed)
        do {
            _ = try await WorkerFixture.collect(
                pool.synthesizer.synthesize(SynthesisRequest(text: "Circuit open.")))
            Issue.record("circuit breaker should refuse")
        } catch {
            #expect(error is SpeechError)
        }
        #expect(WorkerFixture.launchedPIDs(at: log).count == 5)
    }

    @Test("startup errors are reported and three startup crashes stop retries")
    func startupFailures() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let failing = try WorkerFixture.fakeLaunch("fake-reading", arguments: ["--fail-start"])
        let failingPool = SpeechEnginePool(
            reading: failing,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        do {
            try await failingPool.synthesizer.prepare()
            Issue.record("prepare should fail")
        } catch let error as SpeechError {
            #expect(error.errorDescription?.contains("Fake worker failed to start") == true)
        }
        #expect(await failingPool.status(for: .reading) == .failed)
        await failingPool.unload(reading: true, dictation: false)
        #expect(await failingPool.status(for: .reading) == .unloaded)

        let crashing = try WorkerFixture.fakeLaunch(
            "fake-reading", arguments: ["--crash-start", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: crashing,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        for _ in 0..<3 {
            do {
                try await pool.synthesizer.prepare()
                Issue.record("prepare should fail on crash")
            } catch {
                #expect(error is SpeechError)
            }
        }
        #expect(await pool.status(for: .reading) == .failed)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 3)
        do {
            try await pool.synthesizer.prepare()
            Issue.record("circuit breaker should refuse prepare")
        } catch {
            #expect(error is SpeechError)
        }
        #expect(WorkerFixture.launchedPIDs(at: log).count == 3)
    }

    @Test("missing executable fails the engine")
    func missingExecutable() async throws {
        let missing = URL(fileURLWithPath: "/nonexistent/ahampo-speech")
        let pool = SpeechEnginePool(
            reading: SpeechWorkerLaunch(executableURL: missing, arguments: []),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        do {
            try await pool.synthesizer.prepare()
            Issue.record("prepare should fail")
        } catch {
            #expect(error is SpeechError)
        }
        #expect(await pool.status(for: .reading) == .failed)
        await pool.shutdown()
    }

    @Test("unload selects engines and restarts cleanly")
    func selectiveUnloadAndRestart() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let readingLog = directory.appendingPathComponent("reading.log")
        let dictationLog = directory.appendingPathComponent("dictation.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading", arguments: ["--record-launch", readingLog.path]),
            dictation: try WorkerFixture.fakeLaunch(
                "fake-dictation", arguments: ["--record-launch", dictationLog.path]))
        await pool.unload(reading: true, dictation: true)
        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(await pool.status(for: .dictation) == .unloaded)
        try await pool.synthesizer.prepare()
        try await pool.transcriber.prepare()
        let readingPID = try #require(WorkerFixture.launchedPIDs(at: readingLog).first)
        let dictationPID = try #require(WorkerFixture.launchedPIDs(at: dictationLog).first)
        await pool.unload(reading: true, dictation: false)
        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(await pool.status(for: .dictation) == .ready)
        #expect(!WorkerFixture.processIsAlive(readingPID))
        #expect(WorkerFixture.processIsAlive(dictationPID))
        await pool.unload(reading: false, dictation: true)
        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(await pool.status(for: .dictation) == .unloaded)
        #expect(!WorkerFixture.processIsAlive(dictationPID))
        async let first: Void = pool.unload(reading: true, dictation: true)
        async let second: Void = pool.unload(reading: true, dictation: true)
        _ = await (first, second)
        #expect(await pool.status(for: .reading) == .unloaded)
        try await pool.synthesizer.prepare()
        #expect(await pool.status(for: .reading) == .ready)
        #expect(WorkerFixture.launchedPIDs(at: readingLog).count == 2)
        await pool.shutdown()
    }

    @Test("synthesize before prepare starts the worker")
    func synthesizeBeforePrepare() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        #expect(await pool.status(for: .reading) == .unloaded)
        let chunks = try await WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: "Direct start.")))
        #expect(!chunks.isEmpty)
        #expect(await pool.status(for: .reading) == .ready)
        await pool.shutdown()
    }

    @Test("failed half-way stream ends with an error and the next request works")
    func failedHalfway() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("midstream")
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: [
                "--error-after-first-chunk-once", marker.path, "--chunk-count", "3",
                "--samples-per-chunk", "400", "--chunk-delay-ms", "2",
                "--record-launch", log.path,
            ])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        var received = 0
        do {
            for try await _ in pool.synthesizer.synthesize(
                SynthesisRequest(text: "Fail halfway through."))
            {
                received += 1
            }
            Issue.record("stream should fail after the first chunk")
        } catch {
            #expect(error is SpeechError)
        }
        #expect(received == 1)
        #expect(await pool.status(for: .reading) == .ready)
        let chunks = try await WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: "Works now.")))
        #expect(chunks.count == 3)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("a request error is returned and the worker keeps serving")
    func requestErrorOnce() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("error-once")
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-dictation",
            arguments: ["--error-on-request-once", marker.path, "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: launch)
        try await pool.transcriber.prepare()
        do {
            _ = try await pool.transcriber.transcribe(
                TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600)))
            Issue.record("first transcription should fail")
        } catch {
            #expect(error is SpeechError)
        }
        #expect(await pool.status(for: .dictation) == .ready)
        let result = try await pool.transcriber.transcribe(
            TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600)))
        #expect(result == FakeSpeechTranscriber.defaultResult)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("invalid audio sample rate fails without killing the worker")
    func invalidSampleRate() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: try WorkerFixture.fakeLaunch(
                "fake-dictation", arguments: ["--record-launch", log.path]))
        try await pool.transcriber.prepare()
        do {
            _ = try await pool.transcriber.transcribe(
                TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600), sampleRate: 48_000))
            Issue.record("bad sample rate should fail")
        } catch let error as SpeechError {
            #expect(error == .invalidSampleRate(expected: 16_000, actual: 48_000))
        }
        #expect(await pool.status(for: .dictation) == .ready)
        let result = try await pool.transcriber.transcribe(
            TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600)))
        #expect(result == FakeSpeechTranscriber.defaultResult)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("late frames of a cancelled request are dropped")
    func lateFramesDropped() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: [
                "--chunk-count", "20", "--samples-per-chunk", "240", "--chunk-delay-ms", "10",
                "--ignore-cancel", "--record-launch", log.path,
            ])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        let firstText = "The first request is long enough to cancel."
        var firstStream: AsyncThrowingStream<SpeechAudioChunk, Error>? =
            pool.synthesizer.synthesize(SynthesisRequest(text: firstText))
        var firstChunks = 0
        if let stream = firstStream {
            for try await _ in stream {
                firstChunks += 1
                break
            }
        }
        firstStream = nil
        #expect(firstChunks == 1)
        try await Task.sleep(nanoseconds: 350_000_000)
        let secondText = "Second request."
        let chunks = try await WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: secondText)))
        #expect(!chunks.isEmpty)
        let words = chunks.flatMap(\.words)
        #expect(!words.isEmpty)
        #expect(
            words.allSatisfy { word in
                word.range.substring(in: secondText) == word.text
            })
        #expect(await pool.status(for: .reading) == .ready)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("two requests at once both finish with their own frames")
    func concurrentRequests() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading",
                arguments: [
                    "--chunk-count", "2", "--samples-per-chunk", "240", "--chunk-delay-ms", "10",
                ]),
            dictation: try WorkerFixture.fakeLaunch(
                "fake-dictation", arguments: ["--transcription-delay-ms", "20"]))
        try await pool.synthesizer.prepare()
        let alphaText = "Alpha request."
        let betaText = "Beta request."
        async let alpha = WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: alphaText)))
        async let beta = WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: betaText)))
        let (alphaChunks, betaChunks) = try await (alpha, beta)
        #expect(!alphaChunks.isEmpty)
        #expect(!betaChunks.isEmpty)
        #expect(
            alphaChunks.flatMap(\.words).allSatisfy {
                $0.range.substring(in: alphaText) == $0.text
            })
        #expect(
            betaChunks.flatMap(\.words).allSatisfy {
                $0.range.substring(in: betaText) == $0.text
            })

        try await pool.transcriber.prepare()
        let request = TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600))
        async let firstResult = pool.transcriber.transcribe(request)
        async let secondResult = pool.transcriber.transcribe(request)
        let results = try await (firstResult, secondResult)
        #expect(results.0 == FakeSpeechTranscriber.defaultResult)
        #expect(results.1 == FakeSpeechTranscriber.defaultResult)
        #expect(await pool.status(for: .reading) == .ready)
        #expect(await pool.status(for: .dictation) == .ready)
        await pool.shutdown()
    }

    @Test("stopping while a transcription waits ends it with an error")
    func stopWhileTranscriptionWaiting() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-dictation",
            arguments: ["--transcription-delay-ms", "5000", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: launch)
        try await pool.transcriber.prepare()
        let pid = try #require(WorkerFixture.launchedPIDs(at: log).first)
        let request = Task {
            try await pool.transcriber.transcribe(
                TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600)))
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        let start = ContinuousClock.now
        await pool.unload(reading: false, dictation: true)
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(elapsed < WorkerFixture.timingLimit(0.5))
        #expect(!WorkerFixture.processIsAlive(pid))
        #expect(await pool.status(for: .dictation) == .unloaded)
        let result = await request.result
        #expect(throws: SpeechError.self) {
            try result.get()
        }
    }

    @Test("preparation failure reports failed without spawning and can retry")
    func preparationFailureRetries() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let failed = TestBox<Bool>(false)
        let launch = SpeechWorkerLaunch(
            executableURL: try WorkerFixture.requireWorker(),
            arguments: ["fake-reading", "--record-launch", log.path],
            preparation: {
                if !failed.get() {
                    failed.set(true)
                    throw SpeechError.missingAssets(["manifest.json"])
                }
            })
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        do {
            try await pool.synthesizer.prepare()
            Issue.record("first prepare should fail")
        } catch let error as SpeechError {
            #expect(error == .missingAssets(["manifest.json"]))
        }
        #expect(await pool.status(for: .reading) == .failed)
        #expect(WorkerFixture.launchedPIDs(at: log).isEmpty)
        try await pool.synthesizer.prepare()
        #expect(await pool.status(for: .reading) == .ready)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("cancelling a transcription returns CancellationError and keeps the worker")
    func cancelTranscription() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: try WorkerFixture.fakeLaunch(
                "fake-dictation",
                arguments: ["--transcription-delay-ms", "200", "--record-launch", log.path]))
        try await pool.transcriber.prepare()
        let request = TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600))
        let task = Task { try await pool.transcriber.transcribe(request) }
        try await Task.sleep(nanoseconds: 30_000_000)
        let start = ContinuousClock.now
        task.cancel()
        var cancelled = false
        do {
            _ = try await task.value
            Issue.record("transcription should have been cancelled")
        } catch is CancellationError {
            cancelled = true
        } catch {
            Issue.record("unexpected error \(error)")
        }
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(cancelled)
        #expect(elapsed < WorkerFixture.timingLimit(0.2))
        #expect(await pool.status(for: .dictation) == .ready)
        let result = try await pool.transcriber.transcribe(request)
        #expect(result == FakeSpeechTranscriber.defaultResult)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("chunks stream before the worker finishes the whole request")
    func streamingArrival() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading",
                arguments: [
                    "--chunk-count", "5", "--samples-per-chunk", "240", "--chunk-delay-ms", "80",
                    "--record-launch", directory.appendingPathComponent("launch.log").path,
                ]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        try await pool.synthesizer.prepare()
        let start = ContinuousClock.now
        var firstChunkTime: Double?
        var allChunks: [SpeechAudioChunk] = []
        for try await chunk in pool.synthesizer.synthesize(
            SynthesisRequest(text: "Stream as it is made."))
        {
            if firstChunkTime == nil {
                firstChunkTime = WorkerFixture.seconds(ContinuousClock.now - start)
            }
            allChunks.append(chunk)
        }
        let total = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(allChunks.count == 5)
        #expect(try #require(firstChunkTime) < WorkerFixture.timingLimit(0.25))
        #expect(total > 0.3)
        await pool.shutdown()
    }
}
