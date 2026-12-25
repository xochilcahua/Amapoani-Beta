import Foundation
import Testing
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniDesktop

@MainActor
@Test func compactDictationDeliversToVerifiedDestination() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Hello there", words: []))
    let destination = FakeDestinationDeliverer.makeDestination(named: "Notes")
    await rig.deliverer.configure(capture: .destination(destination), check: .verified, delivery: .delivered)
    let taskID = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    let resolved = await waitFor(timeout: 2) {
        rig.log.destinations.count == 1
    }
    #expect(resolved)
    #expect(rig.log.destinations.first?.taskID == taskID)
    #expect(rig.log.destinations.first?.destination == .verified(label: "Into Notes"))
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let completed = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.log.deliveries.count == 1
    }
    #expect(completed)
    let delivered = await rig.deliverer.deliveredTexts
    let checked = await rig.deliverer.checkedDestinations
    let deliverCount = await rig.deliverer.deliverCount
    let checkCount = await rig.deliverer.checkCount
    #expect(delivered == ["Hello there"])
    #expect(checked.count == 1)
    #expect(checked.first == destination)
    #expect(deliverCount == 1)
    #expect(checkCount == 1)
    #expect(rig.log.deliveries.first?.outcome == .confirmed)
    #expect(rig.store.state.draft.isEmpty)
    #expect(rig.store.state.capsuleState == .idle)
}

@MainActor
@Test func compactDictationWithoutDestinationOpensDraft() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Hello there", words: []))
    let taskID = try await rig.startAndWait(expanded: false, destination: .none)
    let resolved = await rig.advanceUntil { rig.log.destinations.count == 1 }
    #expect(resolved)
    #expect(rig.log.destinations.first?.taskID == taskID)
    #expect(rig.log.destinations.first?.destination == .draft)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Hello there"
    }
    #expect(finished)
    #expect(rig.store.state.isExpanded)
    #expect(rig.store.state.expandedTextMode == .draft)
    #expect(rig.log.deliveries.isEmpty)
    let deliverCount = await rig.deliverer.deliverCount
    #expect(deliverCount == 0)
}

@MainActor
@Test func compactDictationDeliveryFailureKeepsTextInDraft() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Keep this", words: []))
    await rig.deliverer.configure(
        capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        check: .verified,
        delivery: .failed(.destinationChanged))
    _ = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.log.deliveries.count == 1
    }
    #expect(finished)
    #expect(rig.store.state.draft == "Keep this")
    #expect(rig.store.state.isExpanded)
    #expect(rig.store.state.capsuleState == .expandedText)
    #expect(rig.store.state.expandedTextMode == .draft)
    let outcome = rig.log.deliveries.first?.outcome
    guard case .failed(let message) = outcome else {
        Issue.record("Expected failed delivery outcome, got \(String(describing: outcome))")
        return
    }
    #expect(!message.isEmpty)
}

@MainActor
@Test func destinationIsReportedWhenItArrivesDuringRecording() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Ready", words: []))
    await rig.deliverer.configure(capture: FakeDestinationDeliverer.verifiedCapture(named: "Mail"))
    await rig.deliverer.setHoldCapture(true)
    _ = rig.harness.start(expanded: false, destination: .verified(label: "Mail"))
    let started = await waitFor(timeout: 1) {
        rig.capture.resumeCount == 1
    }
    #expect(started)
    try? await Task.sleep(nanoseconds: 20_000_000)
    let captureCount = await rig.deliverer.captureCount
    #expect(captureCount == 1)
    #expect(rig.log.destinations.isEmpty)
    await rig.deliverer.releaseCapture()
    let resolved = await waitFor(timeout: 1) {
        rig.log.destinations.count == 1
    }
    #expect(resolved)
    #expect(rig.log.destinations.first?.destination == .verified(label: "Into Mail"))
    rig.harness.cancel()
}

@MainActor
@Test func destinationIsCheckedAgainBeforeDelivery() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Check me", words: []))
    await rig.deliverer.configure(
        capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        check: .destinationChanged,
        delivery: .delivered)
    _ = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.log.deliveries.count == 1
    }
    #expect(finished)
    let deliverCount = await rig.deliverer.deliverCount
    let checkCount = await rig.deliverer.checkCount
    #expect(checkCount == 1)
    #expect(deliverCount == 0)
    #expect(rig.store.state.draft == "Check me")
    #expect(rig.store.state.isExpanded)
    let outcome = rig.log.deliveries.first?.outcome
    if case .failed(let message)? = outcome {
        #expect(message.contains("Original field changed"))
    } else {
        Issue.record("Expected failed outcome, got \(String(describing: outcome))")
    }
}

@MainActor
@Test func destinationCapturePermissionMissingStillRecordsIntoDraft() async throws {
    let rig = TestRig(result: TranscriptionResult(text: "Draft me", words: []))
    await rig.deliverer.configure(capture: .permissionMissing, check: .verified, delivery: .delivered)
    _ = try await rig.startAndWait(expanded: false, destination: .none)
    let resolved = await rig.advanceUntil { rig.log.destinations.count == 1 }
    #expect(resolved)
    #expect(rig.log.destinations.first?.destination == .unavailable)
    rig.emitTone(seconds: 0.6)
    rig.harness.finish()
    let finished = await waitFor(timeout: 2) {
        rig.store.state.activity == .none && rig.store.state.draft == "Draft me"
    }
    #expect(finished)
    #expect(rig.store.state.isExpanded)
    let deliverCount = await rig.deliverer.deliverCount
    #expect(deliverCount == 0)
}

@MainActor
@Test func destinationCaptureRefusalsStillRecordIntoDraft() async throws {
    let captures: [DestinationCapture] = [.unavailable, .protectedField, .secureInput]
    for capture in captures {
        let rig = TestRig(result: TranscriptionResult(text: "Kept phrase", words: []))
        await rig.deliverer.configure(capture: capture)
        _ = try await rig.startAndWait(expanded: false, destination: .none)
        let resolved = await rig.advanceUntil { rig.log.destinations.count == 1 }
        #expect(resolved)
        #expect(rig.log.destinations.first?.destination == .unavailable)
        rig.emitTone(seconds: 0.5)
        rig.harness.finish()
        let finished = await waitFor(timeout: 2) {
            rig.store.state.activity == .none && rig.store.state.draft == "Kept phrase"
        }
        #expect(finished)
        #expect(rig.store.state.isExpanded)
        let deliverCount = await rig.deliverer.deliverCount
        #expect(deliverCount == 0)
    }
}

@MainActor
@Test func deliveryOutcomeMappingPreservesClearMessages() async throws {
    let cases: [(DeliveryResult, String)] = [
        (.unverified, "Couldn’t confirm"),
        (.failed(.focusChanged), "Original field changed"),
        (.failed(.destinationChanged), "Original field changed"),
        (.failed(.unavailable), "Original field changed"),
        (.failed(.permissionMissing), "Privacy & Security"),
        (.failed(.protectedField), "protected"),
        (.failed(.secureInput), "protected"),
        (.failed(.clipboardProtected(.concealed)), "clipboard"),
        (.failed(.clipboardSnapshotFailed), "clipboard"),
        (.failed(.clipboardUnavailable), "clipboard"),
        (.failed(.cancelled), "cancelled"),
    ]
    for (result, expected) in cases {
        let rig = TestRig(result: TranscriptionResult(text: "Mapped text", words: []))
        await rig.deliverer.configure(
            capture: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
            check: .verified,
            delivery: result)
        _ = try await rig.startAndWait(expanded: false, destination: .verified(label: "Notes"))
        rig.emitTone(seconds: 0.5)
        rig.harness.finish()
        let finished = await waitFor(timeout: 2) {
            rig.store.state.activity == .none && rig.log.deliveries.count == 1
        }
        #expect(finished)
        #expect(rig.store.state.draft == "Mapped text")
        guard case .failed(let message)? = rig.log.deliveries.first?.outcome else {
            Issue.record("Expected failed outcome for \(result), got \(String(describing: rig.log.deliveries.first?.outcome))")
            continue
        }
        #expect(message.contains(expected), "Message \(message) did not contain \(expected)")
    }
}
