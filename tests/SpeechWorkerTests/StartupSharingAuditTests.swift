import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Startup sharing audit", .serialized)
struct StartupSharingAuditTests {
    @Test("Cancelling one request keeps the start another waits for")
    func cancelledRequestKeepsSharedStart() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("launch.log")
        let launch = try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: ["--delay-ready", "400", "--record-launch", log.path])
        let pool = SpeechEnginePool(
            reading: launch,
            dictation: try WorkerFixture.fakeLaunch("fake-dictation"))

        let first = Task { try await pool.synthesizer.prepare() }
        let spawned = await WorkerFixture.waitForCondition(timeoutNanoseconds: 2_000_000_000) {
            !WorkerFixture.launchedPIDs(at: log).isEmpty
        }
        #expect(spawned)
        let pid = try #require(WorkerFixture.launchedPIDs(at: log).first)

        let second = Task { try await pool.synthesizer.prepare() }
        try await Task.sleep(nanoseconds: 100_000_000)
        first.cancel()

        do {
            try await first.value
            Issue.record("the cancelled request should not succeed")
        } catch is CancellationError {
        }
        try await second.value

        #expect(await pool.status(for: .reading) == .ready)
        #expect(WorkerFixture.launchedPIDs(at: log) == [pid])
        #expect(WorkerFixture.processIsAlive(pid))

        let chunks = try await WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: "Shared start.")))
        #expect(!chunks.isEmpty)
        #expect(WorkerFixture.launchedPIDs(at: log) == [pid])
        await pool.shutdown()
    }
}
