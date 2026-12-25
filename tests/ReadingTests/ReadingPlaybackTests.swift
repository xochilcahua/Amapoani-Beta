import Foundation
import Testing
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop
import AmapoaniFeatures

@Suite("Reading coordinator playback")
struct ReadingPlaybackTests {
    @MainActor
    @Test("Start plays as soon as the first chunk arrives")
    func playsOnFirstChunk() async throws {
        let harness = ReadingHarness()
        let taskID = try await harness.begin(source: .draft, draft: "Hello world.")
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(await harness.synthesizer.prepareCount == 1)
        let requested = await harness.synthesizer.requested
        #expect(requested.count == 1)
        let request = try #require(requested.first)
        #expect(request.text == "Hello world.")
        #expect(request.language == .english)
        #expect(request.voices[.english] == "af_heart")
        #expect(request.voices[.spanish] == "em_alex")
        #expect(request.speed == 1.0)
        #expect(harness.playback.playCount == 1)
        #expect(harness.playback.isPlaying)
        #expect(harness.playback.speed == 1.0)
        #expect(harness.store.state.phase == .playing)
        let progress = harness.log.progress(for: taskID)
        let first = try #require(progress.first)
        #expect(first.elapsedMilliseconds == 0)
        #expect(first.totalMilliseconds == 1_000)
        #expect(first.spokenWordRange == TextRange(location: 0, length: 5))
    }

    @MainActor
    @Test("First sound does not wait for the whole phrase to synthesize")
    func playsBeforePhraseFinished() async throws {
        let synth = FakeReadingSynthesizer(
            chunkCount: 5,
            samplesPerChunk: 2_400,
            chunkDelayNanoseconds: 120_000_000)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(source: .draft, draft: "One two three four five.")
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(await harness.synthesizer.producedChunks <= 2)
        #expect(harness.playback.duration <= 0.25)
        #expect(harness.playback.isPlaying)
        #expect(harness.store.state.phase == .playing)
    }

    @MainActor
    @Test("Pause stops playback and progress events, resume continues the same reading")
    func pauseAndResume() async throws {
        let synth = FakeReadingSynthesizer(
            chunkCount: 1,
            samplesPerChunk: 48_000,
            amplitude: 0.25)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(source: .draft, draft: "One two three four five six.")
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        await drive(harness, milliseconds: 300)
        let beforePause = harness.playback.position
        let progressBeforePause = harness.log.progress(for: taskID).count
        #expect(progressBeforePause > 0)
        _ = await harness.send(.togglePlayback)
        #expect(harness.store.state.phase == .paused)
        #expect(harness.playback.pauseCount == 1)
        #expect(!harness.playback.isPlaying)
        let countAtPause = harness.log.progress(for: taskID).count
        await drive(harness, milliseconds: 600)
        #expect(harness.log.progress(for: taskID).count == countAtPause)
        #expect(abs(harness.playback.position - beforePause) < 0.001)
        _ = await harness.send(.togglePlayback)
        #expect(harness.store.state.phase == .playing)
        #expect(harness.playback.isPlaying)
        #expect(harness.playback.playCount == 2)
        await drive(harness, milliseconds: 300)
        #expect(harness.log.progress(for: taskID).count > countAtPause)
        #expect(harness.store.state.reading?.taskID == taskID)
    }

    @MainActor
    @Test("Natural end emits final word progress and finished once")
    func naturalEnd() async throws {
        let harness = ReadingHarness()
        let taskID = try await harness.begin(source: .draft, draft: "Hello there.")
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        await drive(harness, milliseconds: 1_000, stepMilliseconds: 25)
        #expect(await waitUntil { harness.log.finishedIDs.contains(taskID) })
        #expect(harness.log.finishedIDs.filter { $0 == taskID }.count == 1)
        let progress = harness.log.progress(for: taskID)
        let final = try #require(progress.last)
        #expect(final.elapsedMilliseconds == 1_000)
        #expect(final.totalMilliseconds == 1_000)
        #expect(final.spokenWordRange == TextRange(location: 6, length: 6))
        #expect(harness.log.events(for: taskID).last == .finished(taskID: taskID))
        #expect(harness.store.state.activity == .none)
        #expect(harness.store.state.phase == .idle)
        #expect(harness.store.state.draft == "Hello there.")
        harness.coordinator.stop(taskID: taskID)
        #expect(harness.log.events(for: taskID).last == .finished(taskID: taskID))
        #expect(harness.playback.stopCount >= 1)
    }

    @MainActor
    @Test("Progress fires at every new word and more than four times a second")
    func progressWordsAndRate() async throws {
        let text = "One two three four five six."
        let synth = FakeReadingSynthesizer(
            chunkCount: 1,
            samplesPerChunk: 48_000,
            amplitude: 0.25)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(source: .draft, draft: text)
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        await drive(harness, milliseconds: 2_000, stepMilliseconds: 20)
        #expect(await waitUntil { harness.log.finishedIDs.contains(taskID) })
        let progress = harness.log.progress(for: taskID)
        let ranges = Set(progress.compactMap(\.spokenWordRange))
        let words = expectedWordRanges(in: text).map { TextRange(location: $0.location, length: $0.length) }
        for word in words {
            #expect(ranges.contains(word))
        }
        #expect(progress.count >= 12)
        for item in progress {
            #expect(item.totalMilliseconds <= 2_000)
            #expect(item.elapsedMilliseconds <= item.totalMilliseconds)
            if let range = item.spokenWordRange {
                #expect(range.location >= 0)
                #expect(range.length > 0)
                #expect(range.location + range.length <= text.utf16.count)
            }
        }
    }

    @MainActor
    @Test("Engine words without timing get spread over the remaining audio")
    func missingTimingWords() async throws {
        let text = "One two three."
        let synth = FakeReadingSynthesizer(
            chunkCount: 1,
            samplesPerChunk: 48_000,
            amplitude: 0.25,
            emitWords: false)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(source: .draft, draft: text)
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        await drive(harness, milliseconds: 2_000, stepMilliseconds: 20)
        #expect(await waitUntil { harness.log.finishedIDs.contains(taskID) })
        let progress = harness.log.progress(for: taskID)
        let ranges = Set(progress.compactMap(\.spokenWordRange))
        let words = expectedWordRanges(in: text)
        for word in words {
            #expect(ranges.contains(TextRange(location: word.location, length: word.length)))
        }
        let finalRange = try #require(progress.last?.spokenWordRange)
        #expect(finalRange.location == words.last?.location)
        #expect(finalRange.length == words.last?.length)
        #expect(progress.last?.elapsedMilliseconds == 2_000)
    }

    @MainActor
    @Test("Partially timed last words fill the remaining phrase audio")
    func partialTimingWords() async throws {
        let text = "One two three."
        let synth = FakeReadingSynthesizer(
            chunkCount: 2,
            samplesPerChunk: 24_000,
            amplitude: 0.25,
            timedWordLimit: 1,
            wordChunkLimit: 1)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(source: .draft, draft: text)
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        await drive(harness, milliseconds: 2_000, stepMilliseconds: 20)
        #expect(await waitUntil { harness.log.finishedIDs.contains(taskID) })
        let progress = harness.log.progress(for: taskID)
        let ranges = Set(progress.compactMap(\.spokenWordRange))
        for word in expectedWordRanges(in: text) {
            #expect(ranges.contains(TextRange(location: word.location, length: word.length)))
        }
        #expect(progress.last?.spokenWordRange == TextRange(location: 8, length: 6))
    }

    @MainActor
    @Test("Seek within audio updates the highlight at once and seek beyond waits")
    func seekWithinAndBeyond() async throws {
        let withinSynth = FakeReadingSynthesizer(
            chunkCount: 1,
            samplesPerChunk: 48_000,
            amplitude: 0.25)
        let within = ReadingHarness(synthesizer: withinSynth)
        let withinID = try await within.begin(
            source: .draft, draft: "One two three four five six.")
        defer { within.coordinator.stop(taskID: withinID) }
        #expect(await waitUntil { within.log.playingIDs.contains(withinID) })
        #expect(await waitUntil { within.playback.isFinishedAppending })
        await drive(within, milliseconds: 100)
        let before = within.log.progress(for: withinID).count
        _ = await within.send(.seek(toMilliseconds: 1_000))
        #expect(await waitUntil { within.log.progress(for: withinID).count > before })
        #expect(within.playback.seekRequests.last == 1.0)
        let afterSeek = try #require(within.log.progress(for: withinID).last)
        #expect(afterSeek.elapsedMilliseconds == 1_000)
        #expect(afterSeek.spokenWordRange == TextRange(location: 14, length: 4))
        #expect(within.store.state.reading?.elapsedMilliseconds == 1_000)

        let delayedSynth = FakeReadingSynthesizer(
            chunkCount: 10,
            samplesPerChunk: 24_000,
            chunkDelayNanoseconds: 80_000_000)
        let delayed = ReadingHarness(synthesizer: delayedSynth)
        let delayedID = try await delayed.begin(
            source: .draft, draft: "One two three four five six seven eight nine ten.")
        defer { delayed.coordinator.stop(taskID: delayedID) }
        #expect(await waitUntil { delayed.log.playingIDs.contains(delayedID) })
        let eventsBeforeSeek = delayed.log.events(for: delayedID).count
        _ = await delayed.send(.seek(toMilliseconds: 6_000))
        #expect(delayed.playback.position < 6.0)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(delayed.playback.position < 6.0)
        #expect(delayed.log.events(for: delayedID).count == eventsBeforeSeek)
        #expect(await waitUntil(timeoutMilliseconds: 1_500) { delayed.playback.duration >= 6.0 })
        for _ in 0..<20 where !delayed.log.progress(for: delayedID).contains(where: { $0.elapsedMilliseconds >= 5_900 }) {
            await drive(delayed, milliseconds: 100)
        }
        #expect(delayed.log.progress(for: delayedID).contains { $0.elapsedMilliseconds >= 5_900 })
        let landed = try #require(delayed.log.progress(for: delayedID).last { $0.elapsedMilliseconds >= 5_900 })
        #expect(landed.elapsedMilliseconds >= 5_900)
        #expect(landed.elapsedMilliseconds <= 6_500)
        #expect(landed.spokenWordRange != nil)
        #expect(delayed.playback.position >= 5.9)
    }

    @MainActor
    @Test("A seek before the first chunk waits for audio and lands on it")
    func seekBeforeFirstChunk() async throws {
        let synth = FakeReadingSynthesizer(
            chunkCount: 4,
            samplesPerChunk: 24_000,
            firstChunkDelayNanoseconds: 80_000_000)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = SpeechTaskID(rawValue: 611)
        harness.coordinator.start(ReadingStart(
            taskID: taskID,
            request: ReadingRequest(source: .draft, text: "One two three four five six.")))
        defer { harness.coordinator.stop(taskID: taskID) }
        harness.coordinator.seek(taskID: taskID, toMilliseconds: 1_500)
        #expect(harness.playback.seekRequests == [1.5])
        #expect(harness.log.events(for: taskID).isEmpty)
        #expect(await waitUntil(timeoutMilliseconds: 2_000) { harness.playback.duration >= 1.6 })
        for _ in 0..<30 where !harness.log.progress(for: taskID).contains(where: { $0.elapsedMilliseconds >= 1_500 }) {
            await drive(harness, milliseconds: 100)
        }
        #expect(harness.log.progress(for: taskID).contains { $0.elapsedMilliseconds >= 1_500 })
        #expect(harness.playback.position >= 1.5)
        let landed = try #require(harness.log.progress(for: taskID).last { $0.elapsedMilliseconds >= 1_500 })
        #expect(landed.elapsedMilliseconds <= 2_000)
        #expect(landed.spokenWordRange != nil)
    }

    @MainActor
    @Test("Stopping twice is harmless and reports nothing more")
    func stopTwice() async throws {
        let harness = ReadingHarness()
        let taskID = try await harness.begin(source: .draft, draft: "Hello there.")
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        harness.coordinator.stop(taskID: taskID)
        let stopCount = harness.playback.stopCount
        let eventCount = harness.log.events(for: taskID).count
        harness.coordinator.stop(taskID: taskID)
        #expect(harness.playback.stopCount == stopCount)
        #expect(harness.log.events(for: taskID).count == eventCount)
        #expect(!harness.log.finishedIDs.contains(taskID))
        #expect(!harness.log.failures.contains { $0.taskID == taskID })
    }

    @MainActor
    @Test("Pulling more frames than are left ends the reading with the last word first")
    func overshootEndsReading() async throws {
        let harness = ReadingHarness()
        let taskID = try await harness.begin(source: .draft, draft: "Hello there.")
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        harness.playback.advance(seconds: 10_000)
        #expect(await waitUntil { harness.log.finishedIDs.contains(taskID) })
        let events = harness.log.events(for: taskID)
        let lastProgress = try #require(events.compactMap { event -> ReadingProgress? in
            if case .progress(_, let progress) = event { return progress }
            return nil
        }.last)
        #expect(lastProgress.elapsedMilliseconds == 1_000)
        #expect(lastProgress.totalMilliseconds == 1_000)
        #expect(lastProgress.spokenWordRange == TextRange(location: 6, length: 6))
        #expect(events.suffix(2).first == .progress(taskID: taskID, progress: lastProgress))
        #expect(events.last == .finished(taskID: taskID))
        #expect(harness.store.state.activity == .none)
    }

    @MainActor
    @Test("Every 10 ms of played audio shows the word being spoken while the engine is busy")
    func everyTenMillisecondsShowsCurrentWord() async throws {
        let text =
            "The ferry was already pulling away when Clara reached the pier and she stood there laughing at herself."
        let synth = FakeReadingSynthesizer(
            chunkCount: 8,
            samplesPerChunk: 2_400,
            chunkDelayNanoseconds: 40_000_000)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = SpeechTaskID(rawValue: 720)
        harness.coordinator.start(ReadingStart(
            taskID: taskID,
            request: ReadingRequest(source: .draft, text: text)))
        defer { harness.coordinator.stop(taskID: taskID) }
        var samples: [(position: Double, shown: TextRange?)] = []
        var steps = 0
        while !harness.log.finishedIDs.contains(taskID) && steps < 40_000 {
            steps += 1
            harness.playback.advance(seconds: 0.01)
            harness.clock.advance(milliseconds: 10)
            await Task.yield()
            await Task.yield()
            samples.append((harness.playback.position, harness.log.lastRange))
        }
        #expect(harness.log.finishedIDs.contains(taskID))
        let words = await harness.synthesizer.producedWords.sorted { $0.startTime < $1.startTime }
        #expect(!words.isEmpty)
        var indexByRange: [TextRange: Int] = [:]
        for (index, word) in words.enumerated() {
            let range = TextRange(location: word.range.location, length: word.range.length)
            if indexByRange[range] == nil { indexByRange[range] = index }
        }
        var delayMax = 0.0
        var worst = ""
        var compared = 0
        let distinctShown = Set(samples.compactMap(\.shown)).count
        for sample in samples {
            let expected = lastWordIndex(at: sample.position, in: words)
            guard expected >= 0, let shown = sample.shown,
                  let shownIndex = indexByRange[shown], shownIndex < expected else { continue }
            compared += 1
            let delay = (sample.position - words[expected].startTime) * 1_000
            if delay > delayMax {
                delayMax = delay
                worst = "expected \(words[expected].text)@\(words[expected].startTime)"
                    + " shown \(words[shownIndex].text)@\(words[shownIndex].startTime)"
                    + " at \(sample.position)"
            }
        }
        #expect(distinctShown >= 3)
        #expect(delayMax <= 100, "largest word delay \(delayMax) \(worst)")
        print("METRIC fake_delay_max_ms=\(String(format: "%.2f", delayMax)) samples=\(samples.count) compared=\(compared) distinct=\(distinctShown)")
    }

    @MainActor
    @Test("A German quote inside an English Draft does not stop the reading")
    func germanQuoteDoesNotStopReading() async throws {
        let harness = ReadingHarness()
        let text =
            "The ferry was already pulling away when Clara reached the pier. Als Klara am Bahnhof ankam, war der Zug schon abgefahren. She stood there for a moment."
        let taskID = try await harness.begin(source: .draft, draft: text)
        for _ in 0..<100 where !harness.log.finishedIDs.contains(taskID) && harness.log.failures.isEmpty {
            await drive(harness, milliseconds: 100)
        }
        #expect(await waitUntil { harness.log.finishedIDs.contains(taskID) || !harness.log.failures.isEmpty })
        #expect(harness.log.failures.isEmpty)
        #expect(harness.log.finishedIDs.contains(taskID))
    }

    @MainActor
    @Test("Seek while paused reports the new place and speed stays quiet until resume")
    func pausedSeekAndSpeed() async throws {
        let synth = FakeReadingSynthesizer(
            chunkCount: 1,
            samplesPerChunk: 48_000,
            amplitude: 0.25)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(source: .draft, draft: "One two three four five six.")
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        _ = await harness.send(.togglePlayback)
        #expect(harness.store.state.phase == .paused)
        let countAtPause = harness.log.progress(for: taskID).count
        _ = await harness.send(.seek(toMilliseconds: 1_500))
        let countAfterSeek = harness.log.progress(for: taskID).count
        #expect(countAfterSeek == countAtPause + 1)
        #expect(harness.log.progress(for: taskID).last?.elapsedMilliseconds == 1_500)
        _ = await harness.send(.setReadingSpeed(percent: 125))
        await drive(harness, milliseconds: 500)
        #expect(harness.log.progress(for: taskID).count == countAfterSeek)
        #expect(harness.playback.position == 1.5)
        #expect(abs(harness.playback.speed - 1.25) < 0.0001)
        _ = await harness.send(.togglePlayback)
        #expect(harness.store.state.phase == .playing)
        #expect(harness.log.progress(for: taskID).count > countAtPause)
        let resumed = try #require(harness.log.progress(for: taskID).last)
        #expect(resumed.elapsedMilliseconds >= 1_500)
    }

    @MainActor
    @Test("Speed changes act at once without synthesizing again")
    func speedChanges() async throws {
        let harness = ReadingHarness()
        let taskID = try await harness.begin(
            source: .draft,
            draft: "One two three four five six.",
            speedPercent: 75)
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(abs(harness.playback.speed - 0.75) < 0.0001)
        let prepareCount = await harness.synthesizer.prepareCount
        let requestCount = await harness.synthesizer.requested.count
        _ = await harness.send(.setReadingSpeed(percent: 175))
        #expect(abs(harness.playback.speed - 1.75) < 0.0001)
        #expect(harness.store.state.reading?.speedPercent == 175)
        #expect(await harness.synthesizer.prepareCount == prepareCount)
        #expect(await harness.synthesizer.requested.count == requestCount)
        _ = await harness.send(.setReadingSpeed(percent: 1))
        #expect(abs(harness.playback.speed - 0.5) < 0.0001)
        _ = await harness.send(.setReadingSpeed(percent: 999))
        #expect(abs(harness.playback.speed - 2.0) < 0.0001)
        harness.coordinator.setSpeed(taskID: SpeechTaskID(rawValue: taskID.rawValue + 30), percent: 120)
        #expect(abs(harness.playback.speed - 2.0) < 0.0001)
    }

    @MainActor
    @Test("Reading time limit clips generated audio and ends naturally")
    func timeLimit() async throws {
        let synth = FakeReadingSynthesizer(
            chunkCount: 10,
            samplesPerChunk: 24_000,
            amplitude: 0.25,
            chunkDelayNanoseconds: 30_000_000)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(
            source: .draft,
            draft: "One two three four five six seven eight nine ten.",
            maxDurationMilliseconds: 3_500)
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        #expect(abs(harness.playback.duration - 3.5) < 0.001)
        let stoppedEarly = await waitUntilAsync { await harness.synthesizer.cancelCount >= 1 }
        let produced = await harness.synthesizer.producedChunks
        #expect(stoppedEarly || produced >= 10)
        print("METRIC time_limit_produced=\(produced) cancelled=\(stoppedEarly)")
        await drive(harness, milliseconds: 3_500, stepMilliseconds: 25)
        #expect(await waitUntil {
            harness.log.progress(for: taskID).contains { $0.elapsedMilliseconds == 3_500 }
        })
        let progress = harness.log.progress(for: taskID)
        #expect(progress.last?.totalMilliseconds == 3_500)
        #expect(progress.last?.elapsedMilliseconds == 3_500)
        #expect(harness.log.finishedIDs.contains(taskID))
    }

    @MainActor
    @Test("Synthesis stays about sixty seconds ahead and resumes as audio plays")
    func boundedAheadBuffer() async throws {
        let text = (0..<80).map { "Sentence number \($0)." }.joined(separator: " ")
        let synth = FakeReadingSynthesizer(
            chunkCount: 1,
            samplesPerChunk: 8_000,
            sampleRate: 8_000,
            amplitude: 0.25)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(source: .draft, draft: text)
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil(timeoutMilliseconds: 2_000) { harness.log.playingIDs.contains(taskID) })
        #expect(await waitUntil(timeoutMilliseconds: 3_000) { harness.playback.duration >= 59.5 })
        try await Task.sleep(nanoseconds: 40_000_000)
        let producedAtLimit = await harness.synthesizer.requested.count
        #expect(harness.playback.duration <= 61.5)
        #expect(producedAtLimit <= 63)
        harness.clock.advance(milliseconds: 200)
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(await harness.synthesizer.requested.count == producedAtLimit)
        await drive(harness, milliseconds: 5_000, stepMilliseconds: 100)
        #expect(await waitUntilAsync(timeoutMilliseconds: 2_000) {
            await harness.synthesizer.requested.count > producedAtLimit
        })
        #expect(harness.playback.duration - harness.playback.position <= 61.5)
    }

    @MainActor
    @Test("Paragraph pauses match the old natural and compressed tail lengths")
    func paragraphPauses() async throws {
        let text = "First paragraph.\n\nSecond paragraph."
        for (style, expectedPause) in [
            (ReadingPauseStyle.natural, 0.43),
            (ReadingPauseStyle.compressed, 0.18),
        ] {
            let harness = ReadingHarness(settings: ReadingSettings(pauses: style))
            let taskID = try await harness.begin(source: .draft, draft: text)
            defer { harness.coordinator.stop(taskID: taskID) }
            #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
            #expect(await waitUntil { harness.playback.isFinishedAppending })
            let pauses = harness.playback.appendedChunks.filter { chunk in
                !chunk.samples.isEmpty && chunk.samples.allSatisfy { $0 == 0 }
            }
            #expect(pauses.count == 1, "\(style)")
            if let pause = pauses.first {
                #expect(abs(pause.duration - expectedPause) < 0.01, "\(style)")
            }
            let total = harness.playback.appendedChunks.reduce(0) { $0 + $1.duration }
            #expect(abs(total - (2.0 + expectedPause)) < 0.02, "\(style)")
        }

        let sentences = ReadingHarness()
        let sentenceID = try await sentences.begin(
            source: .draft,
            draft: "First sentence. Second sentence.")
        defer { sentences.coordinator.stop(taskID: sentenceID) }
        #expect(await waitUntil { sentences.log.playingIDs.contains(sentenceID) })
        #expect(await waitUntil { sentences.playback.isFinishedAppending })
        let sentencePauses = sentences.playback.appendedChunks.filter { chunk in
            !chunk.samples.isEmpty && chunk.samples.allSatisfy { $0 == 0 }
        }
        #expect(sentencePauses.isEmpty)
        let sentenceTotal = sentences.playback.appendedChunks.reduce(0) { $0 + $1.duration }
        #expect(abs(sentenceTotal - 2.0) < 0.02)
    }

    @MainActor
    @Test("A new reading stops the old synthesis, playback and events immediately")
    func newReadingStopsOld() async throws {
        let synth = FakeReadingSynthesizer(
            chunkCount: 10,
            samplesPerChunk: 2_400,
            chunkDelayNanoseconds: 30_000_000)
        let harness = ReadingHarness(synthesizer: synth)
        let firstID = SpeechTaskID(rawValue: 101)
        let secondID = SpeechTaskID(rawValue: 102)
        harness.coordinator.start(ReadingStart(
            taskID: firstID,
            request: ReadingRequest(source: .draft, text: "First reading.")))
        #expect(await waitUntil { harness.log.playingIDs.contains(firstID) })
        await drive(harness, milliseconds: 100)
        let firstEventsBefore = harness.log.events(for: firstID).count
        let stopsBefore = harness.playback.stopCount
        harness.coordinator.start(ReadingStart(
            taskID: secondID,
            request: ReadingRequest(source: .draft, text: "Second reading.")))
        #expect(harness.playback.stopCount > stopsBefore)
        #expect(!harness.log.events(for: firstID).dropFirst(firstEventsBefore).contains { event in
            switch event {
            case .playing, .progress, .finished, .failed: return true
            }
        })
        #expect(await waitUntil { harness.log.playingIDs.contains(secondID) })
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(harness.log.events(for: firstID).count == firstEventsBefore)
        #expect(!harness.log.finishedIDs.contains(firstID))
        #expect(!harness.log.failures.contains { $0.taskID == firstID })
        #expect(harness.log.playingIDs == [firstID, secondID])
        harness.coordinator.stop(taskID: secondID)
    }

    @MainActor
    @Test("Starting twice at once keeps only the latest reading")
    func startTwiceAtOnce() async throws {
        let synth = FakeReadingSynthesizer(
            preparationDelayNanoseconds: 80_000_000)
        let harness = ReadingHarness(synthesizer: synth)
        let firstID = SpeechTaskID(rawValue: 201)
        let secondID = SpeechTaskID(rawValue: 202)
        harness.coordinator.start(ReadingStart(
            taskID: firstID,
            request: ReadingRequest(source: .draft, text: "First request.")))
        try await Task.sleep(nanoseconds: 15_000_000)
        harness.coordinator.start(ReadingStart(
            taskID: secondID,
            request: ReadingRequest(source: .draft, text: "Second request.")))
        defer { harness.coordinator.stop(taskID: secondID) }
        #expect(await waitUntil(timeoutMilliseconds: 2_000) {
            harness.log.playingIDs.contains(secondID)
        })
        #expect(harness.log.events(for: firstID).isEmpty)
        #expect(harness.log.playingIDs == [secondID])
        let requested = await harness.synthesizer.requested
        #expect(requested.map(\.text) == ["Second request."])
        #expect(harness.playback.isPlaying)
    }

    @MainActor
    @Test("Stopping while preparation, first chunk or ahead buffer is waiting stays silent")
    func stopWhileWaiting() async throws {
        let preparing = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(preparationDelayNanoseconds: 100_000_000))
        let prepareID = SpeechTaskID(rawValue: 301)
        preparing.coordinator.start(ReadingStart(
            taskID: prepareID,
            request: ReadingRequest(source: .draft, text: "Preparing now.")))
        try await Task.sleep(nanoseconds: 10_000_000)
        preparing.coordinator.stop(taskID: prepareID)
        try await Task.sleep(nanoseconds: 120_000_000)
        #expect(preparing.log.events(for: prepareID).isEmpty)
        #expect(preparing.playback.playCount == 0)
        #expect(preparing.playback.stopCount >= 1)
        #expect(await preparing.synthesizer.requested.isEmpty)

        let streaming = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(
                chunkCount: 5,
                samplesPerChunk: 2_400,
                firstChunkDelayNanoseconds: 100_000_000))
        let streamID = SpeechTaskID(rawValue: 302)
        streaming.coordinator.start(ReadingStart(
            taskID: streamID,
            request: ReadingRequest(source: .draft, text: "Waiting for sound.")))
        try await Task.sleep(nanoseconds: 30_000_000)
        streaming.coordinator.stop(taskID: streamID)
        let streamStopped = await waitUntilAsync(timeoutMilliseconds: 5_000) {
            await streaming.synthesizer.cancelCount >= 1
        }
        let streamProduced = await streaming.synthesizer.producedChunks
        #expect(streamStopped || streamProduced >= 5)
        #expect(streaming.log.events(for: streamID).isEmpty)
        #expect(streaming.playback.playCount == 0)

        let bufferedText = (0..<80).map { "Sentence number \($0)." }.joined(separator: " ")
        let buffered = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(
                chunkCount: 1,
                samplesPerChunk: 8_000,
                sampleRate: 8_000,
                amplitude: 0.25))
        let bufferID = try await buffered.begin(source: .draft, draft: bufferedText)
        #expect(await waitUntil(timeoutMilliseconds: 3_000) {
            buffered.log.playingIDs.contains(bufferID) && buffered.playback.duration >= 59.5
        })
        let eventsAtStop = buffered.log.events(for: bufferID).count
        buffered.coordinator.stop(taskID: bufferID)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(buffered.log.events(for: bufferID).count == eventsAtStop)
        #expect(await waitUntil { buffered.clock.waiterCount == 0 })
    }

    @MainActor
    @Test("Preparation, stream, playback, append and seek failures fail once")
    func failurePaths() async throws {
        let prepareFailed = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(
                preparationError: .missingAssets(["manifest.json"])))
        let prepareID = try await prepareFailed.begin(source: .draft, draft: "Hello there.")
        #expect(await waitUntil { prepareFailed.log.failures.count == 1 })
        let prepareFailure = try #require(prepareFailed.log.failures.first)
        #expect(prepareFailure.taskID == prepareID)
        #expect(!prepareFailure.message.isEmpty)
        #expect(prepareFailed.log.playingIDs.isEmpty)
        #expect(prepareFailed.playback.playCount == 0)
        #expect(prepareFailed.store.state.activity == .none)
        #expect(prepareFailed.store.state.message == prepareFailure.message)
        #expect(prepareFailed.store.state.draft == "Hello there.")
        let countAfterPrepare = prepareFailed.log.events(for: prepareID).count
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(prepareFailed.log.events(for: prepareID).count == countAfterPrepare)

        let streamFailed = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(
                chunkCount: 5,
                samplesPerChunk: 2_400,
                chunkDelayNanoseconds: 20_000_000,
                failureAfterChunks: 2,
                failure: .engineFailure("stream broke")))
        let streamID = try await streamFailed.begin(source: .draft, draft: "A long enough sentence.")
        #expect(await waitUntil(timeoutMilliseconds: 1_500) {
            streamFailed.log.failures.count == 1
        })
        #expect(streamFailed.log.failures.first?.taskID == streamID)
        #expect(streamFailed.log.failures.first?.message == "stream broke")
        #expect(streamFailed.store.state.message == "stream broke")
        #expect(streamFailed.store.state.activity == .none)
        #expect(!streamFailed.playback.isPlaying)
        #expect(streamFailed.playback.stopCount >= 1)
        let streamEvents = streamFailed.log.events(for: streamID).count
        await drive(streamFailed, milliseconds: 200)
        #expect(streamFailed.log.events(for: streamID).count == streamEvents)
        #expect(!streamFailed.log.finishedIDs.contains(streamID))

        let playbackFailed = ReadingHarness(
            synthesizer: FakeReadingSynthesizer(
                chunkCount: 10,
                samplesPerChunk: 2_400,
                chunkDelayNanoseconds: 40_000_000))
        let playbackID = try await playbackFailed.begin(source: .draft, draft: "Speaker failure.")
        #expect(await waitUntil { playbackFailed.log.playingIDs.contains(playbackID) })
        playbackFailed.playback.fail(.deviceFailure("speaker gone"))
        #expect(await waitUntil { playbackFailed.log.failures.count == 1 })
        #expect(playbackFailed.log.failures.first?.message == "speaker gone")
        #expect(playbackFailed.store.state.message == "speaker gone")
        #expect(playbackFailed.store.state.activity == .none)
        #expect(!playbackFailed.playback.isPlaying)
        let playbackEvents = playbackFailed.log.events(for: playbackID).count
        #expect(await waitUntilAsync(timeoutMilliseconds: 1_000) {
            await playbackFailed.synthesizer.cancelCount >= 1
        })
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(playbackFailed.log.events(for: playbackID).count == playbackEvents)

        let playFailed = ReadingHarness()
        playFailed.playback.playError = .deviceFailure("play failed")
        let playID = try await playFailed.begin(source: .draft, draft: "Cannot play.")
        #expect(await waitUntil { playFailed.log.failures.count == 1 })
        #expect(playFailed.log.failures.first?.message == "play failed")
        #expect(playFailed.log.playingIDs.isEmpty)
        #expect(playFailed.log.progress(for: playID).isEmpty)
        #expect(playFailed.playback.stopCount >= 1)

        let appendFailed = ReadingHarness()
        appendFailed.playback.appendError = .deviceFailure("append failed")
        let appendID = try await appendFailed.begin(source: .draft, draft: "Cannot append.")
        #expect(await waitUntil { appendFailed.log.failures.count == 1 })
        #expect(appendFailed.log.failures.first?.message == "append failed")
        #expect(appendFailed.log.playingIDs.isEmpty)
        #expect(appendFailed.log.progress(for: appendID).isEmpty)

        let seekFailed = ReadingHarness()
        let seekID = try await seekFailed.begin(source: .draft, draft: "Cannot seek.")
        #expect(await waitUntil { seekFailed.log.playingIDs.contains(seekID) })
        seekFailed.playback.seekError = .deviceFailure("seek failed")
        _ = await seekFailed.send(.seek(toMilliseconds: 500))
        #expect(await waitUntil { seekFailed.log.failures.count == 1 })
        #expect(seekFailed.log.failures.first?.message == "seek failed")
        #expect(seekFailed.store.state.message == "seek failed")
        #expect(seekFailed.store.state.activity == .none)
    }

    @MainActor
    @Test("Stale or wrong-order commands and empty or unsupported starts are safe")
    func wrongOrderAndUnsupported() async throws {
        let harness = ReadingHarness()
        let wrong = SpeechTaskID(rawValue: 999)
        harness.coordinator.pause(taskID: wrong)
        harness.coordinator.resume(taskID: wrong)
        harness.coordinator.seek(taskID: wrong, toMilliseconds: 200)
        harness.coordinator.setSpeed(taskID: wrong, percent: 150)
        harness.coordinator.stop(taskID: wrong)
        #expect(harness.log.events.isEmpty)
        #expect(harness.playback.pauseCount == 0)
        #expect(harness.playback.playCount == 0)
        #expect(harness.playback.stopCount == 0)
        #expect(harness.playback.seekRequests.isEmpty)
        #expect(harness.playback.speed == 1)

        let taskID = try await harness.begin(source: .draft, draft: "One two three four five six.")
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        let pauseCount = harness.playback.pauseCount
        let playCount = harness.playback.playCount
        let stopCount = harness.playback.stopCount
        let seekCount = harness.playback.seekRequests.count
        let eventsCount = harness.log.events(for: taskID).count
        harness.coordinator.pause(taskID: wrong)
        harness.coordinator.resume(taskID: wrong)
        harness.coordinator.seek(taskID: wrong, toMilliseconds: 900)
        harness.coordinator.setSpeed(taskID: wrong, percent: 130)
        harness.coordinator.stop(taskID: wrong)
        #expect(harness.playback.pauseCount == pauseCount)
        #expect(harness.playback.playCount == playCount)
        #expect(harness.playback.stopCount == stopCount)
        #expect(harness.playback.seekRequests.count == seekCount)
        #expect(harness.log.events(for: taskID).count == eventsCount)
        #expect(harness.playback.speed == 1)

        harness.coordinator.pause(taskID: taskID)
        harness.coordinator.pause(taskID: taskID)
        #expect(harness.playback.pauseCount == pauseCount + 1)
        harness.coordinator.resume(taskID: taskID)
        harness.coordinator.resume(taskID: taskID)
        #expect(harness.playback.playCount == playCount + 1)
        #expect(harness.playback.isPlaying)

        let emptyHarness = ReadingHarness()
        let emptyID = SpeechTaskID(rawValue: 501)
        emptyHarness.coordinator.start(ReadingStart(
            taskID: emptyID,
            request: ReadingRequest(source: .draft, text: "   \n")))
        #expect(await waitUntil { emptyHarness.log.failures.count == 1 })
        #expect(emptyHarness.log.failures.first?.taskID == emptyID)
        #expect(emptyHarness.log.failures.first?.message == ReadingMessages.nothingSelected)
        #expect(await emptyHarness.synthesizer.prepareCount == 0)

        let germanHarness = ReadingHarness()
        let germanID = SpeechTaskID(rawValue: 502)
        germanHarness.coordinator.start(ReadingStart(
            taskID: germanID,
            request: ReadingRequest(
                source: .draft,
                text: "Als Klara am Bahnhof ankam, war der Zug schon abgefahren.")))
        #expect(await waitUntil { germanHarness.log.failures.count == 1 })
        #expect(germanHarness.log.failures.first?.taskID == germanID)
        #expect(germanHarness.log.failures.first?.message.contains("not available yet") == true)
        #expect(await germanHarness.synthesizer.prepareCount == 0)
        #expect(await germanHarness.synthesizer.requested.isEmpty)
    }

    @MainActor
    @Test("Changing the voice preference applies to the next reading, not the current one")
    func voiceChangeNextReading() async throws {
        let harness = ReadingHarness(
            settings: ReadingSettings(englishVoice: .heart, spanishVoice: .alex))
        let firstID = try await harness.begin(source: .draft, draft: "First reading.")
        #expect(await waitUntil { harness.log.playingIDs.contains(firstID) })
        let firstRequest = await harness.synthesizer.requested.last
        #expect(firstRequest?.voices[.english] == "af_heart")
        harness.settings.value.englishVoice = .bella
        _ = await harness.send(.setReadingSpeed(percent: 110))
        let stillFirstRequest = await harness.synthesizer.requested.last
        #expect(stillFirstRequest?.voices[.english] == "af_heart")
        _ = await harness.send(.stopReading)
        let secondID = try await harness.begin(source: .draft, draft: "Second reading.")
        defer { harness.coordinator.stop(taskID: secondID) }
        #expect(await waitUntil { harness.log.playingIDs.contains(secondID) })
        let secondRequest = await harness.synthesizer.requested.last
        #expect(secondRequest?.voices[.english] == "af_bella")
    }
}
