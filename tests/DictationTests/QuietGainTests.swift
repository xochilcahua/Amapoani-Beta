import Foundation
import Testing
import Synchronization
import AmapoaniCore
@testable import AmapoaniFeatures
import AmapoaniSpeech

private func peak(_ samples: [Float]) -> Float {
    samples.reduce(0) { max($0, abs($1)) }
}

@Test func gainAppliesOnlyBelowTheFiveThousandthPeak() {
    let justBelow = QuietAudioGain.prepare([0.004999, -0.001])
    #expect(abs(peak(justBelow) - 0.5) < 1e-5)
    let atBoundary = QuietAudioGain.prepare([0.005, -0.002])
    #expect(atBoundary == [0.005, -0.002])
    let above = QuietAudioGain.prepare([0.0051, -0.002])
    #expect(above == [0.0051, -0.002])
}

@Test func gainIsCappedAtOneThousand() {
    let capped = QuietAudioGain.prepare([0.0001, -0.0001])
    #expect(abs(peak(capped) - 0.1) < 1e-6)
}

@Test func gainLeavesSilenceAndEmptyInputAlone() {
    #expect(QuietAudioGain.prepare([]) == [])
    #expect(QuietAudioGain.prepare([0, 0, 0]) == [0, 0, 0])
}

@Test func gainNeverClips() {
    for value in stride(from: Float(0.0001), to: 0.005, by: 0.0002) {
        let prepared = QuietAudioGain.prepare([value, -value])
        #expect(peak(prepared) <= 0.5 + 1e-6, "peak \(peak(prepared)) at \(value)")
    }
}

@MainActor
@Test func quietSegmentIsGainedToHalfPeak() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.001)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    let request = await rig.transcriber.request(at: 0)
    let requestPeak = request.map { peak($0.samples) } ?? 0
    #expect(abs(requestPeak - 0.5) < 0.001)
}

@MainActor
@Test func quietPreviewIsGained() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6, amplitude: 0.001)
    let previewed = await rig.advanceUntil(timeout: 2) {
        !rig.log.previews.isEmpty
    }
    #expect(previewed)
    let request = await rig.transcriber.request(at: 0)
    let requestPeak = request.map { peak($0.samples) } ?? 0
    #expect(abs(requestPeak - 0.5) < 0.001)
}

@MainActor
@Test func quietFinalIsGained() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.6, amplitude: 0.001)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    let request = await rig.transcriber.request(at: 0)
    let requestPeak = request.map { peak($0.samples) } ?? 0
    #expect(abs(requestPeak - 0.5) < 0.001)
}

@MainActor
@Test func loudAudioIsNotGained() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.6, amplitude: 0.4)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    let request = await rig.transcriber.request(at: 0)
    let requestPeak = request.map { peak($0.samples) } ?? 0
    #expect(abs(requestPeak - 0.4) < 0.001)
}

@MainActor
@Test func audioAtHalfPeakIsNotGained() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.6, amplitude: 0.5)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    let request = await rig.transcriber.request(at: 0)
    let requestPeak = request.map { peak($0.samples) } ?? 0
    #expect(abs(requestPeak - 0.5) < 0.001)
}

@MainActor
@Test func foreignTextAfterGainIsNotTranscribedTwice() async throws {
    let rig = TestRig()
    await rig.transcriber.setHandler { _ in
        TranscriptionResult(text: "Männi ukkosonti pukapellosen jatkuu yhä", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 1.0, amplitude: 0.001)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 2) {
        rig.log.segments.count == 1
    }
    #expect(committed)
    let requests = await rig.transcriber.requestCount()
    #expect(requests == 1)
}

@MainActor
@Test func retryKeepsTheOriginalSamples() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        if index <= 2 {
            throw SpeechError.engineFailure("engine down")
        }
        return TranscriptionResult(text: "Recovered", words: [])
    }
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.6, amplitude: 0.001)
    rig.harness.finish()
    let failed = await waitFor(timeout: 2) {
        rig.store.state.phase == .failed
    }
    #expect(failed)
    rig.harness.retry()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Recovered"
    }
    #expect(finished)
    let requests = await rig.transcriber.requests
    #expect(requests.count == 3)
    let peaks = requests.map { peak($0.samples) }
    #expect(abs(peaks[2] - 0.5) < 0.001)
    #expect(abs(peaks[2] - peaks[1]) < 0.001)
}
