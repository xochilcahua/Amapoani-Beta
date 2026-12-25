import AVFoundation
import Foundation

public final class AudioResampler {
    public let inputFormat: AudioFormat
    public let outputSampleRate: Int
    public private(set) var outputFrameCount = 0
    private let inputPCMFormat: AVAudioFormat?
    private let outputPCMFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var inputBuffer: AVAudioPCMBuffer?
    private var outputBuffer: AVAudioPCMBuffer?

    public init(inputFormat: AudioFormat, outputSampleRate: Int = 16_000) throws {
        guard inputFormat.isValid else { throw AudioError.noInputDevice }
        guard outputSampleRate >= 8_000, outputSampleRate <= 96_000 else {
            throw AudioError.unsupportedSampleRate(outputSampleRate)
        }
        self.inputFormat = inputFormat
        self.outputSampleRate = outputSampleRate
        guard abs(inputFormat.sampleRate - Double(outputSampleRate)) > 0.5 else {
            inputPCMFormat = nil
            outputPCMFormat = nil
            return
        }
        guard let inputPCM = AVAudioFormat(
            standardFormatWithSampleRate: inputFormat.sampleRate, channels: 1),
            let outputPCM = AVAudioFormat(
                standardFormatWithSampleRate: Double(outputSampleRate), channels: 1),
            let converter = AVAudioConverter(from: inputPCM, to: outputPCM)
        else {
            throw AudioError.deviceFailure("Could not create the audio converter.")
        }
        inputPCMFormat = inputPCM
        outputPCMFormat = outputPCM
        configure(converter)
        self.converter = converter
    }

    private func configure(_ converter: AVAudioConverter) {
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        if let none = AVAudioConverterPrimeMethod(rawValue: 2) {
            converter.primeMethod = none
        }
    }

    public func process(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return [] }
        guard inputPCMFormat != nil else {
            outputFrameCount += samples.count
            return samples
        }
        if samples.count <= 4_096 {
            return processSlice(samples)
        }
        var output: [Float] = []
        output.reserveCapacity(
            Int(ceil(Double(samples.count) * Double(outputSampleRate) / inputFormat.sampleRate)) + 2)
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + 4_096)
            output.append(contentsOf: processSlice(Array(samples[offset..<end])))
            offset = end
        }
        return output
    }

    private func processSlice(_ samples: [Float]) -> [Float] {
        guard let inputPCMFormat, let outputPCMFormat, let converter else { return [] }
        if inputBuffer == nil || Int(inputBuffer!.frameCapacity) < samples.count {
            inputBuffer = AVAudioPCMBuffer(
                pcmFormat: inputPCMFormat, frameCapacity: AVAudioFrameCount(samples.count))
        }
        guard let inputBuffer, let inputChannel = inputBuffer.floatChannelData?[0] else {
            return []
        }
        inputBuffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            inputChannel.update(from: source.baseAddress!, count: samples.count)
        }
        let ratio = Double(outputSampleRate) / inputFormat.sampleRate
        let needed = Int(ceil(Double(samples.count) * ratio)) + 512
        if outputBuffer == nil || Int(outputBuffer!.frameCapacity) < needed {
            outputBuffer = AVAudioPCMBuffer(
                pcmFormat: outputPCMFormat, frameCapacity: AVAudioFrameCount(max(needed, 2_048)))
        }
        guard let outputBuffer, let outputChannel = outputBuffer.floatChannelData?[0] else {
            return []
        }
        outputBuffer.frameLength = 0
        var conversionError: NSError?
        var supplied = false
        _ = converter.convert(to: outputBuffer, error: &conversionError) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return inputBuffer
        }
        guard conversionError == nil else { return [] }
        let count = Int(outputBuffer.frameLength)
        guard count > 0 else { return [] }
        outputFrameCount += count
        return Array(UnsafeBufferPointer(start: outputChannel, count: count))
    }

    public func finish() -> [Float] {
        replaceConverter()
        return []
    }

    public func reset() {
        outputFrameCount = 0
        replaceConverter()
    }

    private func replaceConverter() {
        guard let inputPCMFormat, let outputPCMFormat,
              let fresh = AVAudioConverter(from: inputPCMFormat, to: outputPCMFormat)
        else { return }
        configure(fresh)
        converter = fresh
    }
}
