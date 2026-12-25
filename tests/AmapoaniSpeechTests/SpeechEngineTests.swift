import AVFoundation
import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Speech engines", .serialized)
struct SpeechEngineTests {
    @Test("Kokoro reports missing assets with file names")
    func kokoroMissingAssets() async throws {
        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = KokoroSpeechSynthesizer(assetsDirectory: empty)
        do {
            try await engine.prepare()
            Issue.record("prepare should report missing assets")
        } catch let error as SpeechError {
            guard case .missingAssets(let names) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(names.contains { $0.hasSuffix("manifest.json") })
            #expect(names.contains { $0.contains("KokoroAlbert.mlmodelc") })
            #expect(names.contains { $0.contains("G2PDecoder.mlmodelc") })
        }
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(SynthesisRequest(text: "Hello there.")))
            Issue.record("synthesize should report missing assets")
        } catch let error as SpeechError {
            guard case .missingAssets(let names) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(!names.isEmpty)
        }
    }

    @Test("Parakeet reports missing assets with file names")
    func parakeetMissingAssets() async throws {
        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = ParakeetSpeechTranscriber(assetsDirectory: empty)
        do {
            try await engine.prepare()
            Issue.record("prepare should report missing assets")
        } catch let error as SpeechError {
            guard case .missingAssets(let names) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            for expected in [
                "Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc",
                "JointDecisionv3.mlmodelc", "parakeet_vocab.json",
            ] {
                #expect(names.contains(expected))
            }
        }
    }

    @Test("Kokoro rejects unknown voices and unsupported languages before loading")
    func kokoroRequestValidation() async throws {
        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = KokoroSpeechSynthesizer(assetsDirectory: empty)
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(SynthesisRequest(text: "Hello.", voice: "xx_unknown")))
            Issue.record("unknown voice should throw")
        } catch let error as SpeechError {
            #expect(error == .unknownVoice("xx_unknown"))
        }
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(SynthesisRequest(text: "Hello.", voice: "af_heart", language: .spanish)))
            Issue.record("mismatched voice should throw")
        } catch let error as SpeechError {
            #expect(error == .voiceLanguageMismatch(voice: "af_heart", language: .spanish))
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test("Kokoro refuses German before loading")
    func kokoroRefusesGerman() async throws {
        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = KokoroSpeechSynthesizer(assetsDirectory: empty)
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(SynthesisRequest(text: SpeechPlannerTests.germanParagraph)))
            Issue.record("German should be refused")
        } catch let error as SpeechError {
            #expect(error == .unsupportedLanguage("de"))
        }
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(
                    SynthesisRequest(
                        text: "Hello.", language: .german)))
            Issue.record("Forced German should be refused")
        } catch let error as SpeechError {
            #expect(error == .unsupportedLanguage("de"))
        }
    }

    @Test("Kokoro returns no chunks for empty, symbol-only and emoji-only text")
    func kokoroUnspeakableInput() async throws {
        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = KokoroSpeechSynthesizer(assetsDirectory: empty)
        for text in ["", "   ", "...", "😀😃🎉", "—!?"] {
            let chunks = try await ModelFixture.collect(engine.synthesize(SynthesisRequest(text: text)))
            #expect(chunks.isEmpty)
        }
    }

    @Test("Parakeet validates sample rate and short audio without loading")
    func parakeetInputValidation() async throws {
        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = ParakeetSpeechTranscriber(assetsDirectory: empty)
        do {
            _ = try await engine.transcribe(
                TranscriptionRequest(samples: [Float](repeating: 0, count: 16_000), sampleRate: 48_000))
            Issue.record("wrong sample rate should throw")
        } catch let error as SpeechError {
            #expect(error == .invalidSampleRate(expected: 16_000, actual: 48_000))
        } catch {
            Issue.record("unexpected error \(error)")
        }
        let short = try await engine.transcribe(
            TranscriptionRequest(samples: [Float](repeating: 0, count: 1000)))
        #expect(short.text.isEmpty)
        #expect(short.words.isEmpty)
        let emptyAudio = try await engine.transcribe(TranscriptionRequest(samples: []))
        #expect(emptyAudio == .empty)
    }

    @Test(
        "Kokoro synthesizes timed audio with source ranges",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func kokoroRealSynthesis() async throws {
        let directory = try #require(ModelFixture.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        let text = "The budget is now $2,450, about 12%. The meeting is at 3:30 PM."
        let chunks = try await ModelFixture.collect(engine.synthesize(SynthesisRequest(text: text)))
        #expect(!chunks.isEmpty)
        let totalSamples = chunks.reduce(0) { $0 + $1.samples.count }
        let duration = Double(totalSamples) / 24_000.0
        #expect(totalSamples > 24_000)
        var previousUpper = 0
        var previousEnd = 0.0
        var words: [SpeechWord] = []
        var expectedStart = 0.0
        for chunk in chunks {
            #expect(chunk.sampleRate == 24_000)
            #expect(!chunk.samples.isEmpty)
            #expect(abs(chunk.startTime - expectedStart) < 0.001)
            expectedStart += chunk.duration
            for word in chunk.words {
                #expect(word.range.isValid(in: text))
                #expect(word.range.location >= previousUpper)
                #expect(word.startTime >= previousEnd - 0.0001)
                #expect(word.endTime >= word.startTime)
                #expect(word.endTime <= duration + 0.01)
                previousUpper = word.range.upperBound
                previousEnd = word.endTime
                words.append(word)
            }
        }
        let visible = words.compactMap { $0.range.substring(in: text) }
        #expect(visible.contains("$2,450"))
        #expect(visible.contains("12%"))
        #expect(visible.contains("3:30"))
        #expect(visible.contains("PM"))
        #expect(words.count > 10)
    }

    @Test(
        "Kokoro synthesizes Spanish and mixed-language paragraphs",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func kokoroSpanishAndMixed() async throws {
        let directory = try #require(ModelFixture.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        let text =
            "La reunión se cambió al 14 de marzo a las 3:30 de la tarde, y el presupuesto ahora es de 2450 dólares, un 12% más que el año pasado.\n\n"
            + "The meeting moved to March 14th at 3:30 PM."
        let chunks = try await ModelFixture.collect(
            engine.synthesize(SynthesisRequest(text: text)))
        #expect(!chunks.isEmpty)
        let words = chunks.flatMap(\.words)
        #expect(words.contains { $0.range.substring(in: text) == "2450" })
        #expect(words.contains { $0.range.substring(in: text) == "12%" })
        #expect(words.contains { $0.range.substring(in: text) == "14th" })
        #expect(words.contains { $0.range.substring(in: text) == "3:30" })
        var previousUpper = 0
        for word in words {
            #expect(word.range.isValid(in: text))
            #expect(word.range.location >= previousUpper)
            previousUpper = word.range.upperBound
        }
    }

    @Test(
        "Kokoro cancellation stops within one chunk",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func kokoroCancellation() async throws {
        let directory = try #require(ModelFixture.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        let text = String(
            repeating:
                "The ferry was already pulling away when Clara reached the pier. She stood there for a moment, laughing at herself, and then sat down on her suitcase to wait for the next one. ",
            count: 20)
        let counter = ChunkCounter()
        let firstChunk = AsyncStream<Void>.makeStream()
        let task = Task {
            for try await chunk in engine.synthesize(SynthesisRequest(text: text)) {
                await counter.record(chunk)
                if await counter.count == 1 {
                    firstChunk.continuation.yield(())
                }
            }
        }
        var iterator = firstChunk.stream.makeAsyncIterator()
        let gotFirst: Void? = await iterator.next()
        #expect(gotFirst != nil)
        let cancelStart = Date()
        task.cancel()
        _ = try? await task.value
        let cancelElapsed = Date().timeIntervalSince(cancelStart)
        try await Task.sleep(nanoseconds: 100_000_000)
        let finalCount = await counter.count
        #expect(finalCount <= 2)
        #expect(cancelElapsed < 2.0)
    }

    @Test(
        "Kokoro streams a 100,000-character input lazily with valid ranges",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func kokoroLongInput() async throws {
        let directory = try #require(ModelFixture.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        let unit = "The quick brown fox jumps over the lazy dog. "
        var text = ""
        while text.utf16.count < 100_000 {
            text += unit
        }
        let start = Date()
        var firstChunk: SpeechAudioChunk?
        for try await chunk in engine.synthesize(SynthesisRequest(text: text)) {
            firstChunk = chunk
            break
        }
        let elapsed = Date().timeIntervalSince(start)
        let chunk = try #require(firstChunk)
        #expect(elapsed < 2.0)
        #expect(!chunk.samples.isEmpty)
        #expect(!chunk.words.isEmpty)
        var previousUpper = 0
        for word in chunk.words {
            #expect(word.range.isValid(in: text))
            #expect(word.range.location >= previousUpper)
            #expect(word.range.substring(in: text) == word.text)
            previousUpper = word.range.upperBound
        }
    }

    @Test(
        "Parakeet transcribes 16 kHz audio with word times",
        .enabled(if: ModelFixture.parakeetAvailable, "AMAPOANI_SPEECH_MODELS does not point to Parakeet assets")
    )
    func parakeetRealTranscription() async throws {
        let directory = try #require(ModelFixture.parakeetDirectory)
        let engine = ParakeetSpeechTranscriber(assetsDirectory: directory)
        try await engine.prepare()
        let probe = try await Self.speechSamples()
        let result = try await engine.transcribe(TranscriptionRequest(samples: probe.samples))
        #expect(!result.text.isEmpty)
        #expect(!result.words.isEmpty)
        #expect(result.text.lowercased().contains(probe.expectedWord))
        let duration = Double(probe.samples.count) / 16_000.0
        var previousUpper = 0
        var previousEnd = 0.0
        for word in result.words {
            #expect(word.range.isValid(in: result.text))
            #expect(word.range.location >= previousUpper)
            #expect(word.range.substring(in: result.text) == word.text)
            #expect(word.startTime >= previousEnd - 0.0001)
            #expect(word.endTime >= word.startTime)
            #expect(word.endTime <= duration + 0.05)
            previousUpper = word.range.upperBound
            previousEnd = word.endTime
        }
    }

    static func speechSamples() async throws -> (samples: [Float], expectedWord: String) {
        if let root = ModelFixture.environmentRoot,
            let data = try? String(contentsOf: root.appendingPathComponent("fleurs/list.tsv"), encoding: .utf8),
            let line = data.split(separator: "\n").first
        {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            if fields.count >= 2 {
                let url = URL(fileURLWithPath: String(fields[1]))
                if let samples = try? read16kMono(url) {
                    return (samples, "traffic")
                }
            }
        }
        let directory = try #require(ModelFixture.kokoroDirectory)
        let synthesizer = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await synthesizer.prepare()
        let chunks = try await ModelFixture.collect(
            synthesizer.synthesize(
                SynthesisRequest(text: "The quick brown fox jumps over the lazy dog.")))
        let samples24 = chunks.flatMap(\.samples)
        return (resampleTo16k(samples24), "quick")
    }

    static func read16kMono(_ url: URL) throws -> [Float] {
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
            UnsafeBufferPointer(
                start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    static func resampleTo16k(_ samples: [Float]) -> [Float] {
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
            UnsafeBufferPointer(
                start: output.floatChannelData![0], count: Int(output.frameLength)))
    }
}

actor ChunkCounter {
    private(set) var count = 0
    private(set) var chunks: [SpeechAudioChunk] = []

    func record(_ chunk: SpeechAudioChunk) {
        count += 1
        chunks.append(chunk)
    }
}
