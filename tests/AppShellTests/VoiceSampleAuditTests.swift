import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

@Suite("Voice sample audit")
@MainActor
struct VoiceSampleAuditTests {
    @Test("A voice sample leaves a recording dictation alone")
    func sampleDoesNotCancelDictation() throws {
        let harness = ShellHarness()
        harness.shell.start()
        harness.capsule.isKeyWindow = true
        harness.shell.handle(.startDictation)
        let taskID = try #require(harness.dictation.started.first).taskID
        let before = harness.store.state

        harness.shell.handle(.cancelSpeechTask)

        #expect(harness.dictation.cancelled.isEmpty)
        #expect(harness.store.state.activity == before.activity)
        #expect(harness.store.state.dictation == before.dictation)
        #expect(harness.store.state.activeTaskID == taskID)
    }

    @Test("A voice sample still stops a reading")
    func sampleStopsReading() throws {
        let harness = ShellHarness()
        harness.shell.start()

        let result = harness.shell.handleServiceRead(text: "Read this before the sample.")
        #expect(result == nil)
        #expect(harness.reading.started.count == 1)

        harness.shell.handle(.cancelSpeechTask)

        #expect(harness.reading.stopped.count == 1)
    }
}
