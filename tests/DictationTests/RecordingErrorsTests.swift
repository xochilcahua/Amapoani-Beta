import Foundation
import Testing
import Synchronization
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniDesktop

@MainActor
@Test func missingMicrophoneHasClearMessage() async throws {
    let rig = TestRig()
    rig.capture.resumeError = AudioError.noInputDevice
    _ = rig.harness.start(expanded: false, destination: .none)
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && !rig.store.state.message.isEmpty
    }
    #expect(ended)
    #expect(rig.store.state.message == "No microphone is available.")
    #expect(rig.log.failures.first?.message == "No microphone is available.")
    #expect(rig.log.failures.first?.recordingKept == false)
    #expect(rig.store.state.phase == .idle)
    #expect(rig.capture.resumeCount == 1)
}

@MainActor
@Test func microphoneDeviceFailureHasClearMessage() async throws {
    let rig = TestRig()
    rig.capture.resumeError = AudioError.deviceFailure("microphone busy")
    _ = rig.harness.start(expanded: false, destination: .none)
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && !rig.store.state.message.isEmpty
    }
    #expect(ended)
    #expect(rig.store.state.message == "microphone busy")
    #expect(rig.log.failures.first?.recordingKept == false)
    #expect(rig.store.state.draft.isEmpty)
}

@MainActor
@Test func missingMicrophonePermissionHasClearMessage() async throws {
    let rig = TestRig(permission: false)
    _ = rig.harness.start(expanded: false, destination: .none)
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && !rig.store.state.message.isEmpty
    }
    #expect(ended)
    #expect(rig.store.state.message == "Allow microphone access in System Settings.")
    #expect(rig.log.failures.first?.message == "Allow microphone access in System Settings.")
    #expect(rig.log.failures.first?.recordingKept == false)
    #expect(rig.capture.resumeCount == 0)
    #expect(rig.capture.resetCount >= 1)
}

@MainActor
@Test func lostAudioHasClearMessageAndKeepsRecordingForRetry() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Kept words", words: []))
    let taskID = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.6)
    rig.capture.simulateFramesLost(128)
    let ended = await waitFor(timeout: 2) {
        if case .failed = rig.store.state.phase { return true }
        return false
    }
    #expect(ended)
    #expect(rig.store.state.activeTaskID == taskID)
    #expect(rig.store.state.message == "Some audio was lost. Your recording is still here.")
    #expect(rig.log.failures.first?.recordingKept == true)
    #expect(rig.store.state.viewState.isEnabled(.retry))
    #expect(rig.store.state.viewState.isEnabled(.discard))
    #expect(rig.store.state.draft.isEmpty)
    let resetBeforeRetry = rig.capture.resetCount
    rig.harness.retry()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Kept words"
    }
    #expect(finished)
    #expect(rig.capture.resetCount > resetBeforeRetry)
}

@MainActor
@Test func inputDisappearingDuringRecordingHasClearMessage() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Before loss", words: []))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6)
    rig.capture.simulateInputUnavailable()
    let ended = await waitFor(timeout: 2) {
        if case .failed = rig.store.state.phase { return true }
        return false
    }
    #expect(ended)
    #expect(rig.store.state.message == "No microphone is available.")
    #expect(rig.log.failures.last?.recordingKept == true)
    #expect(rig.store.state.viewState.isEnabled(.retry))
    rig.harness.retry()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Before loss"
    }
    #expect(finished)
}

@MainActor
@Test func silentRecordingEndsQuietlyWithoutEngine() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    rig.emitSilence(seconds: 1.0)
    rig.harness.finish()
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && !rig.store.state.message.isEmpty
    }
    #expect(ended)
    #expect(rig.store.state.message == "No speech detected.")
    #expect(rig.log.failures.last?.message == "No speech detected.")
    #expect(rig.log.failures.last?.recordingKept == false)
    #expect(rig.store.state.draft.isEmpty)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 0)
    let deliverCount = await rig.deliverer.deliverCount
    #expect(deliverCount == 0)
    #expect(rig.store.state.capsuleState == .idle)
}

@MainActor
@Test func shortRecordingUnderPointThreeSecondsEndsQuietly() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.2)
    rig.harness.finish()
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && !rig.store.state.message.isEmpty
    }
    #expect(ended)
    #expect(rig.store.state.message == "No speech detected.")
    #expect(rig.log.failures.last?.recordingKept == false)
    #expect(rig.store.state.draft.isEmpty)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 0)
}

@MainActor
@Test func pauseAndResumeMidRecordingContinuesSameAudio() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Paused and resumed", words: []))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.5)
    rig.harness.togglePause()
    #expect(rig.store.state.phase == .paused)
    #expect(!rig.capture.isRecording)
    rig.emitTone(seconds: 0.3)
    rig.harness.togglePause()
    #expect(rig.store.state.phase == .recording)
    #expect(rig.capture.isRecording)
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Paused and resumed"
    }
    #expect(finished)
    let requests = await rig.transcriber.requests
    #expect(requests.last?.samples.count == 16_000)
    #expect(rig.capture.resumeCount == 2)
}

@MainActor
@Test func pauseWhilePreparingStartsPausedThenResumes() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Ready later", words: []))
    await rig.deliverer.setHoldCapture(true)
    _ = rig.harness.start(expanded: false, destination: .none)
    try? await Task.sleep(nanoseconds: 30_000_000)
    rig.harness.togglePause()
    #expect(rig.store.state.phase == .paused)
    await rig.deliverer.releaseCapture()
    let paused = await waitFor(timeout: 1) {
        rig.capture.resumeCount == 1 && rig.capture.pauseCount == 1 && !rig.capture.isRecording
    }
    #expect(paused)
    #expect(rig.store.state.phase == .paused)
    rig.harness.togglePause()
    let resumed = await waitFor(timeout: 1) {
        rig.capture.resumeCount == 2 && rig.capture.isRecording
    }
    #expect(resumed)
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Ready later"
    }
    #expect(finished)
}

@MainActor
@Test func silenceWhileRecordingNeverCutsOrCallsEngine() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitSilence(seconds: 1.2)
    for _ in 0..<8 {
        await rig.advance(50)
    }
    #expect(rig.log.segments.isEmpty)
    #expect(rig.log.previews.isEmpty)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 0)
    rig.harness.finish()
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.message == "No speech detected."
    }
    #expect(ended)
    let finalRequests = await rig.transcriber.requestCount()
    #expect(finalRequests == 0)
}

@MainActor
@Test func quietSpeechIsSentToEngineWithoutEnergyThreshold() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "quiet words", words: []))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.8, amplitude: 0.00001)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "quiet words"
    }
    #expect(finished)
    let request = await rig.transcriber.request(at: 0)
    #expect(request?.samples.count == 12_800)
    #expect(request?.samples.contains(where: { $0 != 0 }) == true)
}

@MainActor
@Test func textLimitEndsRecordingNormallyAndKeepsText() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Kept at limit", words: []))
    _ = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    rig.emitTone(seconds: 0.8)
    rig.capture.simulateTimeLimit()
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Kept at limit"
    }
    #expect(ended)
    #expect(rig.store.state.message == "Time limit reached. Finish to keep the transcript.")
    #expect(rig.store.state.phase == .idle)
    #expect(rig.store.state.isExpanded)
    #expect(rig.store.state.capsuleState == .expandedText)
    #expect(rig.log.failures.last?.recordingKept == false)
    #expect(rig.log.deliveries.isEmpty)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 1)
    #expect(rig.log.segments.contains { $0.text == "Kept at limit" })
}

@MainActor
@Test func timeLimitOnSilenceReportsNoSpeech() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitSilence(seconds: 0.8)
    rig.capture.simulateTimeLimit()
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && !rig.store.state.message.isEmpty
    }
    #expect(ended)
    #expect(rig.store.state.message == "No speech detected.")
    #expect(rig.store.state.phase == .idle)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 0)
}

@MainActor
@Test func cancelWhileRecordingDiscardsAudioAndStopsWork() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.8)
    rig.harness.cancel()
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(rig.store.state.activity == .none)
    #expect(rig.store.state.draft.isEmpty)
    #expect(rig.capture.resetCount >= 1)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.log.finishes.isEmpty)
    #expect(rig.log.deliveries.isEmpty)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 0)
    rig.coordinator.cancel(taskID: SpeechTaskID(1))
    rig.harness.cancel()
    #expect(rig.store.state.activity == .none)
}

@MainActor
@Test func cancelWhileDestinationHangsEmitsNothing() async throws {
    let rig = TestRig()
    await rig.deliverer.setHoldCapture(true)
    _ = rig.harness.start(expanded: false, destination: .verified(label: "Notes"))
    let started = await waitFor(timeout: 1) {
        rig.capture.resumeCount == 1
    }
    #expect(started)
    let captureCount = await rig.deliverer.captureCount
    #expect(captureCount == 1)
    rig.harness.cancel()
    await rig.deliverer.releaseCapture()
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(rig.store.state.activity == .none)
    #expect(rig.log.destinations.isEmpty)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.log.finishes.isEmpty)
}

@MainActor
@Test func cancelWhileWaitingForPermissionStartsNothing() async throws {
    let rig = TestRig(permissionDelayNanoseconds: 300_000_000)
    _ = rig.harness.start(expanded: false, destination: .none)
    try? await Task.sleep(nanoseconds: 40_000_000)
    rig.harness.cancel()
    try? await Task.sleep(nanoseconds: 350_000_000)
    #expect(rig.capture.resumeCount == 0)
    #expect(rig.store.state.activity == .none)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.log.finishes.isEmpty)
}

@MainActor
@Test func finishWhilePreparingEndsQuietlyWithoutRecording() async throws {
    let rig = TestRig()
    _ = rig.harness.start(expanded: false, destination: .verified(label: "Notes"))
    rig.harness.finish()
    let ended = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && !rig.store.state.message.isEmpty
    }
    #expect(ended)
    #expect(rig.store.state.message == "No speech detected.")
    #expect(rig.capture.resumeCount == 0)
    #expect(rig.log.failures.last?.recordingKept == false)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 0)
}

@MainActor
@Test func resetRejectsStaleCaptureCallbacks() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Second task", words: []))
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    let oldLost = rig.capture.onFramesLost
    let oldLimit = rig.capture.onTimeLimitReached
    let oldState = rig.capture.onStateChange
    rig.emitTone(seconds: 0.4)
    rig.harness.cancel()
    try? await Task.sleep(nanoseconds: 30_000_000)
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    oldLost?(512)
    oldLimit?()
    oldState?(.inputUnavailable)
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(rig.store.state.phase == .recording)
    #expect(rig.store.state.activeTaskID != nil)
    #expect(rig.log.failures.isEmpty)
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Second task"
    }
    #expect(finished)
}

@MainActor
@Test func wrongTaskIDsAndWrongOrderCallsAreIgnored() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Still here", words: []))
    await rig.deliverer.configure(
        capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        check: .verified,
        delivery: .delivered)
    let taskID = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    let wrong = SpeechTaskID(taskID.rawValue &+ 77)
    rig.coordinator.pause(taskID: wrong)
    rig.coordinator.resume(taskID: wrong)
    rig.coordinator.finish(taskID: wrong)
    rig.coordinator.cancel(taskID: wrong)
    rig.coordinator.retry(taskID: wrong)
    rig.coordinator.discard(taskID: wrong)
    rig.coordinator.deliver(taskID: wrong, text: "Wrong")
    rig.coordinator.retry(taskID: taskID)
    rig.coordinator.discard(taskID: taskID)
    rig.coordinator.deliver(taskID: taskID, text: "Too early")
    try? await Task.sleep(nanoseconds: 30_000_000)
    #expect(rig.store.state.phase == .recording)
    #expect(rig.store.state.activeTaskID == taskID)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.log.finishes.isEmpty)
    #expect(rig.log.deliveries.isEmpty)
    let earlyDeliveries = await rig.deliverer.deliverCount
    #expect(earlyDeliveries == 0)

    rig.coordinator.pause(taskID: taskID)
    rig.coordinator.pause(taskID: taskID)
    rig.coordinator.resume(taskID: taskID)
    rig.coordinator.resume(taskID: taskID)
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.log.deliveries.count == 1
    }
    #expect(finished)
    let delivered = await rig.deliverer.deliveredTexts
    #expect(delivered == ["Still here"])
    #expect(rig.log.finishes.count == 1)
}

@MainActor
@Test func finishCalledTwiceAtOnceRunsOneTranscription() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Once", words: []))
    await rig.transcriber.setDelay(nanoseconds: 100_000_000)
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    rig.coordinator.finish(taskID: rig.store.state.activeTaskID ?? SpeechTaskID(0))
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Once"
    }
    #expect(finished)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 1)
    #expect(rig.log.finishes.count == 1)
}

@MainActor
@Test func startCalledTwiceAtOnceRefusesSecondTask() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "First task", words: []))
    await rig.deliverer.setHoldCapture(true)
    let first = rig.harness.start(expanded: false, destination: .none)
    try? await Task.sleep(nanoseconds: 20_000_000)
    let second = rig.harness.start(expanded: true, destination: .none)
    _ = second
    try? await Task.sleep(nanoseconds: 30_000_000)
    let captureCount = await rig.deliverer.captureCount
    #expect(captureCount == 1)
    await rig.deliverer.releaseCapture()
    let started = await waitFor(timeout: 1) { rig.capture.resumeCount == 1 }
    #expect(started)
    try? await Task.sleep(nanoseconds: 30_000_000)
    #expect(rig.capture.resumeCount == 1)
    #expect(rig.log.destinations.count == 1)
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.log.finishes.count == 1
    }
    #expect(finished)
    #expect(rig.store.state.draft == "First task")
    _ = first
}
