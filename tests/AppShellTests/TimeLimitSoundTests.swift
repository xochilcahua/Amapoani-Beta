import Foundation
import Testing
import AmapoaniCore
import AmapoaniFeatures

@MainActor
private final class RecordingDictationSound: DictationSoundPlaying {
    var playCount = 0

    func playTimeLimitSound() {
        playCount += 1
    }
}

@MainActor
@Test func timeLimitAsksForOneSoundOnlyAfterCaptureStopped() {
    let sound = RecordingDictationSound()
    let notifier = DictationTimeLimitNotifier(sound: sound)
    let message = notifier.recordingEnded(.timeLimit, captureStopped: true)
    #expect(sound.playCount == 1)
    #expect(message?.lowercased().contains("time") == true)
}

@MainActor
@Test func timeLimitBeforeCaptureStopsAsksForNothing() {
    let sound = RecordingDictationSound()
    let notifier = DictationTimeLimitNotifier(sound: sound)
    let message = notifier.recordingEnded(.timeLimit, captureStopped: false)
    #expect(sound.playCount == 0)
    #expect(message == nil)
}

@MainActor
@Test func timeLimitIsAnnouncedOnce() {
    let sound = RecordingDictationSound()
    let notifier = DictationTimeLimitNotifier(sound: sound)
    notifier.recordingEnded(.timeLimit, captureStopped: true)
    notifier.recordingEnded(.timeLimit, captureStopped: true)
    #expect(sound.playCount == 1)
}

@MainActor
@Test func stopCancelAndFailureNeverAskForTheSound() {
    for ending in [DictationEnding.stop, .cancel, .failure] {
        let sound = RecordingDictationSound()
        let notifier = DictationTimeLimitNotifier(sound: sound)
        _ = notifier.recordingEnded(ending, captureStopped: true)
        #expect(sound.playCount == 0)
    }
}

@MainActor
@Test func timeLimitKeepsTheTextAlreadyRecognised() throws {
    let store = InteractionStore()
    let effects = store.apply(.startDictation(expanded: true, destination: .none))
    let taskID = try #require(effects.compactMap { effect -> DictationStart? in
        if case .startDictation(let value) = effect { return value }
        return nil
    }.first).taskID
    store.apply(.dictationSegment(taskID: taskID, text: "kept words"))
    store.apply(.toggleDictationPause)
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: ""))
    #expect(store.state.draft.contains("kept words"))
}
