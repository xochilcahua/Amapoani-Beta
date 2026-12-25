import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Audio resampler")
struct AudioResamplerTests {
    @Test("Resampler attenuates a 10 kHz tone at 48 kHz by at least 50 dB")
    func attenuatesHighFrequencyAt48k() throws {
        let rate = 48_000.0
        let resampler = try AudioResampler(
            inputFormat: AudioFormat(sampleRate: rate, channels: 1),
            outputSampleRate: 16_000)
        let input = AudioTestSupport.tone(
            sampleRate: rate, frameCount: 2_048 * 40, frequency: 10_000, amplitude: 0.5)
        var output: [Float] = []
        var offset = 0
        while offset < input.count {
            let end = min(input.count, offset + 2_048)
            output.append(contentsOf: resampler.process(Array(input[offset..<end])))
            offset = end
        }
        let expected = Int(floor(Double(input.count) * 16_000 / rate))
        #expect(abs(output.count - expected) <= 2)
        #expect(resampler.outputFrameCount == output.count)
        let inputRMS = AudioTestSupport.rms(input)
        let outputRMS = AudioTestSupport.rms(output)
        let attenuation = AudioTestSupport.db(inputRMS) - AudioTestSupport.db(outputRMS)
        #expect(attenuation >= 50)
        #expect(resampler.finish().isEmpty)
    }

    @Test("Resampler matches length and joins across 44.1 kHz chunks")
    func matchesLengthAndJoinsAt441k() throws {
        let rate = 44_100.0
        let chunkSize = 2_048
        let chunkCount = 10
        let resampler = try AudioResampler(
            inputFormat: AudioFormat(sampleRate: rate, channels: 1),
            outputSampleRate: 16_000)
        let input = AudioTestSupport.tone(
            sampleRate: rate,
            frameCount: chunkSize * chunkCount,
            frequency: 1_000,
            amplitude: 0.5)
        var output: [Float] = []
        for index in 0..<chunkCount {
            let start = index * chunkSize
            output.append(contentsOf: resampler.process(Array(input[start..<(start + chunkSize)])))
        }
        let expected = Int(floor(Double(input.count) * 16_000 / rate))
        #expect(abs(output.count - expected) <= 2)
        let outputRMS = AudioTestSupport.rms(output)
        let expectedRMS = Double(0.5) / sqrt(2)
        #expect(abs(outputRMS - expectedRMS) < 0.03)
        var maximumJump: Float = 0
        for index in 1..<output.count {
            maximumJump = max(maximumJump, abs(output[index] - output[index - 1]))
        }
        let maximumDerivative = Float(2 * Double.pi * 1_000 / 16_000 * 0.5)
        #expect(maximumJump <= maximumDerivative * 1.25)
    }

    @Test("Resampler keeps exact cumulative length for uneven and tiny chunks")
    func matchesLengthForUnevenChunks() throws {
        let cases: [(Double, [Int])] = [
            (44_100, Array(repeating: 160, count: 100)),
            (48_000, [100, 200, 333, 512, 1_024, 2_048, 4_096, 777, 123, 4_095]),
            (48_000, Array(repeating: 1, count: 1_000)),
        ]
        for (rate, sizes) in cases {
            let resampler = try AudioResampler(
                inputFormat: AudioFormat(sampleRate: rate, channels: 1),
                outputSampleRate: 16_000)
            var totalIn = 0
            var totalOut = 0
            for size in sizes {
                let samples = AudioTestSupport.tone(
                    sampleRate: rate, frameCount: size, frequency: 1_000, amplitude: 0.5)
                totalIn += size
                totalOut += resampler.process(samples).count
            }
            let expected = Int(floor(Double(totalIn) * 16_000 / rate))
            #expect(abs(totalOut - expected) <= 2)
        }
    }

    @Test("Resampler resets state and rejects invalid formats")
    func resetsAndRejectsInvalidFormats() throws {
        #expect(throws: AudioError.noInputDevice) {
            _ = try AudioResampler(inputFormat: AudioFormat(sampleRate: 0, channels: 1))
        }
        #expect(throws: AudioError.noInputDevice) {
            _ = try AudioResampler(inputFormat: AudioFormat(sampleRate: 48_000, channels: 0))
        }
        #expect(throws: AudioError.unsupportedSampleRate(0)) {
            _ = try AudioResampler(
                inputFormat: AudioFormat(sampleRate: 48_000, channels: 1),
                outputSampleRate: 0)
        }
        let resampler = try AudioResampler(
            inputFormat: AudioFormat(sampleRate: 48_000, channels: 1),
            outputSampleRate: 16_000)
        let first = resampler.process(
            AudioTestSupport.tone(sampleRate: 48_000, frameCount: 4_800, amplitude: 0.5))
        #expect(first.count == 1_600)
        #expect(resampler.outputFrameCount == 1_600)
        resampler.reset()
        #expect(resampler.outputFrameCount == 0)
        let second = resampler.process(
            AudioTestSupport.tone(sampleRate: 48_000, frameCount: 4_800, amplitude: 0.5))
        #expect(second.count == 1_600)
        #expect(resampler.outputFrameCount == 1_600)
        let passthrough = try AudioResampler(
            inputFormat: AudioFormat(sampleRate: 16_000, channels: 1),
            outputSampleRate: 16_000)
        let input = AudioTestSupport.tone(sampleRate: 16_000, frameCount: 1_000, amplitude: 0.25)
        #expect(passthrough.process(input) == input)
        #expect(passthrough.process([]).isEmpty)
    }
}
