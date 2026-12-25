import Foundation
import Testing
import Synchronization
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniDesktop

@MainActor
@Test func expandedPreviewShowsAndPauseCommitsASegment() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Hello world", words: []))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6)
    let previewed = await rig.advanceUntil { !rig.log.previews.isEmpty }
    #expect(previewed)
    #expect(rig.log.previews.first?.text == "Hello world")
    #expect(rig.log.previews.first?.taskID == rig.store.state.activeTaskID)
    #expect(rig.store.state.viewState.previewText == "Hello world")
    #expect(rig.store.state.draft.isEmpty)
    rig.emitTone(seconds: 0.3)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil { !rig.log.segments.isEmpty }
    #expect(committed)
    #expect(rig.log.segments.first?.text == "Hello world")
    let draft = rig.store.state.draft
    #expect(draft == "Hello world")
    #expect(rig.log.previews.count >= 1)
}

@MainActor
@Test func expandedDictationCommitsAtQuietestPointNearTwentySeconds() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { request in
        if request.samples.count > 250_000 {
            return TranscriptionResult(text: "Long part", words: [])
        }
        return TranscriptionResult(text: "Tail part", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    let sampleRate = 16_000.0
    let total = 20.2
    let dipStart = 19.50
    let dipEnd = 19.55
    var samples = makeTone(count: Int(total * sampleRate), amplitude: 0.4)
    let dipLower = Int(dipStart * sampleRate)
    let dipUpper = Int(dipEnd * sampleRate)
    for index in dipLower..<dipUpper {
        samples[index] = 0.0001 * Float(sin(2 * Double.pi * 440 * Double(index) / sampleRate))
    }
    rig.capture.emit(samples)
    let committed = await rig.advanceUntil(timeout: 3) { !rig.log.segments.isEmpty }
    #expect(committed)
    #expect(rig.log.segments.first?.text == "Long part")
    let first = await rig.transcriber.request(at: 0)
    if let first {
        let cutSeconds = Double(first.samples.count) / sampleRate
        #expect(cutSeconds >= 19.0)
        #expect(cutSeconds <= 20.1)
        #expect(abs(cutSeconds - 19.52) < 0.15)
    } else {
        Issue.record("Missing first transcription request")
    }
    rig.harness.finish()
    let finished = await waitFor(timeout: 3) {
        rig.store.state.activity == .none && rig.log.finishes.count >= 1
    }
    #expect(finished)
    #expect(rig.log.segments.map(\.text) == ["Long part"])
    #expect(rig.log.finishes.last?.remainingText == "Tail part")
    #expect(rig.store.state.draft == "Long part Tail part")
}

@MainActor
@Test func previewsOnlyRunForExpandedDictation() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Compact words", words: []))
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.7)
    for _ in 0..<6 {
        await rig.advance(50)
    }
    #expect(rig.log.previews.isEmpty)
    let duringRecording = await rig.transcriber.requestCount()
    #expect(duringRecording == 0)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Compact words"
    }
    #expect(finished)
    #expect(rig.log.previews.isEmpty)
    let totalRequests = await rig.transcriber.requestCount()
    #expect(totalRequests == 1)
}

@MainActor
@Test func previewCoalescesToNewestAudioWhileOneIsRunning() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Live", words: []))
    await rig.transcriber.setDelay(nanoseconds: 1_000_000_000)
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.5)
    let firstStarted = await rig.advanceUntilRequests(atLeast: 1, timeout: 1)
    #expect(firstStarted)
    rig.emitTone(seconds: 0.6)
    rig.emitTone(seconds: 0.6)
    for _ in 0..<3 {
        await rig.advance(50)
    }
    let countDuring = await rig.transcriber.requestCount()
    #expect(countDuring == 1)
    let secondStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 4)
    #expect(secondStarted)
    let countAfterSecond = await rig.transcriber.requestCount()
    #expect(countAfterSecond == 2)
    let second = await rig.transcriber.request(at: 1)
    #expect(second?.samples.count == 27_200)
    try? await Task.sleep(nanoseconds: 250_000_000)
    let finalCount = await rig.transcriber.requestCount()
    #expect(finalCount == 2)
}

@MainActor
@Test func twoFailedPreviewsInARowDoNotStopLaterPreviews() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index <= 2 {
            throw SpeechError.engineFailure("preview down")
        }
        return TranscriptionResult(text: "Third preview", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.5)
    let first = await rig.advanceUntilRequests(atLeast: 1, timeout: 1)
    #expect(first)
    try? await Task.sleep(nanoseconds: 30_000_000)
    rig.emitTone(seconds: 0.5)
    let second = await rig.advanceUntilRequests(atLeast: 2, timeout: 1)
    #expect(second)
    try? await Task.sleep(nanoseconds: 30_000_000)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.store.state.phase == .recording)
    #expect(rig.capture.isRecording)
    rig.emitTone(seconds: 0.5)
    let third = await rig.advanceUntil(timeout: 2) {
        rig.log.previews.contains { $0.text == "Third preview" }
    }
    #expect(third)
    #expect(rig.log.previews.last?.text == "Third preview")
    #expect(rig.log.failures.isEmpty)
    #expect(rig.capture.isRecording)
}

@MainActor
@Test func stalePreviewResultIsIgnoredAfterCutAndFinish() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Final words", words: []))
    await rig.transcriber.setDelay(nanoseconds: 120_000_000)
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.5)
    let started = await rig.advanceUntilRequests(atLeast: 1, timeout: 1)
    #expect(started)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 3) { !rig.log.segments.isEmpty }
    #expect(committed)
    let previewsAtCut = rig.log.previews.count
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let finished = await waitFor(timeout: 3) {
        rig.store.state.activity == .none && rig.log.finishes.count == 1
    }
    #expect(finished)
    try? await Task.sleep(nanoseconds: 160_000_000)
    #expect(rig.log.previews.count == previewsAtCut)
    #expect(rig.log.finishes.count == 1)
    #expect(rig.store.state.draft.contains("Final words"))
}

@MainActor
@Test func previewWorkNeverDelaysFinalText() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { request in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            return TranscriptionResult(text: "Late preview", words: [])
        }
        return TranscriptionResult(text: "Final text", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.5)
    let started = await rig.advanceUntilRequests(atLeast: 1, timeout: 1)
    #expect(started)
    let start = ContinuousClock.now
    rig.harness.finish()
    let finished = await waitFor(timeout: 0.6) {
        rig.log.finishes.count == 1
    }
    let elapsed = ContinuousClock.now - start
    #expect(finished)
    #expect(elapsed < .milliseconds(500))
    #expect(rig.log.finishes.first?.remainingText == "Final text")
    #expect(rig.store.state.draft == "Final text")
    let cancels = await rig.transcriber.cancellationCount
    #expect(cancels >= 1)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 2)
    try? await Task.sleep(nanoseconds: 100_000_000)
    #expect(rig.log.previews.isEmpty)
}
