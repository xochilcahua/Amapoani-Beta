import Foundation
import Testing
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech

@Suite("Seek into a pause third audit")
@MainActor
struct SeekIntoPauseThirdAuditTests {
    private let text = "One, two, three."

    private func chunk(_ location: Int, _ length: Int, at start: Double) -> SpeechAudioChunk {
        SpeechAudioChunk(
            samples: [Float](repeating: 0.25, count: 48_000),
            sampleRate: 24_000,
            startTime: start,
            words: [
                SpeechWord(
                    text: (text as NSString).substring(with: NSRange(location: location, length: length)),
                    range: UTF16Range(location: location, length: length),
                    startTime: start + 0.2,
                    endTime: start + 0.6)
            ])
    }

    private func start(chunkDelayNanoseconds: UInt64 = 0) async throws -> (ReadingHarness, SpeechTaskID) {
        let harness = ReadingHarness(synthesizer: FakeReadingSynthesizer(
            chunkDelayNanoseconds: chunkDelayNanoseconds,
            fixedChunks: [chunk(0, 4, at: 0), chunk(5, 4, at: 2), chunk(10, 6, at: 4)]))
        let taskID = try await harness.begin(source: .draft, draft: text)
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        return (harness, taskID)
    }

    @Test("A seek into the pause after a word reports that word, playing or paused", arguments: [false, true])
    func seekIntoAPauseReportsTheLastWord(paused: Bool) async throws {
        let (harness, taskID) = try await start()
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        _ = await harness.send(.seek(toMilliseconds: 4_300))
        #expect(harness.store.state.reading?.spokenWordRange == TextRange(location: 10, length: 6))
        if paused {
            _ = await harness.send(.togglePlayback)
        }

        _ = await harness.send(.seek(toMilliseconds: 3_500))
        #expect(harness.store.state.reading?.spokenWordRange == TextRange(location: 5, length: 4))
        #expect(harness.log.progress(for: taskID).last?.elapsedMilliseconds == 3_500)
    }

    @Test("A seek before the first word leaves no later word behind")
    func seekBeforeTheFirstWord() async throws {
        let (harness, taskID) = try await start()
        defer { harness.coordinator.stop(taskID: taskID) }
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        _ = await harness.send(.seek(toMilliseconds: 4_300))
        _ = await harness.send(.togglePlayback)

        _ = await harness.send(.seek(toMilliseconds: 0))
        #expect(harness.store.state.reading?.spokenWordRange == TextRange(location: 0, length: 4))
    }

    @Test("A seek beyond the prepared audio reports its last word once the audio arrives")
    func seekBeyondThePreparedAudio() async throws {
        let (harness, taskID) = try await start(chunkDelayNanoseconds: 150_000_000)
        defer { harness.coordinator.stop(taskID: taskID) }
        _ = await harness.send(.togglePlayback)
        _ = await harness.send(.seek(toMilliseconds: 3_500))
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        await drive(harness, milliseconds: 400)

        #expect(harness.playback.position == 3.5)
        #expect(harness.store.state.reading?.spokenWordRange == TextRange(location: 5, length: 4))
    }
}
