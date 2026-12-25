import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Speech contracts and fakes")
struct SpeechContractTests {
    @Test("Contracts round-trip through Codable")
    func contractsAreCodable() throws {
        let request = SynthesisRequest(
            text: "Hello", voice: "af_heart", language: .english, speed: 1.25)
        let encodedRequest = try JSONEncoder().encode(request)
        #expect(try JSONDecoder().decode(SynthesisRequest.self, from: encodedRequest) == request)

        let chunk = SpeechAudioChunk(
            samples: [0.1, -0.2],
            sampleRate: 24_000,
            startTime: 1.5,
            words: [
                SpeechWord(
                    text: "Hello",
                    range: UTF16Range(location: 0, length: 5),
                    startTime: 1.5,
                    endTime: 2.0)
            ])
        let encodedChunk = try JSONEncoder().encode(chunk)
        #expect(try JSONDecoder().decode(SpeechAudioChunk.self, from: encodedChunk) == chunk)

        let result = TranscriptionResult(
            text: "Hola mundo",
            words: [
                SpeechWord(
                    text: "Hola",
                    range: UTF16Range(location: 0, length: 4),
                    startTime: 0.1,
                    endTime: 0.4)
            ])
        let encodedResult = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(TranscriptionResult.self, from: encodedResult) == result)

        let errors: [SpeechError] = [
            .missingAssets(["a", "b"]),
            .unsupportedLanguage("de"),
            .unknownVoice("xx_unknown"),
            .voiceLanguageMismatch(voice: "af_heart", language: .spanish),
            .invalidSampleRate(expected: 16_000, actual: 48_000),
            .engineFailure("boom"),
        ]
        for error in errors {
            let encoded = try JSONEncoder().encode(error)
            #expect(try JSONDecoder().decode(SpeechError.self, from: encoded) == error)
        }
    }

    @Test("UTF16 ranges validate and slice")
    func utf16Ranges() {
        let text = "Hi 😀 there"
        let range = UTF16Range(location: 3, length: 2)
        #expect(range.isValid(in: text))
        #expect(range.substring(in: text) == "😀")
        #expect(!UTF16Range(location: -1, length: 1).isValid(in: text))
        #expect(!UTF16Range(location: 0, length: 100).isValid(in: text))
        #expect(range.upperBound == 5)
    }

    @Test("Fake synthesizer streams chunks with words")
    func fakeSynthesizerStreams() async throws {
        let fake = FakeSpeechSynthesizer(chunkCount: 3, samplesPerChunk: 2400)
        try await fake.prepare()
        let request = SynthesisRequest(text: "One two three four five six")
        let chunks = try await ModelFixture.collect(fake.synthesize(request))
        #expect(chunks.count == 3)
        #expect(await fake.producedChunks == 3)
        #expect(await fake.prepareCount == 1)
        #expect(await fake.requested == [request])
        var previousEnd = 0.0
        var previousUpper = 0
        for (index, chunk) in chunks.enumerated() {
            #expect(chunk.sampleRate == 24_000)
            #expect(chunk.samples.count == 2400)
            #expect(abs(chunk.startTime - Double(index) * 0.1) < 0.0001)
            for word in chunk.words {
                #expect(word.range.isValid(in: request.text))
                #expect(word.range.location >= previousUpper)
                #expect(word.startTime >= previousEnd - 0.0001)
                #expect(word.endTime >= word.startTime)
                previousUpper = word.range.upperBound
                previousEnd = word.endTime
            }
        }
    }

    @Test("Fake synthesizer stops on cancellation within one chunk")
    func fakeSynthesizerCancellation() async throws {
        let fake = FakeSpeechSynthesizer(
            chunkCount: 20,
            samplesPerChunk: 240,
            chunkDelayNanoseconds: 60_000_000)
        let task = Task { () -> Int in
            var count = 0
            for try await _ in fake.synthesize(SynthesisRequest(text: "one two three")) {
                count += 1
            }
            return count
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        for try await _ in fake.synthesize(SynthesisRequest(text: "one")) {
            break
        }
        let produced = await fake.producedChunks
        task.cancel()
        _ = try? await task.value
        await Task.yield()
        try await Task.sleep(nanoseconds: 120_000_000)
        let finalProduced = await fake.producedChunks
        #expect(finalProduced - produced <= 2)
    }

    @Test("Fake synthesizer surfaces validation and preparation errors")
    func fakeSynthesizerErrors() async throws {
        let fake = FakeSpeechSynthesizer(preparationError: .missingAssets(["x"]))
        do {
            try await fake.prepare()
            Issue.record("prepare should throw")
        } catch let error as SpeechError {
            #expect(error == .missingAssets(["x"]))
        }
        let failing = FakeSpeechSynthesizer()
        await failing.setRequestValidator { request in
            request.language == .german ? .unsupportedLanguage("de") : nil
        }
        do {
            _ = try await ModelFixture.collect(
                failing.synthesize(SynthesisRequest(text: "Guten Tag", language: .german)))
            Issue.record("expected unsupported language")
        } catch let error as SpeechError {
            #expect(error == .unsupportedLanguage("de"))
        }
        let empty = try await ModelFixture.collect(failing.synthesize(SynthesisRequest(text: "  ")))
        #expect(empty.isEmpty)
    }

    @Test("Fake transcriber validates sample rate and records requests")
    func fakeTranscriber() async throws {
        let fake = FakeSpeechTranscriber()
        try await fake.prepare()
        let request = TranscriptionRequest(samples: [0, 0, 0], sampleRate: 16_000)
        let result = try await fake.transcribe(request)
        #expect(result == FakeSpeechTranscriber.defaultResult)
        #expect(await fake.requested == [request])
        do {
            _ = try await fake.transcribe(TranscriptionRequest(samples: [0], sampleRate: 48_000))
            Issue.record("expected invalid sample rate")
        } catch let error as SpeechError {
            #expect(error == .invalidSampleRate(expected: 16_000, actual: 48_000))
        }
    }
}

