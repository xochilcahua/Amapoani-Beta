import Foundation
import Testing
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech

@MainActor
@Test func hungDeliveryEndsAndKeepsTheWordsInTheDraft() async throws {
    let rig = TestRig(
        result: TranscriptionResult(text: "Slow words", words: []),
        deliverDelayNanoseconds: 5_000_000_000,
        deliveryTimeoutSeconds: 0.2)
    await rig.deliverer.configure(
        capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        check: .verified,
        delivery: .delivered)
    _ = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    rig.emitTone(seconds: 0.5)
    rig.harness.finish()
    let delivering = await waitFor(timeout: 2) {
        rig.store.state.phase == .delivering
    }
    #expect(delivering)
    let entered = await rig.waitForDeliverCalls(atLeast: 1)
    #expect(entered)
    let finished = await waitFor(timeout: 3) {
        rig.store.state.activity == .none
    }
    #expect(finished)
    #expect(rig.store.state.draft == "Slow words")
    #expect(rig.store.state.phase == .idle)
}
