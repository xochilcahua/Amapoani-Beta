import Foundation
import Testing
@testable import AmapoaniFeatures

private func frames(_ value: Float, _ count: Int) -> [Float] {
    [Float](repeating: value, count: count * 320)
}

private func analyze(_ samples: [Float]) -> [Int] {
    var analyzer = DictationSegmentAnalyzer()
    var cuts: [Int] = []
    while let cut = analyzer.cut(available: samples.count, readFrame: { Array(samples[$0]) }) {
        cuts.append(cut)
        analyzer.reset(segmentStart: cut)
        if cuts.count > 8 { break }
    }
    print("CUTS \(cuts) of \(samples.count)")
    return cuts
}

@Test func pauseCutWaitsDeepInsideThePause() {
    var samples: [Float] = []
    samples += frames(0.4, 50)
    samples += frames(0.0, 100)
    samples += frames(0.4, 50)
    let cuts = analyze(samples)
    let first = cuts.first
    #expect(first == 50 * 320 + 4_800)
}

@Test func decayingWordTailIsNotCutOnItsFirstQuietFrame() {
    var samples: [Float] = []
    samples += frames(0.4, 50)
    samples += frames(0.010, 5)
    samples += frames(0.004, 5)
    samples += frames(0.001, 40)
    samples += frames(0.4, 50)
    let cuts = analyze(samples)
    let first = cuts.first
    #expect(first == 50 * 320 + 4_800)
}

@Test
func forcedCutNearTwentySecondsStays() {
    let samples = frames(0.4, 1_000)
    let cuts = analyze(samples)
    let first = cuts.first ?? 0
    #expect(first >= 320_000 - 16_000)
    #expect(first <= 320_000)
}
