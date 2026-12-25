import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("SpeechWorker Audit Fixes", .serialized)
struct SpeechWorkerAuditFixTests {
    @Test("hung startup times out, kills worker, and next request succeeds on new worker")
    func hungStartupTimesOut() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading", arguments: ["--hang-start", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"),
            timeouts: SpeechWorkerTimeouts(startupSeconds: 0.6))
        defer { Task { await pool.shutdown() } }

        do {
            try await pool.synthesizer.prepare()
            Issue.record("hung startup should time out")
        } catch let error as SpeechError {
            guard case .engineFailure = error else {
                Issue.record("unexpected speech error \(error)")
                return
            }
        }

        let pids = WorkerFixture.launchedPIDs(at: log)
        #expect(pids.count == 1)
        if let pid = pids.first {
            #expect(await WorkerFixture.waitForCondition { !WorkerFixture.processIsAlive(pid) })
        }
        #expect(await pool.status(for: .reading) == .failed)

        let next = Task { try await pool.synthesizer.prepare() }
        #expect(await WorkerFixture.waitForCondition {
            WorkerFixture.launchedPIDs(at: log).count == 2
        })
        await pool.unload(reading: true, dictation: false)
        _ = try? await next.value
    }

    @Test("a slow first start below the limit still succeeds")
    func slowStartBelowLimitSucceeds() async throws {
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading", arguments: ["--delay-ready", "300"]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"),
            timeouts: SpeechWorkerTimeouts(startupSeconds: 2))
        defer { Task { await pool.shutdown() } }

        try await pool.synthesizer.prepare()
        #expect(await pool.status(for: .reading) == .ready)
    }

    @Test("the transcription limit is 60 s plus twice the audio")
    func transcriptionLimitFormula() {
        let timeouts = SpeechWorkerTimeouts()
        #expect(timeouts.transcriptionTimeoutSeconds(sampleCount: 0, sampleRate: 16_000) == 60)
        #expect(timeouts.transcriptionTimeoutSeconds(sampleCount: 16_000, sampleRate: 16_000) == 62)
        #expect(timeouts.transcriptionTimeoutSeconds(sampleCount: 48_000, sampleRate: 16_000) == 66)
    }

    @Test("hung transcription times out, kills worker, and next request starts new worker")
    func hungTranscriptionTimesOut() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-dictation", arguments: ["--hang-request", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: launch,
            timeouts: SpeechWorkerTimeouts(
                transcriptionBaseSeconds: 0.15,
                transcriptionAudioMultiplier: 0.0))
        defer { Task { await pool.shutdown() } }

        do {
            _ = try await pool.transcriber.transcribe(
                TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600), sampleRate: 16_000))
            Issue.record("hung transcription should time out")
        } catch let error as SpeechError {
            guard case .engineFailure = error else {
                Issue.record("unexpected speech error \(error)")
                return
            }
        }

        let firstPIDs = WorkerFixture.launchedPIDs(at: log)
        #expect(firstPIDs.count == 1)
        #expect(await WorkerFixture.waitForCondition { !WorkerFixture.processIsAlive(firstPIDs[0]) })

        let nextTask = Task {
            try await pool.transcriber.transcribe(
                TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600), sampleRate: 16_000))
        }
        #expect(await WorkerFixture.waitForCondition {
            WorkerFixture.launchedPIDs(at: log).count == 2
        })
        nextTask.cancel()
        _ = try? await nextTask.value
        await pool.shutdown()
    }

    @Test("hung reading segment times out while multi-chunk reading exceeding limit succeeds")
    func readingSegmentTimeout() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let hungPool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading", arguments: ["--hang-request", "--record-launch", log.path]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"),
            timeouts: SpeechWorkerTimeouts(readingSegmentSeconds: 0.15))
        defer { Task { await hungPool.shutdown() } }

        do {
            for try await _ in hungPool.synthesizer.synthesize(SynthesisRequest(text: "Hello")) {}
            Issue.record("hung reading should time out")
        } catch let error as SpeechError {
            guard case .engineFailure = error else {
                Issue.record("unexpected speech error \(error)")
                return
            }
        }
        let pids = WorkerFixture.launchedPIDs(at: log)
        #expect(pids.count == 1)
        #expect(await WorkerFixture.waitForCondition { !WorkerFixture.processIsAlive(pids[0]) })

        let streamingPool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch(
                "fake-reading", arguments: ["--chunk-count", "4", "--chunk-delay-ms", "80"]),
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"),
            timeouts: SpeechWorkerTimeouts(readingSegmentSeconds: 0.25))
        defer { Task { await streamingPool.shutdown() } }

        var count = 0
        for try await _ in streamingPool.synthesizer.synthesize(SynthesisRequest(text: "One two three four.")) {
            count += 1
        }
        #expect(count == 4)
        await streamingPool.shutdown()
    }

    @Test("cancelling first request during startup lets start finish for next request")
    func cancelledPreviewDoesNotAbortStart() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let pool = SpeechEnginePool(
            reading: try WorkerFixture.fakeLaunch("fake-reading"),
            dictation: try WorkerFixture.fakeLaunch(
                "fake-dictation", arguments: ["--delay-ready", "250", "--record-launch", log.path]))
        defer { Task { await pool.shutdown() } }

        let preview = Task {
            try await pool.transcriber.transcribe(
                TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600), sampleRate: 16_000))
        }
        #expect(await WorkerFixture.waitForCondition {
            !WorkerFixture.launchedPIDs(at: log).isEmpty
        })
        preview.cancel()
        do {
            _ = try await preview.value
            Issue.record("cancelled preview should throw CancellationError")
        } catch is CancellationError {
        }

        let finalResult = try await pool.transcriber.transcribe(
            TranscriptionRequest(samples: [Float](repeating: 0.1, count: 1600), sampleRate: 16_000))
        #expect(!finalResult.text.isEmpty)
        #expect(WorkerFixture.launchedPIDs(at: log).count == 1)
        await pool.shutdown()
    }
}
