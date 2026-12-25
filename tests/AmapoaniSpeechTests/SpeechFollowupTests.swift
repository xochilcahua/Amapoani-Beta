import Foundation
import Testing
@testable import AmapoaniSpeech

private struct InjectedStreamFailure: Error, Equatable {}

@Suite("Speech follow-up")
struct SpeechFollowupTests {
    @Test("SynthesisRequest carries one voice per language and validates each")
    func voicesPerLanguage() async throws {
        let request = SynthesisRequest(
            text: "Hello. Hola.",
            voices: [.english: "af_heart", .spanish: "em_alex"],
            language: .spanish)
        let encoded = try JSONEncoder().encode(request)
        let decoded = try JSONDecoder().decode(SynthesisRequest.self, from: encoded)
        #expect(decoded == request)
        #expect(decoded.voices[.english] == "af_heart")
        #expect(decoded.voices[.spanish] == "em_alex")
        #expect(decoded.language == .spanish)

        let empty = try ModelFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: empty) }
        let engine = KokoroSpeechSynthesizer(assetsDirectory: empty)
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(
                    SynthesisRequest(
                        text: SpeechPlannerTests.englishParagraph + "\n\n" + SpeechPlannerTests.spanishParagraph,
                        voices: [.english: "af_heart", .spanish: "em_alex"])))
            Issue.record("missing assets should be reported")
        } catch let error as SpeechError {
            guard case .missingAssets = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(
                    SynthesisRequest(
                        text: SpeechPlannerTests.englishParagraph,
                        voices: [.english: "em_alex"])))
            Issue.record("voice for the wrong language should be refused")
        } catch let error as SpeechError {
            #expect(error == .voiceLanguageMismatch(voice: "em_alex", language: .english))
        }
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(
                    SynthesisRequest(
                        text: SpeechPlannerTests.spanishParagraph,
                        voices: [.spanish: "xx_unknown"])))
            Issue.record("unknown voice should be refused")
        } catch let error as SpeechError {
            #expect(error == .unknownVoice("xx_unknown"))
        }
        do {
            _ = try await ModelFixture.collect(
                engine.synthesize(
                    SynthesisRequest(
                        text: "Hola.",
                        voices: [.spanish: "em_alex"],
                        language: .spanish)))
            Issue.record("forced language with matching voice should reach assets")
        } catch let error as SpeechError {
            guard case .missingAssets = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
    }

    @Test("URLs and question marks stay in one sentence and one word")
    func urlQuestionMark() throws {
        let text =
            "Read https://example.com/watch?v=1&x=2 now. Then https://example.com/end? done."
        let paragraphs = try SpeechTextPlanner.paragraphs(in: text)
        #expect(paragraphs.count == 1)
        let sentences = SpeechTextPlanner.sentences(in: paragraphs[0])
        #expect(sentences.count == 2)
        #expect(sentences[0].text == "Read https://example.com/watch?v=1&x=2 now.")
        #expect(sentences[1].text == "Then https://example.com/end? done.")
        for sentence in sentences {
            #expect(sentence.range.substring(in: text) == sentence.text)
            let words = SourceTextAligner.align(
                source: sentence.text,
                baseOffset: sentence.range.location,
                normalized: sentence.text)
            let texts = words.map(\.text)
            #expect(texts.contains { $0.contains("https://example.com/") && $0.contains("?") })
            for word in words {
                #expect(word.range.substring(in: text) == word.text)
            }
        }
    }

    @Test("Every visible word of the input is covered by a range")
    func everyVisibleWordCovered() throws {
        let source =
            "Read https://example.com/watch?v=1&x=2 for $2,450 by 3:30 PM, it's 12% off — okay?"
        let normalized =
            "Read https://example.com/watch?v=1&x=2 for two thousand four hundred and fifty dollars by three thirty PM, it's twelve percent off okay"
        let words = SourceTextAligner.align(source: source, normalized: normalized)
        let ns = source as NSString
        let visible = Self.visibleWordRanges(in: source)
        #expect(!visible.isEmpty)
        for range in visible {
            let covered = words.contains { word in
                word.range.location <= range.location && word.range.upperBound >= range.upperBound
            }
            #expect(covered, "Uncovered visible word \(ns.substring(with: range))")
        }
        var previousUpper = 0
        for word in words {
            #expect(word.range.isValid(in: source))
            #expect(word.range.location >= previousUpper)
            previousUpper = word.range.upperBound
        }
    }

    @Test(
        "Kokoro uses the voice for each language",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func kokoroVoicesPerLanguage() async throws {
        let directory = try #require(ModelFixture.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        let text =
            SpeechPlannerTests.englishParagraph + "\n\n" + SpeechPlannerTests.spanishParagraph
        let chunks = try await ModelFixture.collect(
            engine.synthesize(
                SynthesisRequest(
                    text: text,
                    voices: [.english: "af_heart", .spanish: "em_alex"])))
        #expect(!chunks.isEmpty)
        let words = chunks.flatMap(\.words)
        #expect(words.count > 20)
        let visible = Self.visibleWordRanges(in: text)
        for range in visible {
            let covered = words.contains { word in
                word.range.location <= range.location && word.range.upperBound >= range.upperBound
            }
            #expect(covered, "Uncovered visible word \((text as NSString).substring(with: range))")
        }
    }

    @Test(
        "Stream failures become SpeechError and cancellation stays CancellationError",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func midStreamErrorWrapping() async throws {
        let directory = try #require(ModelFixture.kokoroDirectory)
        let failing = KokoroSpeechSynthesizer(
            assetsDirectory: directory, foldedGenerator: false,
            streamError: InjectedStreamFailure())
        try await failing.prepare()
        do {
            _ = try await ModelFixture.collect(
                failing.synthesize(SynthesisRequest(text: "Hello there.")))
            Issue.record("stream failure should surface")
        } catch let error as SpeechError {
            guard case .engineFailure = error else {
                Issue.record("wrong error \(error)")
                return
            }
        } catch {
            Issue.record("raw non-SpeechError escaped: \(type(of: error))")
        }
        let cancelling = KokoroSpeechSynthesizer(
            assetsDirectory: directory, foldedGenerator: false,
            streamError: CancellationError())
        try await cancelling.prepare()
        do {
            _ = try await ModelFixture.collect(
                cancelling.synthesize(SynthesisRequest(text: "Hello there.")))
            Issue.record("cancellation should surface")
        } catch is CancellationError {
        } catch {
            Issue.record("cancellation changed type: \(type(of: error))")
        }
    }

    @Test(
        "Cancelling prepare leaves a usable engine",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func prepareCancellation() async throws {
        let directory = try #require(ModelFixture.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        let task = Task {
            try await engine.prepare()
        }
        try await Task.sleep(nanoseconds: 2_000_000)
        task.cancel()
        do {
            try await task.value
        } catch is CancellationError {
        } catch {
            Issue.record("unexpected prepare error \(error)")
        }
        try await engine.prepare()
        let chunks = try await ModelFixture.collect(
            engine.synthesize(SynthesisRequest(text: "Hello there.")))
        #expect(!chunks.isEmpty)
    }

    @Test(
        "The producer itself stops after cancellation",
        .enabled(if: ModelFixture.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func producerStops() async throws {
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
        task.cancel()
        _ = try? await task.value
        let deadline = Date().addingTimeInterval(2.0)
        var active = await engine.activeProducerCount()
        while active > 0 && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
            active = await engine.activeProducerCount()
        }
        #expect(active == 0)
        let finalCount = await counter.count
        #expect(finalCount <= 2)
    }

    @Test("Fake synthesizer records producer cancellation")
    func fakeProducerCancellation() async throws {
        let fake = FakeSpeechSynthesizer(
            chunkCount: 20,
            samplesPerChunk: 240,
            chunkDelayNanoseconds: 60_000_000)
        let task = Task {
            var count = 0
            for try await _ in fake.synthesize(SynthesisRequest(text: "one two")) {
                count += 1
                if count == 1 {
                    await Task.yield()
                }
            }
            return count
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        for try await _ in fake.synthesize(SynthesisRequest(text: "one")) {
            break
        }
        task.cancel()
        _ = try? await task.value
        try await Task.sleep(nanoseconds: 120_000_000)
        let cancelled = await fake.cancelCount
        #expect(cancelled >= 1)
    }

    static func visibleWordRanges(in text: String) -> [NSRange] {
        let pattern = #"[A-Za-z0-9\u00C0-\u024F]+(?:['’\.\-][A-Za-z0-9\u00C0-\u024F]+)*"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
    }
}
