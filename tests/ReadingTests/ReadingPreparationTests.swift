import Foundation
import Testing
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop
import AmapoaniFeatures

@Suite("Reading preparation")
struct ReadingPreparationTests {
    @MainActor
    @Test("Text is filtered and resolves language, voice and limits")
    func filteredRequest() async throws {
        let harness = ReadingHarness(
            settings: ReadingSettings(
                skippedCharacters: "•",
                skippedTerms: "subscribe",
                englishVoice: .bella,
                spanishVoice: .dora,
                readingMinutes: 12,
                speedPercent: 135
            )
        )
        _ = harness.store.apply(.changeDraft(
            text: "Draft notes",
            selection: TextRange(location: 11, length: 0)))
        let preparation = harness.prepare(
            text: "Hello • world. Subscribe now.",
            source: .selection
        )
        guard case .ready(let request) = preparation else {
            Issue.record("expected ready request, got \(preparation)")
            return
        }
        let filtered = ReadingFilter(characters: "•", terms: "subscribe")
            .filter("Hello • world. Subscribe now.").text
        #expect(request.source == .selection)
        #expect(request.text == filtered)
        #expect(request.text == "Hello world. now.")
        #expect(request.language == .automatic)
        #expect(request.voice == .bella)
        #expect(request.speedPercent == 135)
        #expect(request.maxDurationMilliseconds == 12 * 60_000)
        #expect(harness.store.state.draft == "Draft notes")
    }

    @MainActor
    @Test("Empty text reports a quiet message")
    func emptyMessages() {
        let harness = ReadingHarness()
        #expect(harness.prepare(text: "  \n", source: .selection) == .message(ReadingMessages.nothingSelected))
        #expect(harness.prepare(text: "", source: .draft) == .message(ReadingMessages.nothingSelected))
        #expect(harness.prepare(text: " \t ", source: .draft) == .message(ReadingMessages.nothingSelected))
    }

    @MainActor
    @Test("A filter that removes all text reports nothing to read and keeps the Draft")
    func filteredEmpty() {
        let harness = ReadingHarness(
            settings: ReadingSettings(skippedCharacters: "•", skippedTerms: "subscribe")
        )
        _ = harness.store.apply(.changeDraft(text: "Original Draft", selection: TextRange(location: 14, length: 0)))
        let fromSelection = harness.prepare(text: "• • •", source: .selection)
        #expect(fromSelection == .message(ReadingMessages.nothingAfterFilter))
        let fromDraft = harness.prepare(text: "Subscribe", source: .draft)
        #expect(fromDraft == .message(ReadingMessages.nothingAfterFilter))
        #expect(harness.store.state.draft == "Original Draft")
    }

    @MainActor
    @Test("German and other unsupported text shows not available yet and never starts the engine")
    func germanAndUnsupported() async throws {
        let german =
            "Als Klara am Bahnhof ankam, war der Zug schon abgefahren. Sie musste lachen, setzte sich auf ihren Koffer und wartete auf den nächsten."
        let harness = ReadingHarness()
        let fromSelection = harness.prepare(text: german, source: .selection)
        guard case .message(let message) = fromSelection else {
            Issue.record("German should return a message: \(fromSelection)")
            return
        }
        #expect(message.contains("not available yet"))
        #expect(message == ReadingMessages.germanUnavailable)
        #expect(harness.store.state.draft.isEmpty)
        #expect(await harness.synthesizer.prepareCount == 0)
        #expect(await harness.synthesizer.requested.isEmpty)

        let fromDraft = harness.prepare(text: german, source: .draft)
        guard case .message(let draftMessage) = fromDraft else {
            Issue.record("German Draft should return a message")
            return
        }
        #expect(draftMessage.contains("not available yet"))
        #expect(ReadingMessages.languageUnavailable("de").contains("not available yet"))
        #expect(ReadingMessages.languageUnavailable("fr").contains("not available yet"))
    }

    @MainActor
    @Test("Draft preparation keeps text, detects Spanish voice and uses default limits")
    func draftDefaults() {
        let harness = ReadingHarness(
            settings: ReadingSettings(
                englishVoice: .michael,
                spanishVoice: .dora,
                readingMinutes: 30,
                speedPercent: 100
            )
        )
        let preparation = harness.prepare(
            text: "Cuando llega la tarde, el puerto se queda muy tranquilo y la gente pasea despacio.",
            source: .draft
        )
        guard case .ready(let request) = preparation else {
            Issue.record("draft preparation failed: \(preparation)")
            return
        }
        #expect(request.source == .draft)
        #expect(request.voice == .dora)
        #expect(request.language == .automatic)
        #expect(request.speedPercent == 100)
        #expect(request.maxDurationMilliseconds == 30 * 60_000)
    }

    @MainActor
    @Test("Explicit language and voice overrides are respected in the prepared request")
    func explicitOverrides() {
        let harness = ReadingHarness(
            settings: ReadingSettings(englishVoice: .heart, spanishVoice: .alex)
        )
        let forced = harness.prepare(
            text: "This is English text.",
            source: .draft,
            language: .spanish,
            speedPercent: 160,
            maxDurationMilliseconds: 45_000
        )
        guard case .ready(let forcedRequest) = forced else {
            Issue.record("forced preparation failed")
            return
        }
        #expect(forcedRequest.language == .spanish)
        #expect(forcedRequest.voice == .alex)
        #expect(forcedRequest.speedPercent == 160)
        #expect(forcedRequest.maxDurationMilliseconds == 45_000)

        let preview = harness.prepare(
            text: "Reference sample.",
            source: .preview,
            voice: .dora
        )
        guard case .ready(let previewRequest) = preview else {
            Issue.record("preview preparation failed")
            return
        }
        #expect(previewRequest.source == .preview)
        #expect(previewRequest.voice == .dora)
    }
}
