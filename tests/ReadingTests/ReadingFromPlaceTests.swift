import Foundation
import Testing
import AmapoaniCore
import AmapoaniFeatures

@MainActor
@Test func readingFromAPlaceAsksForTheWordAtAndAfterIt() async {
    let harness = ReadingHarness()
    let text = "alpha beta gamma delta"
    let offset = (text as NSString).range(of: "gamma").location
    await harness.send(.startReading(ReadingRequest(
        source: .draft,
        text: text,
        resumeFromUTF16: offset,
        resumeElapsedMilliseconds: 1_000
    )))
    _ = await waitUntilAsync { await !harness.synthesizer.requested.isEmpty }
    let requested = await harness.synthesizer.requested
    #expect(requested.first?.text.hasPrefix("gamma") == true)
    #expect(requested.allSatisfy { !$0.text.contains("alpha") })
    #expect(requested.allSatisfy { !$0.text.contains("beta") })
}

@MainActor
@Test func readingFromAPlaceContinuesTheTimeShown() async {
    let harness = ReadingHarness()
    let text = "alpha beta gamma delta"
    let offset = (text as NSString).range(of: "gamma").location
    await harness.send(.startReading(ReadingRequest(
        source: .draft,
        text: text,
        resumeFromUTF16: offset,
        resumeElapsedMilliseconds: 4_000
    )))
    _ = await waitUntil { harness.playback.isPlaying }
    await drive(harness, milliseconds: 500)
    #expect((harness.store.state.reading?.elapsedMilliseconds ?? 0) >= 4_000)
}

@MainActor
@Test func readingFromAPlaceInFilteredTextStartsAtTheKeptWord() async {
    let harness = ReadingHarness()
    let filter = ReadingFilter(characters: "", terms: "skip")
    let filtered = filter.filter("one skip two three four").text
    let offset = (filtered as NSString).range(of: "three").location
    await harness.send(.startReading(ReadingRequest(
        source: .draft,
        text: filtered,
        resumeFromUTF16: offset,
        resumeElapsedMilliseconds: 2_000
    )))
    _ = await waitUntilAsync { await !harness.synthesizer.requested.isEmpty }
    let requested = await harness.synthesizer.requested
    #expect(requested.first?.text.hasPrefix("three") == true)
    #expect(requested.allSatisfy { !$0.text.contains("skip") })
}
