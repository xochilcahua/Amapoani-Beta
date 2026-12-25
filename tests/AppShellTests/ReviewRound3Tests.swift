import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

@Suite("ReviewRound3")
@MainActor
struct ReviewRound3Tests {
    @Test func startDictationStartsImmediatelyWhenNotKeyAndUsesHeldWhenKey() async throws {
        let harness = ShellHarness()
        let notes = ShellHarness.verifiedDestination(label: "Notes")
        let mail = ShellHarness.verifiedDestination(label: "Mail")
        harness.selection.destinationResult = .destination(notes)
        harness.shell.start()
        await harness.waitUntil { harness.store.state.invocation?.destination != nil }

        harness.capsule.isKeyWindow = true
        harness.selection.destinationResult = .destination(mail)
        let capturesWhileKey = harness.selection.destinationCaptureCount
        harness.shell.handle(.startDictation)
        let first = try #require(harness.dictation.started.first)
        #expect(first.destination == .verified(label: "Notes"))
        #expect(harness.selection.destinationCaptureCount == capturesWhileKey)

        harness.shell.handle(.cancelDictation)
        harness.shell.handlePanelDidResignKey()
        harness.capsule.isKeyWindow = false
        harness.selection.destinationResult = .destination(mail)
        harness.shell.handle(.startDictation)
        #expect(harness.dictation.started.count == 2)
        #expect(harness.dictation.started[1].destination == DictationDestination.none)
        #expect(harness.selection.destinationCaptureCount == capturesWhileKey)

        let safari = ShellHarness.verifiedDestination(label: "Safari")
        harness.selection.destinationResult = .destination(safari)
        harness.shell.handlePanelDidResignKey()
        #expect(harness.store.state.dictation?.destination == DictationDestination.none)
    }

    @Test func readAloudRefreshesSelectionWhenNotKey() async throws {
        let harness = ShellHarness()
        harness.selection.selectionResult = .text("Old text")
        harness.shell.start()
        await Task.yield()
        await Task.yield()

        harness.capsule.isKeyWindow = false
        harness.selection.selectionResult = .text("New text")
        harness.shell.handle(.readAloud)
        await harness.waitUntil { !harness.reading.started.isEmpty }

        let started = try #require(harness.reading.started.first)
        #expect(started.request.text == "New text")
    }

    @Test func invocationDestinationOwnerHandlesLateEndAndKeyboardFocus() async {
        @MainActor final class FocusBox { var holdsKeyboard = true }
        let deliverer = FakeDeliverer()
        let firstDest = ShellHarness.verifiedDestination(label: "First")
        let secondDest = ShellHarness.verifiedDestination(label: "Second")
        let thirdDest = ShellHarness.verifiedDestination(label: "Third")
        let focus = FocusBox()
        await deliverer.setCaptureResult(.destination(firstDest))

        let owner = InvocationDestinationOwner(
            deliverer: deliverer,
            capsuleHoldsKeyboard: { focus.holdsKeyboard }
        )

        await owner.endInvocation(1)
        await deliverer.setCaptureResult(.destination(secondDest))
        let orderA = await owner.captureDestination(for: 2)
        #expect(orderA == .destination(secondDest))

        let cachedAfterA = await owner.captureDestination(for: 2)
        #expect(cachedAfterA == .destination(secondDest))
        #expect(await deliverer.captureCalls == 1)

        await deliverer.setCaptureResult(.destination(thirdDest))
        let orderB = await owner.captureDestination(for: 3)
        await owner.endInvocation(2)
        let stillThird = await owner.captureDestination(for: 3)
        #expect(orderB == .destination(thirdDest))
        #expect(stillThird == .destination(thirdDest))
        #expect(await deliverer.captureCalls == 2)

        focus.holdsKeyboard = false
        await deliverer.setCaptureResult(.destination(firstDest))
        let refreshed = await owner.captureDestination(for: 3)
        #expect(refreshed == .destination(firstDest))
        #expect(await deliverer.captureCalls == 3)
    }

    @Test func expandedCapsuleShownAgainFocusesEditorInBothPolicies() async {
        for policy in [CapsuleFocusPolicy.editingOnly, CapsuleFocusPolicy.afterShortcut] {
            let harness = ShellHarness(configuration: AppShellConfiguration(focusPolicy: policy))
            harness.shell.start()
            await Task.yield()
            await Task.yield()
            harness.shell.handle(.expand)
            harness.shell.handle(.hide)
            harness.shell.handleSummonShortcut()
            await harness.waitUntil { harness.store.state.isVisible }
            harness.shell.handle(.expand)
            let before = harness.capsule.focusCount

            harness.shell.handle(.editDraft)
            await harness.waitUntil { harness.capsule.focusCount == before + 1 }

            #expect(harness.capsule.focusCount == before + 1)
        }
    }
}
