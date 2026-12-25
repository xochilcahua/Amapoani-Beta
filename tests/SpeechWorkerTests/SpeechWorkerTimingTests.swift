import Foundation
import Testing
@testable import AmapoaniSpeech

private func timingMedian(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    return sorted[sorted.count / 2]
}

private func timingFirstChunk(
    _ synthesizer: any SpeechSynthesizer,
    text: String
) async throws -> Double {
    let start = ContinuousClock.now
    var first: Double?
    for try await chunk in synthesizer.synthesize(SynthesisRequest(text: text)) {
        if first == nil, !chunk.samples.isEmpty {
            first = WorkerFixture.seconds(ContinuousClock.now - start)
        }
    }
    guard let first else {
        throw WorkerTestFailure.worker("no chunk produced")
    }
    return first
}

@Suite("Worker timing measurements", .serialized)
struct SpeechWorkerTimingTests {
    private static var measureEnabled: Bool {
        ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MEASURE"] == "1"
    }

    @Test(
        "Measure hung worker stop latency",
        .enabled(if: measureEnabled, "AMAPOANI_SPEECH_MEASURE is not set")
    )
    func hungWorkerStopTiming() async throws {
        let directory = try WorkerFixture.temporaryDirectory(prefix: "amapoani-timing")
        defer { try? FileManager.default.removeItem(at: directory) }
        var times: [Double] = []
        for index in 0..<9 {
            let log = directory.appendingPathComponent("launch-\(index).log")
            let launch = try WorkerFixture.fakeLaunch(
                "fake-reading",
                arguments: ["--hang-start", "--ignore-sigterm", "--record-launch", log.path])
            let pool = SpeechEnginePool(
                reading: launch,
                dictation: try WorkerFixture.fakeLaunch("fake-dictation"))
            let prepare = Task { try await pool.synthesizer.prepare() }
            var pid: pid_t?
            let deadline = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < deadline {
                if let found = WorkerFixture.launchedPIDs(at: log).first {
                    pid = found
                    break
                }
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            let workerPID = try #require(pid)
            while await pool.status(for: .reading) != .loading {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            let start = ContinuousClock.now
            await pool.unload(reading: true, dictation: false)
            let elapsed = WorkerFixture.seconds(ContinuousClock.now - start) * 1000
            #expect(!WorkerFixture.processIsAlive(workerPID))
            times.append(elapsed)
            prepare.cancel()
            _ = try? await prepare.value
        }
        let median = timingMedian(times)
        let maximum = times.max() ?? 0
        print(
            String(
                format: "MEASURE hung_worker_stop_median_ms=%.1f hung_worker_stop_max_ms=%.1f",
                median, maximum))
    }

    @Test(
        "Measure first sound process boundary latency",
        .enabled(
            if: measureEnabled && WorkerFixture.kokoroDirectory != nil,
            "AMAPOANI_SPEECH_MEASURE is not set or models are missing")
    )
    func firstSoundBoundaryTiming() async throws {
        let kokoro = try #require(WorkerFixture.kokoroDirectory)
        let executable = try WorkerFixture.requireWorker()
        let direct = KokoroSpeechSynthesizer(assetsDirectory: kokoro)
        try await direct.prepare()
        let pool = SpeechEnginePool(
            reading: .reading(executableURL: executable, modelsDirectory: kokoro),
            dictation: .dictation(executableURL: executable, modelsDirectory: kokoro))
        try await pool.synthesizer.prepare()
        let text = "The quick brown fox jumps over the lazy dog."
        _ = try await timingFirstChunk(direct, text: text)
        _ = try await timingFirstChunk(pool.synthesizer, text: text)
        var directTimes: [Double] = []
        var workerTimes: [Double] = []
        for index in 0..<9 {
            if index % 2 == 0 {
                directTimes.append(try await timingFirstChunk(direct, text: text))
                workerTimes.append(try await timingFirstChunk(pool.synthesizer, text: text))
            } else {
                workerTimes.append(try await timingFirstChunk(pool.synthesizer, text: text))
                directTimes.append(try await timingFirstChunk(direct, text: text))
            }
        }
        let directMedian = timingMedian(directTimes) * 1000
        let workerMedian = timingMedian(workerTimes) * 1000
        print(
            String(
                format:
                    "MEASURE first_sound_direct_median_ms=%.1f first_sound_worker_median_ms=%.1f process_boundary_overhead_median_ms=%.1f",
                directMedian, workerMedian, workerMedian - directMedian))
        await pool.shutdown()
    }
}
