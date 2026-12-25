import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

@Suite("Reading requests from the shell")
@MainActor
struct ReadingRequestTests {
    static func applySkipList(_ harness: ShellHarness) {
        ReadingFilter.save(characters: "•", terms: "subscribe", in: harness.defaults)
    }

    @Test func readAloudFiltersTheSelectionWithTheSkipList() async {
        let harness = ShellHarness()
        harness.shell.start()
        Self.applySkipList(harness)
        harness.selection.selectionResult = .text("Hello • world. Subscribe now.")
        harness.shell.handle(.readAloud)
        await harness.waitUntil { !harness.reading.started.isEmpty }
        #expect(harness.reading.started.first?.request.text == "Hello world. now.")
        #expect(harness.reading.started.first?.request.source == .selection)
    }

    @Test func readAloudFiltersTheDraftAndKeepsItsOriginal() async {
        let harness = ShellHarness()
        harness.shell.start()
        Self.applySkipList(harness)
        harness.selection.selectionResult = .empty
        let original = "Draft • text. Subscribe to the news."
        harness.shell.handle(.changeDraft(text: original, selection: TextRange(location: 0, length: 0)))
        harness.shell.handle(.readAloud)
        await harness.waitUntil { !harness.reading.started.isEmpty }
        #expect(harness.reading.started.first?.request.text == "Draft text. to the news.")
        #expect(harness.reading.started.first?.request.source == .draft)
        #expect(harness.store.state.draft == original)
    }

    @Test func serviceReadFiltersItsText() async {
        let harness = ShellHarness()
        harness.shell.start()
        Self.applySkipList(harness)
        #expect(harness.shell.handleServiceRead(text: "Service • text. Subscribe here.") == nil)
        #expect(harness.reading.started.first?.request.text == "Service text. here.")
        #expect(harness.reading.started.first?.request.source == .selection)
    }

    @Test func skipListThatRemovesEverythingShowsMessageAndKeepsDraft() async {
        let harness = ShellHarness()
        harness.shell.start()
        Self.applySkipList(harness)
        harness.selection.selectionResult = .text("• • •")
        let original = "Keep this draft."
        harness.shell.handle(.changeDraft(text: original, selection: TextRange(location: 0, length: 0)))
        harness.shell.handle(.readAloud)
        await harness.waitUntil { harness.store.state.message.contains("skip list") }
        #expect(harness.store.state.message.contains("skip list"))
        #expect(harness.reading.started.isEmpty)
        #expect(harness.store.state.draft == original)
        #expect(harness.store.state.activity == .none)
        #expect(harness.shell.handleServiceRead(text: "Subscribe") != nil)
        #expect(harness.reading.started.isEmpty)
    }

    @Test func followAlongShowsTheFilteredTextAndMarksItsWords() async throws {
        let suiteName = "local.ahampo.reading.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings: @MainActor () -> ReadingSettings = {
            ReadingSettings.load(from: defaults)
        }
        let synthesizer = FakeReadingSynthesizer(
            chunkCount: 1,
            samplesPerChunk: 48_000,
            amplitude: 0.25)
        let playback = FakeReadingPlayback()
        let clock = ManualReadingClock()
        let coordinator = ReadingCoordinator(
            synthesizer: synthesizer,
            playback: playback,
            clock: clock,
            settings: settings)
        let harness = ShellHarness(
            reading: coordinator,
            readingPreparation: ReadingRequestPreparer(settings: settings),
            defaults: defaults)
        harness.shell.start()
        Self.applySkipList(harness)
        harness.selection.selectionResult = .empty
        let original = "Hello • world. Subscribe now."
        harness.shell.handle(.changeDraft(
            text: original, selection: TextRange(location: original.utf16.count, length: 0)))
        harness.shell.handle(.readAloud)
        await harness.waitUntil { harness.store.state.reading?.phase == .playing }
        let filtered = try #require(harness.store.state.reading?.text)
        #expect(filtered == "Hello world. now.")
        #expect(harness.store.state.draft == original)
        harness.shell.handle(.expand)
        #expect(harness.store.state.expandedTextMode == .followAlong)
        #expect(harness.store.viewState.text == filtered)
        for _ in 0..<20 {
            playback.advance(seconds: 0.05)
            clock.advance(milliseconds: 50)
            await Task.yield()
            await Task.yield()
        }
        let range = try #require(harness.store.viewState.spokenWordRange)
        let shown = (filtered as NSString).substring(
            with: NSRange(location: range.location, length: range.length))
        #expect(["Hello", "world.", "now."].contains(shown))
        #expect(harness.store.state.draft == original)
    }
}
