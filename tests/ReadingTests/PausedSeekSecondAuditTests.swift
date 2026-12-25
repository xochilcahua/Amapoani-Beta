import Foundation
import Testing
import AmapoaniCore
import AmapoaniFeatures

@Suite("Paused seek second audit")
@MainActor
struct PausedSeekSecondAuditTests {
    private func pausedHarness() async throws -> (ReadingHarness, SpeechTaskID) {
        let synth = FakeReadingSynthesizer(
            chunkCount: 1,
            samplesPerChunk: 48_000,
            amplitude: 0.25)
        let harness = ReadingHarness(synthesizer: synth)
        let taskID = try await harness.begin(
            source: .draft,
            draft: "One two three four five six.")
        #expect(await waitUntil { harness.log.playingIDs.contains(taskID) })
        #expect(await waitUntil { harness.playback.isFinishedAppending })
        await drive(harness, milliseconds: 100)
        _ = await harness.send(.togglePlayback)
        #expect(harness.store.state.phase == .paused)
        return (harness, taskID)
    }

    @Test("A seek while paused reports the word and time of the new place")
    func pausedSeekReportsTheNewPlace() async throws {
        let (harness, taskID) = try await pausedHarness()
        defer { harness.coordinator.stop(taskID: taskID) }
        let before = harness.log.progress(for: taskID).last

        _ = await harness.send(.seek(toMilliseconds: 1_500))

        let reported = await waitUntil {
            harness.log.progress(for: taskID).last?.elapsedMilliseconds == 1_500
        }
        #expect(reported)
        let after = try #require(harness.log.progress(for: taskID).last)
        #expect(after.elapsedMilliseconds == 1_500)
        #expect(after.spokenWordRange != nil)
        #expect(after.spokenWordRange != before?.spokenWordRange)
        #expect(harness.store.state.reading?.elapsedMilliseconds == 1_500)
        #expect(harness.store.state.reading?.spokenWordRange == after.spokenWordRange)
    }

    @Test("Seeking while paused still leaves playback paused")
    func pausedSeekDoesNotResume() async throws {
        let (harness, taskID) = try await pausedHarness()
        defer { harness.coordinator.stop(taskID: taskID) }

        _ = await harness.send(.seek(toMilliseconds: 1_500))

        #expect(harness.playback.position == 1.5)
        #expect(!harness.playback.isPlaying)
        #expect(harness.store.state.phase == .paused)
    }
}
