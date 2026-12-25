import Foundation
import Testing
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech

@Suite("Late delivery second audit")
@MainActor
struct LateDeliverySecondAuditTests {
    @Test("A delivery that outlives the limit is confirmed instead of put in both places")
    func slowDeliveryIsConfirmed() async throws {
        let rig = TestRig(
            result: TranscriptionResult(text: "Slow words", words: []),
            deliverDelayNanoseconds: 300_000_000,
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
        #expect(await rig.waitForDeliverCalls(atLeast: 1))

        let finished = await waitFor(timeout: 3) {
            rig.store.state.activity == .none
        }
        #expect(finished)
        #expect(rig.log.deliveries.first?.outcome == .confirmed)
        #expect(rig.store.state.draft.isEmpty)
        let delivered = await rig.deliverer.deliveredTexts
        #expect(delivered == ["Slow words"])
    }

    @Test("A real delivery failure still keeps the words in the Draft")
    func failedDeliveryKeepsTheWords() async throws {
        let rig = TestRig(
            result: TranscriptionResult(text: "Lost words", words: []),
            deliveryTimeoutSeconds: 0.2)
        await rig.deliverer.configure(
            capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
            check: .verified,
            delivery: .failed(.cancelled))
        _ = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
        rig.emitTone(seconds: 0.5)
        rig.harness.finish()

        let finished = await waitFor(timeout: 2) {
            rig.store.state.activity == .none
        }
        #expect(finished)
        #expect(rig.store.state.draft == "Lost words")
    }
}
