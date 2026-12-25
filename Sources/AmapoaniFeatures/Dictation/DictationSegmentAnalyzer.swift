import Foundation

struct DictationSegmentAnalyzer {
    static let frameSize = 320
    static let pauseFrames = 15
    static let pauseCutOffset = 4_800
    static let minimumSegmentFrames = 8_000
    static let forcedSegmentFrames = 320_000
    static let forcedSearchFrames = 16_000
    static let quietRatio: Float = 0.04

    private(set) var segmentStart: Int
    private(set) var maximumRMS: Float = 0
    private var rmsFrames: [Float] = []

    init(segmentStart: Int = 0) {
        self.segmentStart = max(0, segmentStart)
    }

    mutating func reset(segmentStart: Int) {
        self.segmentStart = max(0, segmentStart)
        rmsFrames.removeAll(keepingCapacity: true)
        maximumRMS = 0
    }

    mutating func cut(
        available: Int,
        readFrame: (Range<Int>) -> [Float]
    ) -> Int? {
        guard available > segmentStart else { return nil }
        let completeFrames = (available - segmentStart) / Self.frameSize
        while rmsFrames.count < completeFrames {
            let start = segmentStart + rmsFrames.count * Self.frameSize
            let samples = readFrame(start..<(start + Self.frameSize))
            guard samples.count == Self.frameSize else { break }
            var sum: Float = 0
            for sample in samples {
                sum += sample * sample
            }
            let rms = (sum / Float(Self.frameSize)).squareRoot()
            rmsFrames.append(rms)
            if rms > maximumRMS { maximumRMS = rms }
            if let cut = pauseCut() {
                return cut
            }
            if let cut = forcedCut() {
                return cut
            }
        }
        return nil
    }

    private func pauseCut() -> Int? {
        guard maximumRMS > 0, let last = rmsFrames.last else { return nil }
        let threshold = maximumRMS * Self.quietRatio
        guard last <= threshold else { return nil }
        var index = rmsFrames.count - 1
        while index > 0, rmsFrames[index - 1] <= threshold {
            index -= 1
        }
        let quietFrames = rmsFrames.count - index
        guard quietFrames >= Self.pauseFrames else { return nil }
        let quietStart = segmentStart + index * Self.frameSize
        var cut = quietStart + Self.pauseCutOffset
        let minimumCut = segmentStart + Self.minimumSegmentFrames
        if cut < minimumCut {
            cut = minimumCut
        }
        let analyzedEnd = segmentStart + rmsFrames.count * Self.frameSize
        guard cut <= analyzedEnd else { return nil }
        return cut
    }

    private func forcedCut() -> Int? {
        guard maximumRMS > 0 else { return nil }
        let analyzedEnd = segmentStart + rmsFrames.count * Self.frameSize
        guard analyzedEnd - segmentStart >= Self.forcedSegmentFrames else { return nil }
        let searchStart = segmentStart + Self.forcedSegmentFrames - Self.forcedSearchFrames
        let firstIndex = max(0, (searchStart - segmentStart) / Self.frameSize)
        let lastIndex = rmsFrames.count - 1
        guard firstIndex <= lastIndex else { return nil }
        var bestIndex = firstIndex
        var bestValue = Float.greatestFiniteMagnitude
        for index in firstIndex...lastIndex {
            let lower = max(0, index - 1)
            let upper = min(rmsFrames.count - 1, index + 1)
            var sum: Float = 0
            for neighbor in lower...upper {
                sum += rmsFrames[neighbor]
            }
            let average = sum / Float(upper - lower + 1)
            if average < bestValue {
                bestValue = average
                bestIndex = index
            }
        }
        let cut = segmentStart + bestIndex * Self.frameSize + Self.frameSize / 2
        guard cut > segmentStart, cut < analyzedEnd else { return nil }
        return cut
    }
}
