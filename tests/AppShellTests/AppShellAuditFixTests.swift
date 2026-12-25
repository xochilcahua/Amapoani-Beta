import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniFeatures

@MainActor
@Test func hidingClearsMessagesAndPreservesFailedRecordingForRetry() throws {
    let harness = ShellHarness()
    harness.shell.start()
    harness.shell.handle(.showCapsule)
    harness.shell.handle(.pasteDraft)
    let waited = harness.shell.store.state.isVisible
    #expect(waited)

    harness.shell.store.apply(.setMessage("Persistent warning"))
    #expect(harness.shell.store.state.message == "Persistent warning")
    harness.shell.handle(.hide)
    #expect(!harness.shell.store.state.isVisible)
    #expect(harness.shell.store.state.message.isEmpty)
    harness.shell.handle(.showCapsule)
    #expect(harness.shell.store.state.message.isEmpty)

    harness.shell.handle(.startDictation)
    let taskID = try #require(harness.shell.store.state.activeTaskID)
    harness.shell.handle(.finishDictation)
    harness.dictation.emit(.failed(taskID: taskID, message: "Engine failed", recordingKept: true))
    harness.dictation.emit(.failed(taskID: taskID, message: "Engine failed", recordingKept: true))
    #expect(harness.shell.store.state.phase == .failed)
    #expect(harness.shell.store.state.viewState.isEnabled(.retry))
    #expect(harness.shell.store.state.viewState.isEnabled(.discard))

    harness.shell.handle(.hide)
    harness.shell.handle(.showCapsule)
    #expect(harness.shell.store.state.phase == .failed)
    #expect(harness.shell.store.state.viewState.isEnabled(.retry))
    #expect(harness.shell.store.state.viewState.isEnabled(.discard))
    #expect(harness.shell.isDictationActive)
}

@MainActor
@Test func microphoneCheckFinishedKeepsTheUnloadTimerOffWhileVisible() {
    let harness = ShellHarness()
    harness.shell.start()
    harness.shell.handle(.showCapsule)
    harness.shell.handleMicrophoneCheckFinished()
    #expect(harness.shell.store.state.hiddenSinceMilliseconds == nil)
    harness.clock.nowMilliseconds = 700_000
    harness.shell.handleIdleTimerFired()
    #expect(harness.workers.unloadCalls.isEmpty)
}

@MainActor
@Test func microphoneCheckFinishedRestartsIdleUnloadTimerWhenHidden() {
    let harness = ShellHarness()
    harness.shell.start()
    harness.shell.handle(.showCapsule)
    harness.shell.handle(.hide)

    harness.clock.nowMilliseconds = 301_000
    harness.shell.handleIdleTimerFired()
    #expect(harness.workers.unloadCalls.count == 1)
    #expect(harness.shell.store.state.hiddenSinceMilliseconds == nil)

    harness.clock.nowMilliseconds = 401_000
    harness.shell.handleMicrophoneCheckFinished()
    #expect(harness.shell.store.state.hiddenSinceMilliseconds == 401_000)

    harness.clock.nowMilliseconds = 700_999
    harness.shell.handleIdleTimerFired()
    #expect(harness.workers.unloadCalls.count == 1)

    harness.clock.nowMilliseconds = 701_000
    harness.shell.handleIdleTimerFired()
    #expect(harness.workers.unloadCalls.count == 2)
}
