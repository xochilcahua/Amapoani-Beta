import Foundation
import Testing
import Synchronization
import AmapoaniCore
@testable import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniDesktop

private let foreignText = "Männi ukkosonti pukapellosen jatkuu yhä"
private let repairedText = "The repaired English sentence is right"

private func peak(_ samples: [Float]) -> Float {
    samples.reduce(0) { max($0, abs($1)) }
}

private func englishOrForeign(_ request: TranscriptionRequest) -> TranscriptionResult {
    if peak(request.samples) >= 0.25 {
        return TranscriptionResult(text: repairedText, words: [])
    }
    return TranscriptionResult(text: foreignText, words: [])
}

@MainActor
@Test func segmentForeignTextIsRepaired() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { request in
        englishOrForeign(request)
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    #expect(rig.log.segments.first?.text == repairedText)
    #expect(rig.log.failures.isEmpty)
    let requests = await rig.transcriber.requests
    #expect(requests.count == 2)
    let firstPeak = requests.first.map { peak($0.samples) } ?? 0
    let secondPeak = requests.count > 1 ? peak(requests[1].samples) : 0
    #expect(firstPeak < 0.05)
    #expect(abs(secondPeak - 0.5) < 0.001)
}

@MainActor
@Test func finalForeignTextIsRepaired() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { request in
        englishOrForeign(request)
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.6, amplitude: 0.01)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    #expect(rig.store.state.draft == repairedText)
    #expect(rig.log.failures.isEmpty)
    let requests = await rig.transcriber.requests
    #expect(requests.count == 2)
}

@MainActor
@Test func repairKeepsFirstTextWhenSecondIsStillForeign() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { _ in
        TranscriptionResult(text: foreignText, words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    #expect(rig.log.segments.first?.text == foreignText)
    #expect(rig.log.failures.isEmpty)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 2)
}

@MainActor
@Test func repairKeepsFirstTextWhenSecondIsEmpty() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { request in
        if peak(request.samples) >= 0.25 {
            return TranscriptionResult(text: "   ", words: [])
        }
        return TranscriptionResult(text: foreignText, words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    #expect(rig.log.segments.first?.text == foreignText)
}

@MainActor
@Test func repairKeepsFirstTextWhenSecondFails() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { request in
        if peak(request.samples) >= 0.25 {
            throw SpeechError.engineFailure("repair failed")
        }
        return TranscriptionResult(text: foreignText, words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    #expect(rig.log.segments.first?.text == foreignText)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.store.state.phase == .recording)
}

@MainActor
@Test func shortForeignTextIsNotRepaired() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { _ in
        TranscriptionResult(text: "Není výpad", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 1)
}

@MainActor
@Test func englishTextIsNotRepaired() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { _ in
        TranscriptionResult(text: "The quick brown fox jumps over the lazy dog", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 1)
}

@MainActor
@Test func spanishAndGermanTextIsNotRepaired() async throws {
    for text in [
        "Los luchadores compañeros de Luna también le rindieron homenaje",
        "Die schnellen Füchse springen über den faulen Hund hinweg",
    ] {
        let rig = TestRig()
        await rig.transcriber.setHandler { _ in
            TranscriptionResult(text: text, words: [])
        }
        _ = try await rig.startAndWait(expanded: false, destination: .none)
        rig.emitTone(seconds: 1.0, amplitude: 0.01)
        rig.emitSilence(seconds: 0.4)
        let committed = await rig.advanceUntil(timeout: 2) {
            rig.log.segments.count == 1
        }
        #expect(committed)
        let requests = await rig.transcriber.requestCount()
        #expect(requests == 1)
    }
}

@MainActor
@Test func previewIsNeverRepaired() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { _ in
        TranscriptionResult(text: foreignText, words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6, amplitude: 0.01)
    let previewed = await rig.advanceUntil(timeout: 2) {
        !rig.log.previews.isEmpty
    }
    #expect(previewed)
    #expect(rig.log.previews.first?.text == foreignText)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 1)
}

@MainActor
@Test func cancelDuringRepairEmitsNothing() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { request in
        if peak(request.samples) >= 0.25 {
            try await Task.sleep(nanoseconds: 300_000_000)
            return TranscriptionResult(text: repairedText, words: [])
        }
        return TranscriptionResult(text: foreignText, words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let repairStarted = await rig.advanceUntilRequests(atLeast: 2, timeout: 2)
    #expect(repairStarted)
    rig.harness.cancel()
    try? await Task.sleep(nanoseconds: 350_000_000)
    #expect(rig.log.segments.isEmpty)
    #expect(rig.log.failures.isEmpty)
    #expect(rig.store.state.activity == .none)
}

@MainActor
@Test func repairDoesNotUseTheSilentRetry() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { request in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index == 1 {
            throw SpeechError.engineFailure("first segment failed")
        }
        if index == 2 {
            return TranscriptionResult(text: foreignText, words: [])
        }
        if index == 3 {
            return TranscriptionResult(text: repairedText, words: [])
        }
        throw SpeechError.engineFailure("second segment failed")
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let firstCommitted = await rig.advanceUntil(timeout: 3) {
        rig.log.segments.count == 1
    }
    #expect(firstCommitted)
    #expect(rig.log.segments.first?.text == repairedText)
    #expect(rig.log.failures.isEmpty)
    rig.emitTone(seconds: 1.0, amplitude: 0.01)
    rig.emitSilence(seconds: 0.4)
    let failed = await rig.advanceUntil(timeout: 3) {
        rig.store.state.phase == .failed
    }
    #expect(failed)
    let total = calls.withLock { $0 }
    #expect(total == 5)
}

@MainActor
@Test func foreignCheckIsFast() throws {
    let text = "This is an important way to distinguish between some verbs and objects and the find also grabs insight"
    var durations: [Double] = []
    for _ in 0..<100 {
        let begin = ContinuousClock.now
        _ = ForeignLanguageGuard.isForeign(text)
        let elapsed = begin.duration(to: ContinuousClock.now)
        durations.append(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }
    durations.sort()
    let median = durations[durations.count / 2]
    print("METRIC foreign_check_median_ms=\(String(format: "%.3f", median * 1_000))")
    #expect(median < 0.005)
}
