import Foundation
import Testing
@testable import AmapoaniSpeech

private func waitForPoolStatus(
    _ pool: SpeechEnginePool,
    _ role: SpeechWorkerRole,
    _ expected: SpeechEngineStatus,
    timeoutSeconds: Double
) async -> Bool {
    let scaled = timeoutSeconds * WorkerFixture.timeoutScale
    let deadline = ContinuousClock.now + .nanoseconds(Int64(scaled * 1_000_000_000))
    while ContinuousClock.now < deadline {
        if await pool.status(for: role) == expected { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return await pool.status(for: role) == expected
}

private func waitForLaunch(in file: URL, timeoutSeconds: Double = 2) async -> pid_t? {
    let ok = await WorkerFixture.waitForCondition(
        timeoutNanoseconds: UInt64(timeoutSeconds * 1_000_000_000)
    ) {
        !WorkerFixture.launchedPIDs(at: file).isEmpty
    }
    return ok ? WorkerFixture.launchedPIDs(at: file).first : nil
}

@Suite("Review round two", .serialized)
struct ReviewRound2Tests {
    @Test("Fake synthesizer waits for its consumer without dropping audio")
    func fakeSynthesizerWaitsForConsumer() async throws {
        let fake = FakeSpeechSynthesizer(chunkCount: 120, samplesPerChunk: 24000)
        let text = "one two three four"
        var stream: AsyncThrowingStream<SpeechAudioChunk, Error>? =
            fake.synthesize(SynthesisRequest(text: text))
        var iterator = stream!.makeAsyncIterator()
        let first = try #require(try await iterator.next())
        #expect(first.samples.count == 24000)
        try await Task.sleep(nanoseconds: 150_000_000)
        let producedWhileHeld = await fake.producedChunks
        #expect(producedWhileHeld <= 12)
        var chunks = [first]
        var previousEnd = first.startTime + first.duration
        while let chunk = try await iterator.next() {
            chunks.append(chunk)
            #expect(abs(chunk.startTime - previousEnd) < 0.0001)
            previousEnd = chunk.startTime + chunk.duration
        }
        #expect(chunks.count == 120)
        #expect(await fake.producedChunks == 120)
        stream = nil
    }

    @Test("Fake cancellation while waiting ends the producer at once")
    func fakeCancellationWhileWaiting() async throws {
        let fake = FakeSpeechSynthesizer(chunkCount: 1000, samplesPerChunk: 24000)
        var stream: AsyncThrowingStream<SpeechAudioChunk, Error>? =
            fake.synthesize(SynthesisRequest(text: "held"))
        if let current = stream {
            for try await _ in current {
                break
            }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let produced = await fake.producedChunks
        #expect(produced <= 12)
        let start = ContinuousClock.now
        stream = nil
        var cancelled = false
        let deadline = ContinuousClock.now
            + .nanoseconds(Int64(WorkerFixture.timingLimit(0.5) * 1_000_000_000))
        while ContinuousClock.now < deadline {
            if await fake.cancelCount >= 1 {
                cancelled = true
                break
            }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        let elapsed = WorkerFixture.seconds(ContinuousClock.now - start)
        #expect(cancelled)
        #expect(elapsed < WorkerFixture.timingLimit(0.5))
        let after = await fake.producedChunks
        #expect(after - produced <= 1)
    }

    @Test("Worker memory stays bounded with a held consumer on 100,000 characters")
    func workerMemoryStaysBoundedWithHeldConsumer() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading",
                arguments: [
                    "--chunk-count", "400", "--samples-per-chunk", "24000",
                    "--record-launch", log.path,
                ]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        defer { Task { await pool.shutdown() } }
        try await pool.synthesizer.prepare()
        let workerPID = try #require(WorkerFixture.launchedPIDs(at: log).first)
        let baseline = processResidentMB(workerPID)
        var text = ""
        let unit = "The quick brown fox jumps over the lazy dog. "
        while text.utf16.count < 100_000 {
            text += unit
        }
        var stream: AsyncThrowingStream<SpeechAudioChunk, Error>? =
            pool.synthesizer.synthesize(SynthesisRequest(text: text))
        if let current = stream {
            for try await _ in current {
                break
            }
        }
        try await Task.sleep(nanoseconds: 600_000_000)
        let held = processResidentMB(workerPID)
        let delta = held - baseline
        if ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MEASURE"] == "1" {
            print(String(format: "MEASURE held_consumer_100k_worker_delta_mb=%.1f", delta))
        }
        let limit = WorkerFixture.isThreadSanitized ? 200.0 : 12.0
        #expect(delta < limit)
        stream = nil
        await pool.shutdown()
    }

    @Test("resetFailure recovers from pre-flight loading when called twice at once")
    func resetFailureLoadingPreflight() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = SpeechWorkerLaunch(
            executableURL: try WorkerFixture.requireWorker(),
            arguments: ["fake-reading", "--record-launch", log.path],
            preparation: {
                try? await Task.sleep(nanoseconds: 300_000_000)
            })
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        defer { Task { await pool.shutdown() } }
        let first = Task { () -> String in
            do {
                try await pool.synthesizer.prepare()
                return "ok"
            } catch {
                return "error"
            }
        }
        #expect(await waitForPoolStatus(pool, .reading, .loading, timeoutSeconds: 1))
        async let resetOne: Void = pool.resetFailure(for: .reading)
        async let resetTwo: Void = pool.resetFailure(for: .reading)
        _ = await (resetOne, resetTwo)
        #expect(await pool.status(for: .reading) == .unloaded)
        let firstResult = await first.value
        #expect(firstResult != "ok")
        let second = Task { () -> String in
            do {
                try await pool.synthesizer.prepare()
                return "ok"
            } catch {
                return "error"
            }
        }
        let ready = await waitForPoolStatus(pool, .reading, .ready, timeoutSeconds: 1)
        if ready {
            #expect(await second.value == "ok")
        } else {
            second.cancel()
            _ = await second.value
        }
        #expect(ready)
        await pool.shutdown()
    }

    @Test("resetFailure during spawned loading stops the worker")
    func resetFailureLoadingSpawned() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading", arguments: ["--delay-ready", "2000", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        defer { Task { await pool.shutdown() } }
        let prepare = Task { try await pool.synthesizer.prepare() }
        let pid = try #require(await waitForLaunch(in: log))
        #expect(await waitForPoolStatus(pool, .reading, .loading, timeoutSeconds: 1))
        async let resetOne: Void = pool.resetFailure(for: .reading)
        async let resetTwo: Void = pool.resetFailure(for: .reading)
        _ = await (resetOne, resetTwo)
        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(!WorkerFixture.processIsAlive(pid))
        prepare.cancel()
        _ = try? await prepare.value
        await pool.shutdown()
    }

    @Test("resetFailure in unloaded state is safe twice at once")
    func resetFailureUnloaded() async throws {
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        defer { Task { await pool.shutdown() } }
        async let one: Void = pool.resetFailure(for: .reading)
        async let two: Void = pool.resetFailure(for: .reading)
        _ = await (one, two)
        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(await pool.failure(for: .reading) == nil)
        try await pool.synthesizer.prepare()
        #expect(await pool.status(for: .reading) == .ready)
        await pool.shutdown()
    }

    @Test("resetFailure in ready state keeps the worker and is safe twice")
    func resetFailureReady() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading", arguments: ["--record-launch", log.path]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        defer { Task { await pool.shutdown() } }
        try await pool.synthesizer.prepare()
        let pid = try #require(WorkerFixture.launchedPIDs(at: log).first)
        async let one: Void = pool.resetFailure(for: .reading)
        async let two: Void = pool.resetFailure(for: .reading)
        _ = await (one, two)
        #expect(await pool.status(for: .reading) == .ready)
        #expect(WorkerFixture.processIsAlive(pid))
        let chunks = try await WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: "Still ready.")))
        #expect(!chunks.isEmpty)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }

    @Test("resetFailure in failed state opens the circuit when called twice")
    func resetFailureFailedTwice() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading",
                arguments: ["--crash-on-request", "--record-launch", log.path]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
        defer { Task { await pool.shutdown() } }
        try await pool.synthesizer.prepare()
        for index in 0..<3 {
            do {
                _ = try await WorkerFixture.collect(
                    pool.synthesizer.synthesize(SynthesisRequest(text: "Crash \(index).")))
                Issue.record("crash request should fail")
            } catch {
                #expect(error is SpeechError)
            }
        }
        #expect(await pool.status(for: .reading) == .failed)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 3)
        async let one: Void = pool.resetFailure(for: .reading)
        async let two: Void = pool.resetFailure(for: .reading)
        _ = await (one, two)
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
}
