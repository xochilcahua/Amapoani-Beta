import Foundation
import Testing
import AmapoaniCore

@MainActor
private func hiddenStore(idleMilliseconds: UInt64, keepLoaded: Bool = false, at now: UInt64 = 0) -> InteractionStore {
    let store = InteractionStore()
    store.apply(.show(now: now))
    store.apply(.setPolicy(idleMilliseconds: idleMilliseconds, keepLoaded: keepLoaded, now: now))
    store.apply(.hide(now: now))
    return store
}

@MainActor
@Test func automaticUnloadRunsAfterTheIntervalWhenHidden() {
    let store = hiddenStore(idleMilliseconds: 1_000)
    store.apply(.changeDraft(text: "keep me", selection: TextRange(location: 7, length: 0)))
    let early = store.apply(.tick(now: 999))
    #expect(early.isEmpty)
    #expect(store.state.draft == "keep me")
    let effects = store.apply(.tick(now: 1_000))
    #expect(effects == [.unloadSpeechWorkers(reading: true, dictation: true)])
    #expect(store.state.draft.isEmpty)
    #expect(store.state.cursor == nil)
    #expect(store.state.selection == nil)
    #expect(store.state.hiddenSinceMilliseconds == nil)
    #expect(store.state.canUndoDraft == false)
    #expect(store.apply(.tick(now: 2_000)).isEmpty)
}

@MainActor
@Test func automaticUnloadDoesNotRunWhileVisible() {
    let store = InteractionStore()
    store.apply(.show(now: 0))
    store.apply(.setPolicy(idleMilliseconds: 1_000, keepLoaded: false, now: 0))
    store.apply(.changeDraft(text: "visible", selection: TextRange(location: 7, length: 0)))
    #expect(store.apply(.tick(now: 50_000)).isEmpty)
    #expect(store.state.draft == "visible")
    store.apply(.hide(now: 50_000))
    #expect(store.apply(.tick(now: 50_999)).isEmpty)
    #expect(store.apply(.tick(now: 51_000)) == [.unloadSpeechWorkers(reading: true, dictation: true)])
    #expect(store.state.draft.isEmpty)
}

@MainActor
@Test func automaticUnloadDoesNotRunWhileBusy() {
    let dictation = hiddenStore(idleMilliseconds: 1_000)
    dictation.apply(.startDictation(expanded: false, destination: .none))
    #expect(dictation.apply(.tick(now: 50_000)).isEmpty)
    #expect(dictation.state.dictation != nil)
    let reading = hiddenStore(idleMilliseconds: 1_000)
    reading.apply(.startReading(ReadingRequest(source: .draft, text: "Hello")))
    #expect(reading.apply(.tick(now: 50_000)).isEmpty)
    #expect(reading.state.reading != nil)
}

@MainActor
@Test func automaticUnloadWaitsWhileKeepLoaded() {
    let store = hiddenStore(idleMilliseconds: 1_000, keepLoaded: true)
    store.apply(.changeDraft(text: "kept", selection: TextRange(location: 4, length: 0)))
    #expect(store.apply(.tick(now: 50_000)).isEmpty)
    #expect(store.state.draft == "kept")
    store.apply(.setPolicy(idleMilliseconds: 1_000, keepLoaded: false, now: 50_000))
    #expect(store.apply(.tick(now: 50_999)).isEmpty)
    #expect(store.state.draft == "kept")
    #expect(store.apply(.tick(now: 51_000)) == [.unloadSpeechWorkers(reading: true, dictation: true)])
    #expect(store.state.draft.isEmpty)
}

@MainActor
@Test func automaticUnloadClockRestartsOnEveryHide() {
    let store = hiddenStore(idleMilliseconds: 1_000, at: 0)
    store.apply(.changeDraft(text: "draft", selection: TextRange(location: 5, length: 0)))
    #expect(store.apply(.tick(now: 500)).isEmpty)
    store.apply(.hide(now: 800))
    #expect(store.state.hiddenSinceMilliseconds == 800)
    #expect(store.apply(.tick(now: 1_700)).isEmpty)
    #expect(store.state.draft == "draft")
    #expect(store.apply(.tick(now: 1_800)) == [.unloadSpeechWorkers(reading: true, dictation: true)])
}

@MainActor
@Test func showClearsHiddenClockUntilNextHide() {
    let store = hiddenStore(idleMilliseconds: 1_000, at: 0)
    store.apply(.changeDraft(text: "draft", selection: TextRange(location: 5, length: 0)))
    store.apply(.show(now: 500))
    #expect(store.state.hiddenSinceMilliseconds == nil)
    store.apply(.hide(now: 700))
    #expect(store.state.hiddenSinceMilliseconds == 700)
    #expect(store.apply(.tick(now: 1_600)).isEmpty)
    #expect(store.state.draft == "draft")
    #expect(store.apply(.tick(now: 1_700)) == [.unloadSpeechWorkers(reading: true, dictation: true)])
}

@MainActor
@Test func hideDuringSpeechDoesNotStartUnloadClock() throws {
    let store = InteractionStore()
    store.apply(.show(now: 0))
    store.apply(.setPolicy(idleMilliseconds: 1_000, keepLoaded: false, now: 0))
    let dictationEffects = store.apply(.startDictation(expanded: false, destination: .none))
    let dictationTask = try #require(dictationEffects.compactMap { effect -> SpeechTaskID? in
        if case .startDictation(let start) = effect { return start.taskID }
        return nil
    }.first)
    store.apply(.changeDraft(text: "keep", selection: TextRange(location: 4, length: 0)))
    let beforeHide = store.state
    let dictationHide = store.apply(.hide(now: 100))
    #expect(dictationHide.isEmpty)
    #expect(store.state == beforeHide)
    #expect(store.state.hiddenSinceMilliseconds == nil)
    #expect(store.state.activeTaskID == dictationTask)
    store.apply(.finishDictation)
    store.apply(.dictationFailed(taskID: dictationTask, message: "no", recordingKept: false))
    store.apply(.discardDictation(taskID: dictationTask))
    let readingEffects = store.apply(.startReading(ReadingRequest(source: .draft, text: "Hello")))
    let readingTask = try #require(readingEffects.compactMap { effect -> SpeechTaskID? in
        if case .startReading(let start) = effect { return start.taskID }
        return nil
    }.first)
    store.apply(.readingPlaying(taskID: readingTask))
    let beforeReadingHide = store.state
    let readingHide = store.apply(.hide(now: 150))
    #expect(readingHide.isEmpty)
    #expect(store.state == beforeReadingHide)
    #expect(store.state.hiddenSinceMilliseconds == nil)
    store.apply(.readingFinished(taskID: readingTask))
    #expect(store.apply(.hide(now: 200)).isEmpty)
    #expect(store.state.hiddenSinceMilliseconds == 200)
    #expect(store.apply(.tick(now: 1_199)).isEmpty)
    #expect(store.state.draft == "keep")
    #expect(store.apply(.tick(now: 1_200)) == [.unloadSpeechWorkers(reading: true, dictation: true)])
    #expect(store.state.draft.isEmpty)
}

@MainActor
@Test func neverHiddenDoesNotStartTheClock() {
    let store = InteractionStore()
    store.apply(.setPolicy(idleMilliseconds: 100, keepLoaded: false, now: 0))
    #expect(store.apply(.tick(now: 99_999)).isEmpty)
    store.apply(.show(now: 100_000))
    #expect(store.state.hiddenSinceMilliseconds == nil)
}

@MainActor
@Test func policyClockOnlyRestartsWhenKeepLoadedTurnsOff() {
    let store = InteractionStore()
    store.apply(.show(now: 0))
    store.apply(.setPolicy(idleMilliseconds: 1_000, keepLoaded: false, now: 0))
    store.apply(.hide(now: 100))
    #expect(store.state.hiddenSinceMilliseconds == 100)
    store.apply(.setPolicy(idleMilliseconds: 1_000, keepLoaded: false, now: 500))
    #expect(store.state.hiddenSinceMilliseconds == 100)
    store.apply(.setPolicy(idleMilliseconds: 1_000, keepLoaded: true, now: 600))
    #expect(store.state.hiddenSinceMilliseconds == 100)
    store.apply(.setPolicy(idleMilliseconds: 1_000, keepLoaded: false, now: 900))
    #expect(store.state.hiddenSinceMilliseconds == 900)
    #expect(store.apply(.tick(now: 1_899)).isEmpty)
    #expect(store.apply(.tick(now: 1_900)) == [.unloadSpeechWorkers(reading: true, dictation: true)])
}
