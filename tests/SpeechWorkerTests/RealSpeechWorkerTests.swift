import AVFoundation
import Foundation
import Testing
@testable import AmapoaniSpeech

private func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    return sorted[sorted.count / 2]
}

private func read16kMono(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let buffer = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat,
        frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    let input = buffer.floatChannelData![0]
    let frames = Int(buffer.frameLength)
    let rate = file.processingFormat.sampleRate
    if file.processingFormat.channelCount == 1 && abs(rate - 16_000) < 1 {
        return Array(UnsafeBufferPointer(start: input, count: frames))
    }
    let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    let resampledFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    let converter = AVAudioConverter(from: mono, to: resampledFormat)!
    let sourceBuffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames))!
    sourceBuffer.frameLength = AVAudioFrameCount(frames)
    sourceBuffer.floatChannelData![0].update(from: input, count: frames)
    let capacity = AVAudioFrameCount(Double(frames) * 16_000 / rate) + 1024
    let output = AVAudioPCMBuffer(pcmFormat: resampledFormat, frameCapacity: capacity)!
    var error: NSError?
    var supplied = false
    converter.convert(to: output, error: &error) { _, status in
        if supplied {
            status.pointee = .endOfStream
            return nil
        }
        supplied = true
        status.pointee = .haveData
        return sourceBuffer
    }
    if let error { throw error }
    return Array(
        UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
}

private func resampleTo16k(_ samples: [Float]) -> [Float] {
    let input = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    let converter = AVAudioConverter(from: input, to: outputFormat)!
    let inputBuffer = AVAudioPCMBuffer(
        pcmFormat: input, frameCapacity: AVAudioFrameCount(samples.count))!
    inputBuffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { source in
        inputBuffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
    }
    let capacity = AVAudioFrameCount(samples.count * 2 / 3 + 1024)
    let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity)!
    var error: NSError?
    var supplied = false
    converter.convert(to: output, error: &error) { _, status in
        if supplied {
            status.pointee = .endOfStream
            return nil
        }
        supplied = true
        status.pointee = .haveData
        return inputBuffer
    }
    return Array(
        UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
}

private func speechSamples() async throws -> (samples: [Float], expectedWord: String) {
    if let root = WorkerFixture.environmentRoot,
        let text = try? String(contentsOf: root.appendingPathComponent("fleurs/list.tsv"), encoding: .utf8),
        let line = text.split(separator: "\n").first
    {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        if fields.count >= 2 {
            let url = URL(fileURLWithPath: String(fields[1]))
            if let samples = try? read16kMono(url) {
                return (samples, "traffic")
            }
        }
    }
    let directory = try #require(WorkerFixture.kokoroDirectory)
    let synthesizer = KokoroSpeechSynthesizer(assetsDirectory: directory)
    try await synthesizer.prepare()
    let chunks = try await WorkerFixture.collect(
        synthesizer.synthesize(
            SynthesisRequest(text: "The quick brown fox jumps over the lazy dog.")))
    let samples24 = chunks.flatMap(\.samples)
    return (resampleTo16k(samples24), "quick")
}

private func firstChunkLatency(
    _ synthesizer: any SpeechSynthesizer,
    text: String
) async throws -> Double {
    let start = ContinuousClock.now
    var first: Double?
    for try await chunk in synthesizer.synthesize(SynthesisRequest(text: text)) {
        if first == nil, !chunk.samples.isEmpty {
            first = WorkerFixture.seconds(ContinuousClock.now - start)
        }
    }
    guard let first else {
        throw WorkerTestFailure.worker("no chunk produced")
    }
    return first
}

@Suite("Real speech workers", .serialized)
struct RealSpeechWorkerTests {
    @Test(
        "Real reading and dictation workers serve frames with explicit model folders",
        .enabled(
            if: WorkerFixture.kokoroDirectory != nil && WorkerFixture.parakeetDirectory != nil,
            "AMAPOANI_SPEECH_MODELS does not point to Kokoro and Parakeet assets")
    )
    func realWorkersServeBothRoles() async throws {
        let kokoro = try #require(WorkerFixture.kokoroDirectory)
        let parakeet = try #require(WorkerFixture.parakeetDirectory)
        let executable = try WorkerFixture.requireWorker()
        let pool = SpeechEnginePool(
            reading: .reading(executableURL: executable, modelsDirectory: kokoro),
            dictation: .dictation(executableURL: executable, modelsDirectory: parakeet))
        try await pool.synthesizer.prepare()
        #expect(await pool.status(for: .reading) == .ready)
        let text = "The budget is now $2,450, about 12% more than last year."
        let chunks = try await WorkerFixture.collect(
            pool.synthesizer.synthesize(SynthesisRequest(text: text)))
        #expect(!chunks.isEmpty)
        #expect(chunks.allSatisfy { $0.sampleRate == 24_000 })
        let words = chunks.flatMap(\.words)
        #expect(words.contains { $0.range.substring(in: text) == "$2,450" })
        #expect(words.contains { $0.range.substring(in: text) == "12%" })

        try await pool.transcriber.prepare()
        #expect(await pool.status(for: .dictation) == .ready)
        let probe = try await speechSamples()
        let result = try await pool.transcriber.transcribe(
            TranscriptionRequest(samples: probe.samples, language: .english))
        #expect(!result.text.isEmpty)
        #expect(result.text.lowercased().contains(probe.expectedWord))
        #expect(!result.words.isEmpty)
        await pool.shutdown()
        #expect(await pool.status(for: .reading) == .unloaded)
        #expect(await pool.status(for: .dictation) == .unloaded)
    }

    @Test(
        "The process boundary adds at most 30 ms to first sound",
        .enabled(
            if: WorkerFixture.kokoroDirectory != nil,
            "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func firstSoundOverhead() async throws {
        let kokoro = try #require(WorkerFixture.kokoroDirectory)
        let executable = try WorkerFixture.requireWorker()
        let direct = KokoroSpeechSynthesizer(assetsDirectory: kokoro)
        try await direct.prepare()
        let pool = SpeechEnginePool(
            reading: .reading(executableURL: executable, modelsDirectory: kokoro),
            dictation: .dictation(executableURL: executable, modelsDirectory: kokoro))
        try await pool.synthesizer.prepare()
        let text = "The quick brown fox jumps over the lazy dog."
        _ = try await firstChunkLatency(direct, text: text)
        _ = try await firstChunkLatency(pool.synthesizer, text: text)
        var directTimes: [Double] = []
        var workerTimes: [Double] = []
        for index in 0..<9 {
            if index % 2 == 0 {
                directTimes.append(try await firstChunkLatency(direct, text: text))
                workerTimes.append(try await firstChunkLatency(pool.synthesizer, text: text))
            } else {
                workerTimes.append(try await firstChunkLatency(pool.synthesizer, text: text))
                directTimes.append(try await firstChunkLatency(direct, text: text))
            }
        }
        let directMedian = median(directTimes)
        let workerMedian = median(workerTimes)
        let overhead = workerMedian - directMedian
        #expect(overhead <= 0.030)
        await pool.shutdown()
    }
}
