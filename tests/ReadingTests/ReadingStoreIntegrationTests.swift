import Foundation
import Testing
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop
import AmapoaniFeatures

@Suite("Reading with the interaction store")
struct ReadingStoreIntegrationTests {
    @MainActor
    @Test("A thousand random Draft edits never pause or change a Selection reading")
    func selectionNotesWhileListening() async throws {
        let harness = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(
                chunkCount: 1,
                samplesPerChunk: 72_000,
                amplitude: 0.25)
        )
        let taskID = try await harness.begin(
            source: .selection,
            draft: "Selected text for reading.",
            expanded: true)
        _ = harness.store.apply(.changeDraft(
            text: "My notes",
            selection: TextRange(location: 8, length: 0)))
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.store.state.phase == .playing })
        #expect(await waitUntil { harness.log.progress(for: taskID).count >= 1 })
        #expect(harness.store.state.reading?.isEditingDraft == true)
        #expect(harness.store.state.viewState.text == "My notes")
        let baseline = try #require(harness.store.state.reading)
        var seed: UInt64 = 12_345
        func next() -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33)
        }
        for index in 0..<1_000 {
            let event: InteractionEvent
            switch next() % 6 {
            case 0, 1:
                let count = next() % 40
                let text = "note \(index) " + String(repeating: "x", count: count)
                event = .changeDraft(
                    text: text,
                    selection: TextRange(location: min(count, text.utf16.count), length: 0))
            case 2:
                event = .pasteDraft(text: "pasted \(index)")
            case 3:
                event = .pasteAtCursor(text: "insert \(index)")
            case 4:
                let draftCount = harness.store.state.draft.utf16.count
                event = .selectDraft(TextRange(location: min(draftCount, next() % 8), length: 0))
            default:
                event = next() % 2 == 0 ? .clearDraft : .undoDraft
            }
            let effects = harness.store.apply(event)
            #expect(effects.isEmpty, "edit \(index)")
            #expect(harness.store.state.reading == baseline, "edit \(index)")
            #expect(harness.store.state.phase == .playing, "edit \(index)")
            #expect(harness.store.state.isConsistent, "edit \(index)")
        }
        let draftAfterEdits = harness.store.state.draft
        #expect(draftAfterEdits != "My notes")
        #expect(harness.playback.pauseCount == 0)
        #expect(harness.playback.seekRequests.isEmpty)
        #expect(harness.playback.speed == 1)
        #expect(harness.log.failures.isEmpty)

        let followEffects = await harness.send(.showFollowAlong)
        #expect(followEffects.isEmpty)
        #expect(harness.store.state.expandedTextMode == .followAlong)
        #expect(harness.store.state.viewState.text == "Selected text for reading.")
        #expect(harness.store.state.reading?.taskID == taskID)
        #expect(harness.store.state.draft == draftAfterEdits)
        #expect(harness.playback.pauseCount == 0)

        let clickEffects = await harness.send(.clickFollowAlongText)
        #expect(clickEffects.isEmpty)
        #expect(harness.playback.pauseCount == 0)
        #expect(harness.store.state.phase == .playing)

        let draftEffects = await harness.send(.showDraft)
        #expect(draftEffects.isEmpty)
        #expect(harness.store.state.expandedTextMode == .draft)
        #expect(harness.store.state.viewState.text == draftAfterEdits)
        let moreEdits = harness.store.apply(.changeDraft(
            text: "Later note.",
            selection: TextRange(location: 11, length: 0)))
        #expect(moreEdits.isEmpty)
        #expect(harness.store.state.reading == baseline)
        _ = await harness.send(.stopReading)
        #expect(harness.store.state.draft == "Later note.")
        #expect(harness.store.state.activity == .none)
    }

    @MainActor
    @Test("Follow Along shows filtered text while the Draft keeps the original")
    func filteredFollowAlongAndDraft() async throws {
        let original = "Read • this. Subscribe now."
        let expected = ReadingFilter(characters: "•", terms: "subscribe").filter(original).text
        let harness = ReadingHarness(
            settings: ReadingSettings(skippedCharacters: "•", skippedTerms: "subscribe"))
        let taskID = try await harness.begin(
            source: .draft,
            draft: original,
            expanded: true)
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(harness.store.state.reading?.text == expected)
        #expect(harness.store.state.draft == original)
        #expect(harness.store.state.expandedTextMode == .followAlong)
        #expect(harness.store.state.viewState.text == expected)
        let progress = harness.log.progress(for: taskID)
        for item in progress {
            if let range = item.spokenWordRange {
                #expect(range.location >= 0)
                #expect(range.location + range.length <= expected.utf16.count)
            }
        }
        _ = await harness.send(.clickFollowAlongText)
        #expect(harness.store.state.expandedTextMode == .draft)
        #expect(harness.store.state.viewState.text == original)
        #expect(harness.store.state.draft == original)
        #expect(harness.store.state.reading?.text == expected)
        _ = await harness.send(.showFollowAlong)
        #expect(harness.store.state.expandedTextMode == .followAlong)
        #expect(harness.store.state.viewState.text == expected)
    }

    @MainActor
    @Test("Editing the Draft while paused then pressing Play starts a fresh reading")
    func editThenPlayFreshReading() async throws {
        let harness = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(
                chunkCount: 1,
                samplesPerChunk: 48_000,
                amplitude: 0.25))
        let firstID = try await harness.begin(
            source: .draft,
            draft: "Hello world.",
            expanded: true)
        #expect(await waitUntil { harness.log.playingIDs.contains(firstID) })
        await drive(harness, milliseconds: 300)
        _ = await harness.send(.clickFollowAlongText)
        #expect(harness.store.state.phase == .paused)
        #expect(harness.store.state.expandedTextMode == .draft)
        #expect(harness.store.state.reading?.isEditingDraft == true)
        #expect(harness.playback.pauseCount == 1)
        let editEffects = harness.store.apply(.changeDraft(
            text: "Hello edited world.",
            selection: TextRange(location: 19, length: 0)))
        #expect(editEffects.isEmpty)
        #expect(harness.store.state.draft == "Hello edited world.")
        #expect(harness.store.state.reading?.text == "Hello world.")
        #expect(harness.store.state.phase == .paused)
        let firstEventCount = harness.log.events(for: firstID).count
        _ = await harness.send(.togglePlayback)
        let newID = try #require(harness.store.state.activeTaskID)
        #expect(newID != firstID)
        defer { harness.coordinator.stop(taskID: newID) }
        #expect(harness.store.state.reading?.source == .draft)
        #expect(harness.store.state.reading?.text == "Hello edited world.")
        #expect(await waitUntil { harness.log.playingIDs.contains(newID) })
        let requested = await harness.synthesizer.requested
        #expect(requested.last?.text == "Hello edited world.")
        #expect(harness.log.events(for: firstID).count == firstEventCount)
        #expect(!harness.log.finishedIDs.contains(firstID))
        #expect(harness.playback.isPlaying)
    }

    @MainActor
    @Test("Pausing and resuming a Draft reading without edits keeps the same task")
    func pauseResumeWithoutEdit() async throws {
        let harness = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(
                chunkCount: 1,
                samplesPerChunk: 48_000,
                amplitude: 0.25))
        let taskID = try await harness.begin(
            source: .draft,
            draft: "Hello there.",
            expanded: true)
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        await drive(harness, milliseconds: 300)
        _ = await harness.send(.clickFollowAlongText)
        #expect(harness.store.state.phase == .paused)
        let playCount = harness.playback.playCount
        let requestCount = await harness.synthesizer.requested.count
        _ = await harness.send(.togglePlayback)
        #expect(harness.store.state.phase == .playing)
        #expect(harness.store.state.activeTaskID == taskID)
        #expect(harness.store.state.reading?.text == "Hello there.")
        #expect(harness.playback.playCount == playCount + 1)
        #expect(await harness.synthesizer.requested.count == requestCount)
    }

    @MainActor
    @Test("Natural end clears the reading and failures show a message without touching the Draft")
    func naturalEndAndFailureKeepDraft() async throws {
        let harness = ReadingHarness()
        let naturalID = try await harness.begin(source: .draft, draft: "Keep this Draft.")
        #expect(await waitUntil { harness.log.playingIDs.contains(naturalID) })
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        await drive(harness, milliseconds: 1_000, stepMilliseconds: 25)
        #expect(await waitUntil { harness.log.finishedIDs.contains(naturalID) })
        #expect(harness.store.state.activity == .none)
        #expect(harness.store.state.phase == .idle)
        #expect(harness.store.state.draft == "Keep this Draft.")
        #expect(harness.store.state.message.isEmpty)

        let failingSynth = FakeReadingSynthesizer(
            synthesisError: .engineFailure("engine exploded"))
        let failing = ReadingHarness(synthesizer: failingSynth)
        let failID = try await failing.begin(source: .draft, draft: "Never lose me.")
        #expect(await waitUntil { failing.log.failures.count == 1 })
        #expect(failing.log.failures.first?.taskID == failID)
        #expect(failing.store.state.activity == .none)
        #expect(failing.store.state.message == "engine exploded")
        #expect(failing.store.state.viewState.message == "engine exploded")
        #expect(failing.store.state.draft == "Never lose me.")
    }

    @MainActor
    @Test("German draft preparation reports not available yet and leaves the Draft intact")
    func germanKeepsDraft() async throws {
        let harness = ReadingHarness()
        let german =
            "Als Klara am Bahnhof ankam, war der Zug schon abgefahren. Sie musste lachen, setzte sich auf ihren Koffer und wartete auf den nächsten."
        _ = harness.store.apply(.changeDraft(
            text: german,
            selection: TextRange(location: german.utf16.count, length: 0)))
        let preparation = harness.prepare(text: harness.store.state.draft, source: .draft)
        guard case .message(let message) = preparation else {
            Issue.record("German should produce a message")
            return
        }
        _ = harness.store.apply(.setMessage(message))
        #expect(harness.store.state.viewState.message.contains("not available yet"))
        #expect(harness.store.state.draft == german)
        #expect(harness.store.state.activity == .none)
        #expect(harness.store.state.activeTaskID == nil)
        #expect(await harness.synthesizer.prepareCount == 0)
        #expect(await harness.synthesizer.requested.isEmpty)
    }
}
