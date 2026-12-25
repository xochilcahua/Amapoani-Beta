import AVFoundation
import Foundation
import Testing
@testable import AmapoaniSpeech

private nonisolated(unsafe) var allocationTargetThread: UInt = 0
private nonisolated(unsafe) var allocationHitCount: Int = 0

func blockCurrentThread(milliseconds: Int) {
    Thread.sleep(forTimeInterval: Double(milliseconds) / 1_000)
}

enum AudioTestSupport {
    static func tone(
        sampleRate: Double,
        frameCount: Int,
        frequency: Double = 440,
        amplitude: Float = 0.5,
        startFrame: Int = 0
    ) -> [Float] {
        guard frameCount > 0 else { return [] }
        return (0..<frameCount).map { index in
            let phase = 2 * Double.pi * frequency * Double(startFrame + index) / sampleRate
            return amplitude * Float(sin(phase))
        }
    }

    static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return sqrt(sum / Double(samples.count))
    }

    static func rms(_ samples: ArraySlice<Float>) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return sqrt(sum / Double(samples.count))
    }

    static func maxAbs(_ samples: [Float]) -> Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    static func db(_ value: Double) -> Double {
        20 * log10(max(value, 1e-12))
    }

    static func chunk(
        sampleRate: Int = 24_000,
        frameCount: Int = 2_400,
        startTime: Double,
        frequency: Double = 440,
        amplitude: Float = 0.5,
        words: [SpeechWord] = []
    ) -> SpeechAudioChunk {
        let samples = tone(
            sampleRate: Double(sampleRate),
            frameCount: frameCount,
            frequency: frequency,
            amplitude: amplitude)
        return SpeechAudioChunk(
            samples: samples, sampleRate: sampleRate, startTime: startTime, words: words)
    }

    @MainActor
    static func waitFor(
        timeout: TimeInterval = 2,
        _ condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(timeout * 1000)))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 500_000)
        }
        return condition()
    }

    static func bakeoffRoot() -> URL? {
        guard let value = ProcessInfo.processInfo.environment["AMAPOANI_BAKEOFF"], !value.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: value, isDirectory: true)
    }

    static func parakeetDirectory() -> URL? {
        guard let value = ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"], !value.isEmpty else {
            return nil
        }
        let root = URL(fileURLWithPath: value, isDirectory: true)
        let fm = FileManager.default
        for candidate in [
            root,
            root.appendingPathComponent("parakeet-ultra", isDirectory: true),
            root.appendingPathComponent("models/parakeet-ultra", isDirectory: true),
        ] {
            if fm.fileExists(atPath: candidate.appendingPathComponent("Encoder.mlmodelc").path) {
                return candidate
            }
        }
        return nil
    }

    static var parakeetAvailable: Bool {
        parakeetDirectory() != nil
    }

    static func clipsListURL() -> URL? {
        if let value = ProcessInfo.processInfo.environment["AMAPOANI_FLEURS_CLIPS"], !value.isEmpty {
            let url = URL(fileURLWithPath: value)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let root = bakeoffRoot() {
            let direct = root.appendingPathComponent("clips.tsv")
            if FileManager.default.fileExists(atPath: direct.path) { return direct }
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let scripted = cwd.appendingPathComponent("scripts/bench-speech/clips.tsv")
        if FileManager.default.fileExists(atPath: scripted.path) { return scripted }
        return nil
    }

    static func englishClips() throws -> [(url: URL, text: String)] {
        guard let root = bakeoffRoot(), let listURL = clipsListURL() else { return [] }
        let content = try String(contentsOf: listURL, encoding: .utf8)
        var result: [(URL, String)] = []
        for line in content.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 3, fields[0] == "en" else { continue }
            let url: URL
            if fields[1].hasPrefix("/") {
                url = URL(fileURLWithPath: fields[1])
            } else {
                url = root.appendingPathComponent(fields[1])
            }
            if FileManager.default.fileExists(atPath: url.path) {
                result.append((url, fields[2]))
            }
        }
        return result
    }

    static var clipsAvailable: Bool {
        guard let root = bakeoffRoot(), let listURL = clipsListURL() else { return false }
        guard let content = try? String(contentsOf: listURL, encoding: .utf8),
              let first = content.split(separator: "\n").first else { return false }
        let fields = first.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 2 else { return false }
        let url = fields[1].hasPrefix("/")
            ? URL(fileURLWithPath: fields[1])
            : root.appendingPathComponent(fields[1])
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func readAudioFile(_ url: URL) throws -> (samples: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let capacity = AVAudioFrameCount(file.length)
        guard capacity > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            return ([], format.sampleRate)
        }
        try file.read(into: buffer)
        let frames = Int(buffer.frameLength)
        guard frames > 0, let channels = buffer.floatChannelData else {
            return ([], format.sampleRate)
        }
        let channelCount = Int(format.channelCount)
        if channelCount <= 1 {
            return (
                Array(UnsafeBufferPointer(start: channels[0], count: frames)),
                format.sampleRate)
        }
        var samples = [Float](repeating: 0, count: frames)
        for channel in 0..<channelCount {
            let data = channels[channel]
            for index in 0..<frames {
                samples[index] += data[index]
            }
        }
        let scale = 1 / Float(channelCount)
        for index in 0..<frames {
            samples[index] *= scale
        }
        return (samples, format.sampleRate)
    }

    static func audio16k(from url: URL) throws -> [Float] {
        let (samples, rate) = try readAudioFile(url)
        if abs(rate - 16_000) < 0.5 {
            return samples
        }
        let resampler = try AudioResampler(
            inputFormat: AudioFormat(sampleRate: rate, channels: 1),
            outputSampleRate: 16_000)
        var output = resampler.process(samples)
        output.append(contentsOf: resampler.finish())
        return output
    }

    static func rootMeanSquareDecibels(_ samples: [Float]) -> Double {
        db(rms(samples))
    }

    static func peakDecibels(_ samples: [Float]) -> Double {
        db(Double(maxAbs(samples)))
    }

    struct Generator {
        var state: UInt64

        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let bits = (state >> 11) & 0x1F_FFFF_FFFF_FFFF
            return Double(bits) / Double(0x20_0000_0000_0000)
        }

        mutating func uniform() -> Double {
            next() * 2 - 1
        }
    }

    static func whiteNoise(duration: Double, decibels: Double, seed: UInt64) -> [Float] {
        let count = Int(duration * 16_000)
        let target = pow(10, decibels / 20)
        let scale = target * sqrt(3)
        var generator = Generator(state: seed)
        return (0..<count).map { _ in Float(generator.uniform() * scale) }
    }

    static func shapedNoiseCases() -> [(name: String, samples: [Float])] {
        let duration = 4.0
        let count = Int(duration * 16_000)
        let time = (0..<count).map { Double($0) / 16_000 }

        var humGenerator = Generator(state: 11)
        let hum = (0..<count).map { index -> Float in
            let t = time[index]
            let fundamental = 0.03 * sin(2 * Double.pi * 60 * t)
            let second = 0.012 * sin(2 * Double.pi * 120 * t + 0.4)
            let third = 0.006 * sin(2 * Double.pi * 180 * t + 1.1)
            return Float(fundamental + second + third + 0.0008 * humGenerator.uniform())
        }

        var fanGenerator = Generator(state: 23)
        var fanState = 0.0
        let fan = (0..<count).map { index -> Float in
            let input = fanGenerator.uniform()
            fanState += 0.04 * (input - fanState)
            let whine = 0.003 * sin(2 * Double.pi * 220 * Double(index) / 16_000)
            return Float(fanState * 1.8 + whine)
        }

        var clickGenerator = Generator(state: 37)
        let click = (0..<count).map { index -> Float in
            let variance = 0.0015
            var value = variance * clickGenerator.uniform()
            let local = index % 8_000
            if local < 32 {
                let envelope = exp(-Double(local) / 6)
                value += 0.6 * envelope * sin(2 * Double.pi * 2_000 * Double(local) / 16_000)
            }
            return Float(value)
        }

        return [("hum", hum), ("fan", fan), ("clicks", click)]
    }

    @MainActor
    static func countAllocationsDuring(_ body: () -> Void) -> Int {
        typealias Logger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void
        let handle = dlopen("/usr/lib/system/libsystem_malloc.dylib", RTLD_NOW)
        guard let handle, let symbol = dlsym(handle, "malloc_logger") else { return -1 }
        let storage = symbol.assumingMemoryBound(to: Logger.self)
        allocationTargetThread = UInt(bitPattern: pthread_self())
        allocationHitCount = 0
        let logger: Logger = { _, _, _, _, _, _ in
            if UInt(bitPattern: pthread_self()) == allocationTargetThread {
                allocationHitCount += 1
            }
        }
        let previous = storage.pointee
        storage.pointee = logger
        body()
        storage.pointee = previous
        let count = allocationHitCount
        allocationTargetThread = 0
        return count
    }
}
