import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Speech network isolation", .serialized)
struct SpeechNetworkTests {
    @Test("Kokoro missing assets fail with missingAssets and no network")
    func missingKokoro() async throws {
        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = KokoroSpeechSynthesizer(assetsDirectory: empty)
        do {
            try await engine.prepare()
            Issue.record("prepare should throw missingAssets")
        } catch let error as SpeechError {
            guard case .missingAssets(let names) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(!names.isEmpty)
        }
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(SynthesisRequest(text: "Hello from the network test.")))
            Issue.record("synthesize should throw missingAssets")
        } catch let error as SpeechError {
            guard case .missingAssets(let names) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(!names.isEmpty)
        }
    }

    @Test("Parakeet missing assets fail with missingAssets and no network")
    func missingParakeet() async throws {
        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = ParakeetSpeechTranscriber(assetsDirectory: empty)
        do {
            try await engine.prepare()
            Issue.record("prepare should throw missingAssets")
        } catch let error as SpeechError {
            guard case .missingAssets(let names) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(names.contains("Encoder.mlmodelc"))
        }
    }

    @Test(
        "Kokoro with present assets makes no network request",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func presentKokoro() async throws {
        let directory = try #require(ModelFixture.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        let chunks = try await ModelFixture.collect(
            engine.synthesize(
                SynthesisRequest(
                    text: "The budget is now $2,450, about 12% more than last year.")))
        #expect(!chunks.isEmpty)
        #expect(chunks.flatMap(\.words).contains { $0.range.substring(in: "The budget is now $2,450, about 12% more than last year.") == "$2,450" })
    }

    @Test(
        "Parakeet with present assets makes no network request",
        .enabled(if: ModelFixture.parakeetAvailable, "AMAPOANI_SPEECH_MODELS does not point to Parakeet assets")
    )
    func presentParakeet() async throws {
        let directory = try #require(ModelFixture.parakeetDirectory)
        let engine = ParakeetSpeechTranscriber(assetsDirectory: directory)
        try await engine.prepare()
        let probe = try await SpeechEngineTests.speechSamples()
        let result = try await engine.transcribe(TranscriptionRequest(samples: probe.samples))
        #expect(!result.text.isEmpty)
        #expect(!result.words.isEmpty)
    }
}
