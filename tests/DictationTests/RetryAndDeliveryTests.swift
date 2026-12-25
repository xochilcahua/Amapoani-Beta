import Foundation
import Testing
import Synchronization
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniDesktop

@MainActor
@Test func engineFailureRetriesOnceByItself() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first attempt failed")
        }
        return TranscriptionResult(text: "Recovered text", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Recovered text"
    }
    #expect(finished)
    #expect(rig.store.state.message.isEmpty)
    #expect(rig.store.state.phase == .idle)
    #expect(rig.log.failures.count == 1)
    #expect(rig.log.failures.first?.recordingKept == true)
    #expect(rig.log.finishes.count == 1)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 2)
    let first = await rig.transcriber.request(at: 0)
    let second = await rig.transcriber.request(at: 1)
    #expect(first?.samples.count == second?.samples.count)
    #expect(first?.samples.count == 9_600)
    #expect(rig.capture.resetCount >= 1)
}

@MainActor
@Test func secondEngineFailureKeepsRecordingForRetryAndDiscard() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index <= 2 {
            throw SpeechError.engineFailure("engine unavailable")
        }
        return TranscriptionResult(text: "Recovered manually", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.7)
    rig.harness.finish()
    let failed = await waitFor(timeout: 2) {
        rig.store.state.phase == .failed && rig.store.state.activeTaskID != nil
    }
    #expect(failed)
    #expect(!rig.store.state.message.isEmpty)
    #expect(rig.store.state.message != "No speech detected.")
    #expect(rig.store.state.viewState.isEnabled(.retry))
    #expect(rig.store.state.viewState.isEnabled(.discard))
    #expect(rig.store.state.draft.isEmpty)
    let resetsBeforeRetry = rig.capture.resetCount
    #expect(resetsBeforeRetry == 0)
    rig.harness.retry()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Recovered manually"
    }
    #expect(finished)
    #expect(rig.store.state.message.isEmpty)
    #expect(rig.store.state.phase == .idle)
    #expect(rig.capture.resetCount >= 1)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 3)
    let first = await rig.transcriber.request(at: 0)
    let second = await rig.transcriber.request(at: 1)
    let third = await rig.transcriber.request(at: 2)
    #expect(first?.samples.count == 11_200)
    #expect(second?.samples.count == 11_200)
    #expect(third?.samples.count == 11_200)
}

@MainActor
@Test func retrySendsOnlyUncommittedAudioSoNothingIsDoubled() async throws {
    let rig = TestRig()
    let firstCalls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = firstCalls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            return TranscriptionResult(text: "First", words: [])
        }
        throw SpeechError.engineFailure("should not happen during segment")
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    #expect(rig.log.segments.first?.text == "First")
    #expect(rig.store.state.draft == "First")
    let retryCalls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = retryCalls.withLock { value -> Int in
            value += 1
            return value
        }
        if index <= 2 {
            throw SpeechError.engineFailure("finish failed")
        }
        return TranscriptionResult(text: "Second", words: [])
    }
    rig.emitTone(seconds: 0.6)
    let totalRecorded = rig.capture.frameCount
    rig.harness.finish()
    let failed = await waitFor(timeout: 2) {
        rig.store.state.phase == .failed
    }
    #expect(failed)
    rig.harness.retry()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "First Second"
    }
    #expect(finished)
    #expect(rig.store.state.draft == "First Second")
    let requests = await rig.transcriber.requests
    #expect(requests.count == 4)
    let firstSegment = requests[0]
    let remainingTryOne = requests[1]
    let remainingTryTwo = requests[2]
    let manualRetry = requests[3]
    #expect(firstSegment.samples.count > 17_000)
    #expect(remainingTryOne.samples.count == remainingTryTwo.samples.count)
    #expect(remainingTryTwo.samples.count == manualRetry.samples.count)
    #expect(firstSegment.samples.count + remainingTryOne.samples.count == totalRecorded)
    #expect(remainingTryOne.samples.count < totalRecorded)
}

@MainActor
@Test func discardAfterFailureClearsKeptRecording() async throws {
    let rig = TestRig()
    await rig.transcriber.setError(.engineFailure("down"))
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let failed = await waitFor(timeout: 2) {
        rig.store.state.phase == .failed
    }
    #expect(failed)
    #expect(rig.capture.resetCount == 0)
    rig.harness.discard()
    let discarded = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(discarded)
    #expect(rig.store.state.phase == .idle)
    #expect(rig.capture.resetCount >= 1)
    #expect(rig.capture.frameCount == 0)
    #expect(rig.log.deliveries.isEmpty)
    #expect(rig.log.finishes.isEmpty)
}

@MainActor
@Test func engineFailureDuringSegmentWhileRecordingKeepsAudio() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index <= 2 {
            throw SpeechError.engineFailure("segment engine down")
        }
        return TranscriptionResult(text: "Recovered segment", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let failed = await rig.advanceUntil(timeout: 2) {
        rig.store.state.phase == .failed && rig.store.state.activeTaskID != nil
    }
    #expect(failed)
    #expect(!rig.store.state.message.isEmpty)
    #expect(rig.store.state.viewState.isEnabled(.retry))
    #expect(rig.capture.resetCount == 0)
    rig.harness.retry()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Recovered segment"
    }
    #expect(finished)
}

@MainActor
@Test func cancelWhileFinishingStopsWorkAndKeepsRecognisedText() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            return TranscriptionResult(text: "First", words: [])
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        return TranscriptionResult(text: "Second", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    #expect(rig.store.state.draft == "First")
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let finalStarted = await rig.waitForRequests(atLeast: 2, timeout: 1)
    #expect(finalStarted)
    rig.harness.cancel()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    #expect(rig.store.state.draft == "First Second")
    #expect(rig.log.finishes.count == 1)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.capture.resetCount >= 1)
    let afterCancelRequests = await rig.transcriber.requestCount()
    #expect(afterCancelRequests >= 2)
    let cancels = await rig.transcriber.cancellationCount
    #expect(cancels == 0)
}

@MainActor
@Test func cancelWhileDeliveringStopsWorkAndKeepsText() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Deliver me", words: []))
    await rig.deliverer.configure(
        capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        check: .verified,
        delivery: .delivered)
    await rig.deliverer.setDeliverDelay(nanoseconds: 300_000_000)
    let taskID = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let delivering = await waitFor(timeout: 2) {
        rig.store.state.phase == .delivering
    }
    #expect(delivering)
    let entered = await rig.waitForDeliverCalls(atLeast: 1, timeout: 1)
    #expect(entered)
    rig.harness.cancel()
    let completed = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(completed)
    #expect(rig.log.deliveries.count == 1)
    let delivered = await rig.deliverer.deliveredTexts
    #expect(delivered == ["Deliver me"])
    _ = taskID
}

@MainActor
@Test func serviceRequestAndDuplicateDeliveryDuringDeliveryAreRefused() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Stable delivery", words: []))
    await rig.deliverer.configure(
        capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        check: .verified,
        delivery: .delivered)
    await rig.deliverer.setDeliverDelay(nanoseconds: 250_000_000)
    let taskID = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let delivering = await waitFor(timeout: 2) {
        rig.store.state.phase == .delivering
    }
    #expect(delivering)
    let newTask = SpeechTaskID(taskID.rawValue &+ 100)
    rig.coordinator.start(DictationStart(taskID: newTask, expanded: false, destination: .none))
    rig.coordinator.deliver(taskID: taskID, text: "Duplicate delivery")
    rig.coordinator.deliver(taskID: newTask, text: "Wrong task")
    try? await Task.sleep(nanoseconds: 50_000_000)
    let captureCount = await rig.deliverer.captureCount
    #expect(captureCount == 1)
    #expect(rig.capture.resumeCount == 1)
    #expect(rig.store.state.activeTaskID == taskID)
    let confirmed = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.log.deliveries.count == 1
    }
    #expect(confirmed)
    let deliverCount = await rig.deliverer.deliverCount
    #expect(deliverCount == 1)
    let delivered = await rig.deliverer.deliveredTexts
    #expect(delivered == ["Stable delivery"])
    #expect(rig.log.deliveries.first?.outcome == .confirmed)
}

@MainActor
@Test func retryCalledTwiceAtOnceRunsOneAttempt() async throws {
    let rig = TestRig()
    await rig.transcriber.setError(.engineFailure("down"))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let failed = await waitFor(timeout: 2) {
        rig.store.state.phase == .failed
    }
    #expect(failed)
    let taskID = try #require(rig.store.state.activeTaskID)
    let retryCalls = Mutex(0)
    await rig.transcriber.setError(nil)
    await rig.transcriber.setDelay(nanoseconds: 120_000_000)
    await rig.transcriber.setHandler { _ in
        let index = retryCalls.withLock { value -> Int in
            value += 1
            return value
        }
        return TranscriptionResult(text: "Attempt \(index)", words: [])
    }
    rig.harness.retry()
    rig.coordinator.retry(taskID: taskID)
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    let attempts = retryCalls.withLock { $0 }
    #expect(attempts == 1)
    #expect(rig.log.finishes.count == 1)
    #expect(rig.store.state.draft == "Attempt 1")
}

@MainActor
@Test func segmentFailureRetriesSilentlyWhileRecording() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        return TranscriptionResult(text: "Retried segment", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    #expect(rig.log.segments.first?.text == "Retried segment")
    #expect(rig.log.failures.isEmpty)
    #expect(rig.store.state.phase == .recording)
    #expect(rig.capture.isRecording)
    #expect(rig.capture.resumeCount == 1)
    #expect(rig.capture.pauseCount == 0)
    #expect(rig.capture.resetCount == 0)
    let requests = await rig.transcriber.requests
    #expect(requests.count == 2)
    #expect(requests[0].samples.count == requests[1].samples.count)
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    #expect(rig.store.state.draft.contains("Retried segment"))
}

@MainActor
@Test func laterSegmentsWaitForTheSilentRetry() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        if index == 2 {
            try await Task.sleep(nanoseconds: 200_000_000)
            return TranscriptionResult(text: "First", words: [])
        }
        return TranscriptionResult(text: "Second", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let retryStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 2)
    #expect(retryStarted)
    rig.emitTone(seconds: 0.8)
    rig.emitSilence(seconds: 0.4)
    let both = await rig.advanceUntil(timeout: 3) {
        rig.log.segments.count == 2
    }
    #expect(both)
    #expect(rig.log.segments.map(\.text) == ["First", "Second"])
    #expect(rig.log.failures.isEmpty)
    #expect(rig.capture.resumeCount == 1)
    let requests = await rig.transcriber.requests
    #expect(requests.count == 3)
    #expect(requests[0].samples.count == requests[1].samples.count)
    #expect(requests[2].samples.count > 0)
    rig.harness.finish()
    _ = await waitFor(timeout: 2) { rig.store.state.activity == .none }
}

@MainActor
@Test func finishDuringSilentRetryKeepsTextOnce() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        if index == 2 {
            try await Task.sleep(nanoseconds: 300_000_000)
            return TranscriptionResult(text: "Retried", words: [])
        }
        return TranscriptionResult(text: "Final", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let retryStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 2)
    #expect(retryStarted)
    rig.harness.finish()
    let finished = await waitFor(timeout: 3) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    try? await Task.sleep(nanoseconds: 350_000_000)
    #expect(rig.store.state.draft == "Final")
    #expect(!rig.store.state.draft.contains("Retried"))
    #expect(rig.log.failures.isEmpty)
    #expect(rig.log.finishes.count == 1)
    #expect(rig.log.finishes.first?.remainingText == "Final")
    let requests = await rig.transcriber.requests
    #expect(requests.count == 3)
}

@MainActor
@Test func pauseDuringSilentRetryCommitsWhenItReturns() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        if index == 2 {
            try await Task.sleep(nanoseconds: 150_000_000)
            return TranscriptionResult(text: "Paused retry", words: [])
        }
        return TranscriptionResult(text: "Rest", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let retryStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 2)
    #expect(retryStarted)
    rig.harness.togglePause()
    #expect(rig.store.state.phase == .paused)
    let committed = await waitFor(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    #expect(rig.log.segments.first?.text == "Paused retry")
    #expect(rig.log.failures.isEmpty)
    #expect(!rig.capture.isRecording)
    rig.harness.togglePause()
    #expect(rig.store.state.phase == .recording)
    rig.emitTone(seconds: 0.4)
    rig.harness.finish()
    _ = await waitFor(timeout: 2) { rig.store.state.activity == .none }
    #expect(rig.store.state.draft.contains("Paused retry"))
}

@MainActor
@Test func cancelDuringSilentRetryEmitsNothing() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        return TranscriptionResult(text: "Never shown", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let retryStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 2)
    #expect(retryStarted)
    rig.harness.cancel()
    try? await Task.sleep(nanoseconds: 350_000_000)
    #expect(rig.store.state.activity == .none)
    #expect(rig.store.state.draft.isEmpty)
    #expect(rig.log.segments.isEmpty)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.log.finishes.isEmpty)
    #expect(rig.capture.resetCount >= 1)
}

@MainActor
@Test func retryFailureAfterFinishAddsNoExtraAttempts() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        if index == 2 {
            try await Task.sleep(nanoseconds: 250_000_000)
            throw SpeechError.engineFailure("silent retry failed")
        }
        throw SpeechError.engineFailure("final failed")
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let retryStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 2)
    #expect(retryStarted)
    rig.harness.finish()
    let failed = await waitFor(timeout: 3) {
        rig.store.state.phase == .failed
    }
    #expect(failed)
    try? await Task.sleep(nanoseconds: 300_000_000)
    #expect(rig.store.state.dictation?.attemptCount == 2)
    #expect(rig.store.state.viewState.isEnabled(.retry))
    #expect(rig.store.state.viewState.isEnabled(.discard))
    #expect(rig.log.failures.count == 2)
    #expect(rig.log.finishes.isEmpty)
    let requests = await rig.transcriber.requests
    #expect(requests.count == 4)
    #expect(requests[2].samples.count == requests[3].samples.count)
}

@MainActor
@Test func collapseDuringSilentRetryKeepsTextOnce() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        if index == 2 {
            try await Task.sleep(nanoseconds: 250_000_000)
            return TranscriptionResult(text: "Retried words", words: [])
        }
        return TranscriptionResult(text: "Final words", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let retryStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 2)
    #expect(retryStarted)
    rig.harness.send(.collapse)
    #expect(!rig.store.state.isExpanded)
    let committed = await waitFor(timeout: 2) {
        rig.store.state.dictation?.pendingText == "Retried words"
    }
    #expect(committed)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.store.state.draft.isEmpty)
    rig.harness.finish()
    let finished = await waitFor(timeout: 3) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    #expect(rig.store.state.draft.contains("Retried words"))
}

@MainActor
@Test func timeLimitDuringSilentRetryKeepsTextOnce() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        if index == 2 {
            try await Task.sleep(nanoseconds: 250_000_000)
            return TranscriptionResult(text: "Retried words", words: [])
        }
        return TranscriptionResult(text: "Final words", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0)
    rig.emitSilence(seconds: 0.4)
    let retryStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 2)
    #expect(retryStarted)
    rig.capture.simulateTimeLimit()
    let ended = await waitFor(timeout: 3) {
        rig.store.state.activity == .none
    }
    #expect(ended)
    #expect(rig.store.state.message == "Time limit reached. Finish to keep the transcript.")
    #expect(rig.store.state.draft == "Final words")
    #expect(rig.log.finishes.isEmpty)
    try? await Task.sleep(nanoseconds: 300_000_000)
    #expect(rig.store.state.draft == "Final words")
}
