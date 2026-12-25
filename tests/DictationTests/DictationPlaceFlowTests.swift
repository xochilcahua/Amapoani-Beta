import Foundation
import Testing
import AmapoaniCore
import AmapoaniSpeech

@MainActor
@Test func livePreviewStaysAfterTheLastDictatedWordsAfterAClickAndAnEdit() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Hello world", words: []))
    rig.harness.edit("Tail", selection: AmapoaniCore.TextRange(location: 0, length: 0))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.8)
    rig.emitSilence(seconds: 0.4)
    let committed = await rig.advanceUntil(timeout: 3) { !rig.log.segments.isEmpty }
    try #require(committed)
    #expect(rig.store.state.draft == "Hello world Tail")

    rig.harness.send(.selectDraft(TextRange(location: 0, length: 0)))
    rig.harness.edit("Hello world Tail!")
    let before = rig.log.previews.count
    rig.emitTone(seconds: 0.6)
    let previewed = await rig.advanceUntil(timeout: 3) { rig.log.previews.count > before }
    #expect(previewed)
    #expect(rig.store.state.viewState.previewLocation == 12)
}

@MainActor
@Test func afterStoppingANewDictationStartsAtTheClickedCursor() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "one", words: []))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.8)
    rig.harness.finish()
    let firstFinished = await waitFor(timeout: 3) {
        rig.store.state.activity == .none && rig.store.state.draft == "one"
    }
    try #require(firstFinished)

    rig.harness.send(.selectDraft(TextRange(location: 0, length: 0)))
    _ = try await rig.startAndWait(expanded: true, destination: .none)
    rig.emitTone(seconds: 0.8)
    rig.harness.finish()
    let secondFinished = await waitFor(timeout: 3) {
        rig.store.state.activity == .none && rig.store.state.draft == "one one"
    }
    #expect(secondFinished)
}
