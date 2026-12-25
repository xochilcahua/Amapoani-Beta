import Foundation
import Testing
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech

@MainActor
@Test func readingFromMiddleKeepsLanguagePerSentence() async {
    let harness = ReadingHarness()
    let text = "Hola amigos, esto es una frase en español muy clara. Sí."
    let offset = (text as NSString).range(of: "Sí.").location
    await harness.send(.startReading(ReadingRequest(
        source: .draft,
        text: text,
        language: .automatic,
        resumeFromUTF16: offset,
        resumeElapsedMilliseconds: 1_000
    )))
    _ = await waitUntilAsync { await !harness.synthesizer.requested.isEmpty }
    let requested = await harness.synthesizer.requested
    #expect(requested.first?.text == "Sí.")
    #expect(requested.first?.language == .spanish)
}
