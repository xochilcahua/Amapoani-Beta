import Foundation
import Testing
import Synchronization
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniDesktop

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@MainActor
@Test func userEditsSurviveOneThousandRandomEditAndSegmentInterleavings() async throws {
    let rig = TestRig()
    let calls = Mutex(0)
    await rig.transcriber.setHandler { _ in
        let index = calls.withLock { value -> Int in
            value += 1
            return value
        }
        return TranscriptionResult(text: "w\(index)", words: [])
    }
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    var rng = SplitMix64(seed: 0xD1C7A7E)
    var expected = ""
    var segmentCount = 0
    for step in 0..<1_000 {
        let choice = rng.next() % 5
        if choice == 0 {
            let before = rig.log.segments.count
            rig.emitTone(seconds: 0.8)
            rig.emitSilence(seconds: 0.4)
            let committed = await rig.advanceUntil(timeout: 3) {
                rig.log.segments.count > before
            }
            try #require(committed, "Segment was not committed at step \(step)")
            let text = try #require(rig.log.segments.last?.text)
            expected = expected.isEmpty ? text : expected + " " + text
            segmentCount += 1
            #expect(rig.store.state.draft == expected)
        } else {
            let marker = "e\(step)"
            var newText = expected
            switch rng.next() % 3 {
            case 0:
                newText = expected.isEmpty ? marker : expected + " " + marker
            case 1:
                newText = marker + " " + expected
            default:
                newText = expected + " " + marker + " tail"
            }
            rig.harness.edit(newText)
            expected = newText
            #expect(rig.store.state.draft == expected)
        }
    }
    #expect(segmentCount > 100)
    rig.harness.finish()
    let finished = await waitFor(timeout: 3) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    #expect(rig.store.state.draft == expected)
    #expect(rig.store.state.phase == .idle)
}

@MainActor
@Test func engineFillersPunctuationAndSpacingArePreserved() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "  um, hello  world!  ", words: []))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "um, hello  world!"
    }
    #expect(finished)
    #expect(rig.store.state.draft == "um, hello  world!")
    let request = await rig.transcriber.request(at: 0)
    #expect(request?.language == .english)
}

@MainActor
@Test func elapsedEventsTrackRecordedAudioTime() async throws {
    let rig = TestRig()
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    rig.emitTone(seconds: 0.5)
    let first = await rig.advanceUntil { rig.log.elapsed.contains { $0.milliseconds == 500 } }
    #expect(first)
    rig.emitTone(seconds: 0.25)
    let second = await rig.advanceUntil { rig.log.elapsed.contains { $0.milliseconds == 750 } }
    #expect(second)
    #expect(rig.log.elapsed.last?.taskID == rig.store.state.activeTaskID)
}

@MainActor
@Test func languageProviderSelectsSpanishRequest() async throws {
    let rig = TestRig(language: .spanish, result: TranscriptionResult(text: "Hola", words: []))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Hola"
    }
    #expect(finished)
    let request = await rig.transcriber.request(at: 0)
    #expect(request?.language == .spanish)
}
