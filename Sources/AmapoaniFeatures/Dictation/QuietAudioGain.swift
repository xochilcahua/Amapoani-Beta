import Foundation

enum QuietAudioGain {
    static let minimumPeak: Float = 0.005
    static let targetPeak: Float = 0.5
    static let maximumGain: Float = 1_000

    static func prepare(_ samples: [Float]) -> [Float] {
        var peak: Float = 0
        for sample in samples {
            let magnitude = abs(sample)
            if magnitude > peak { peak = magnitude }
        }
        guard peak > 0, peak < minimumPeak else { return samples }
        let gain = min(targetPeak / peak, maximumGain)
        return samples.map { $0 * gain }
    }
}
