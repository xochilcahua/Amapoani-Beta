import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniFeatures

@Suite("Retry reset second audit")
@MainActor
struct RetryResetSecondAuditTests {
    private func failedKeptRecording(_ harness: ShellHarness) async throws -> SpeechTaskID {
        harness.shell.start()
        harness.shell.handle(.startDictation)
        let taskID = try #require(harness.dictation.started.first).taskID
        harness.shell.handle(.finishDictation)
        harness.dictation.emit(.failed(taskID: taskID, message: "First failure", recordingKept: true))
        await harness.waitUntil { harness.dictation.retried.count == 1 }
        harness.dictation.emit(.failed(taskID: taskID, message: "Second failure", recordingKept: true))
        #expect(harness.store.state.phase == .failed)
        return taskID
    }

    @Test("Pressing Retry resets the Dictation engine once before retrying")
    func manualRetryResetsTheEngine() async throws {
        let harness = ShellHarness()
        let taskID = try await failedKeptRecording(harness)

        harness.shell.handle(.retryDictation)

        await harness.waitUntil { harness.dictation.retried.count == 2 }
        #expect(harness.workers.resetCalls == [.dictation])
        #expect(harness.dictation.retried == [taskID, taskID])
    }

    @Test("The automatic retry does not reset the engine")
    func automaticRetryDoesNotReset() async throws {
        let harness = ShellHarness()
        harness.shell.start()
        harness.shell.handle(.startDictation)
        let taskID = try #require(harness.dictation.started.first).taskID
        harness.shell.handle(.finishDictation)

        harness.dictation.emit(.failed(taskID: taskID, message: "First failure", recordingKept: true))

        await harness.waitUntil { harness.dictation.retried.count == 1 }
        #expect(harness.workers.resetCalls.isEmpty)
    }
}
