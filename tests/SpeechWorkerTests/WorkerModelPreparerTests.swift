import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Worker model preparer", .serialized)
struct WorkerModelPreparerTests {
    static func fakePreparer(
        _ arguments: [String],
        readyTimeout: Duration = .seconds(10),
        stopTimeout: Duration = .seconds(2)
    ) throws -> WorkerModelPreparer {
        WorkerModelPreparer(
            executableURL: try WorkerFixture.requireWorker(),
            arguments: { _, _ in arguments },
            readyTimeout: readyTimeout,
            stopTimeout: stopTimeout)
    }

    static func deadPIDs(at marker: URL) -> Bool {
        let pids = WorkerFixture.launchedPIDs(at: marker)
        return !pids.isEmpty && pids.allSatisfy { !WorkerFixture.processIsAlive($0) }
    }

    @Test("A worker is started, brought to ready and stopped")
    func preparesAndStops() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("launch.txt")
        let preparer = try Self.fakePreparer([
            "fake-reading", "--record-launch", marker.path,
        ])
        try await preparer.prepare(.reading, directory: directory)
        #expect(WorkerFixture.launchedPIDs(at: marker).count == 1)
        #expect(Self.deadPIDs(at: marker))
    }

    @Test("A worker that crashes ends in a clear error with no process left")
    func crashEndsInError() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("launch.txt")
        let preparer = try Self.fakePreparer([
            "fake-reading", "--crash-start", "--record-launch", marker.path,
        ])
        do {
            try await preparer.prepare(.reading, directory: directory)
            Issue.record("a crashing worker must not report success")
        } catch let error as ModelLibraryError {
            guard case .preparationFailed(let message) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
            #expect(!message.isEmpty)
        }
        #expect(Self.deadPIDs(at: marker))
    }

    @Test("A worker that reports an error frame ends in a clear error")
    func errorFrameEndsInError() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("launch.txt")
        let preparer = try Self.fakePreparer([
            "fake-reading", "--fail-start", "--record-launch", marker.path,
        ])
        do {
            try await preparer.prepare(.reading, directory: directory)
            Issue.record("a worker error frame must not report success")
        } catch let error as ModelLibraryError {
            guard case .preparationFailed(let message) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
            #expect(message.contains("Fake worker failed to start"))
        }
        #expect(Self.deadPIDs(at: marker))
    }

    @Test("A worker that hangs is stopped after the timeout")
    func hangEndsInError() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("launch.txt")
        let preparer = try Self.fakePreparer(
            ["fake-reading", "--hang-start", "--record-launch", marker.path],
            readyTimeout: .milliseconds(300),
            stopTimeout: .milliseconds(500))
        do {
            try await preparer.prepare(.reading, directory: directory)
            Issue.record("a hanging worker must not report success")
        } catch let error as ModelLibraryError {
            guard case .preparationFailed(let message) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
            #expect(message.contains("ready"))
        }
        #expect(Self.deadPIDs(at: marker))
    }

    @Test("Cancelling preparation stops the worker and throws CancellationError")
    func cancelStopsWorker() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("launch.txt")
        let preparer = try Self.fakePreparer([
            "fake-reading", "--delay-ready", "5000", "--record-launch", marker.path,
        ])
        let task = Task {
            try await preparer.prepare(.reading, directory: directory)
        }
        #expect(await WorkerFixture.waitForCondition {
            !WorkerFixture.launchedPIDs(at: marker).isEmpty
        })
        task.cancel()
        do {
            try await task.value
            Issue.record("cancelled preparation must not report success")
        } catch is CancellationError {
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect(Self.deadPIDs(at: marker))
    }

    static func poolLaunch(
        preparer: WorkerModelPreparer,
        gate: TestGate? = nil,
        starts: TestBox<Int>
    ) throws -> SpeechWorkerLaunch {
        try WorkerFixture.fakeLaunch(
            "fake-reading",
            arguments: ["--delay-ready", "20"],
            preparation: {
                starts.mutate { $0 += 1 }
                if let gate {
                    await gate.enter()
                }
                try await preparer.prepare(.reading, directory: FileManager.default.temporaryDirectory)
            })
    }

    @Test("A pool start runs preparation first, and a start while preparing waits for it")
    func poolCoalescesStartWhilePreparing() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("launch.txt")
        let preparer = try Self.fakePreparer([
            "fake-reading", "--record-launch", marker.path,
        ])
        let gate = TestGate()
        let starts = TestBox(0)
        let launch = try Self.poolLaunch(preparer: preparer, gate: gate, starts: starts)
        let pool = SpeechEnginePool(reading: launch, dictation: launch)
        let first = Task { try await pool.synthesizer.prepare() }
        await gate.waitUntilEntered()
        let second = Task { try await pool.synthesizer.prepare() }
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(starts.get() == 1)
        await gate.release()
        try await first.value
        try await second.value
        #expect(starts.get() == 1)
        await pool.shutdown()
        #expect(Self.deadPIDs(at: marker))
    }

    @Test("Cancelling a pool caller during preparation cancels only that caller until shutdown")
    func poolCancelDuringPreparation() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("launch.txt")
        let preparer = try Self.fakePreparer([
            "fake-reading", "--delay-ready", "5000", "--record-launch", marker.path,
        ])
        let starts = TestBox(0)
        let launch = try Self.poolLaunch(preparer: preparer, starts: starts)
        let pool = SpeechEnginePool(reading: launch, dictation: launch)
        let task = Task { try await pool.synthesizer.prepare() }
        #expect(await WorkerFixture.waitForCondition {
            !WorkerFixture.launchedPIDs(at: marker).isEmpty
        })
        task.cancel()
        do {
            try await task.value
            Issue.record("a cancelled start must not succeed")
        } catch {
        }
        await pool.shutdown()
        #expect(await WorkerFixture.waitForCondition {
            Self.deadPIDs(at: marker)
        })
    }

    @Test("Unloading during preparation ends the start without leaving a worker")
    func poolUnloadDuringPreparation() async throws {
        let directory = try WorkerFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("launch.txt")
        let preparer = try Self.fakePreparer([
            "fake-reading", "--delay-ready", "300", "--record-launch", marker.path,
        ])
        let starts = TestBox(0)
        let launch = try Self.poolLaunch(preparer: preparer, starts: starts)
        let pool = SpeechEnginePool(reading: launch, dictation: launch)
        let task = Task { try await pool.synthesizer.prepare() }
        #expect(await WorkerFixture.waitForCondition {
            !WorkerFixture.launchedPIDs(at: marker).isEmpty
        })
        await pool.unload(reading: true, dictation: true)
        do {
            try await task.value
            Issue.record("an unloaded start must not succeed")
        } catch {
        }
        #expect(await WorkerFixture.waitForCondition {
            Self.deadPIDs(at: marker)
        })
        await pool.shutdown()
    }
}
