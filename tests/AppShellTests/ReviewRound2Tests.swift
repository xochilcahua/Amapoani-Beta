import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

actor FakeDeliverer: Delivering {
    var captureResult: DestinationCapture = .none
    var captureCalls = 0
    var deliverCalls: [(text: String, destination: Destination)] = []
    var deliverResult: DeliveryResult = .delivered
    var checkResult: DestinationCheck = .verified
    var captureHook: (() async -> DestinationCapture)?

    func setCaptureResult(_ value: DestinationCapture) {
        captureResult = value
    }

    func setCaptureHook(_ hook: (@Sendable () async -> DestinationCapture)?) {
        captureHook = hook
    }

    func captureDestination() async -> DestinationCapture {
        captureCalls += 1
        if let captureHook { return await captureHook() }
        return captureResult
    }

    func checkDestination(_ destination: Destination) async -> DestinationCheck {
        checkResult
    }

    func deliver(_ text: String, to destination: Destination) async -> DeliveryResult {
        deliverCalls.append((text, destination))
        return deliverResult
    }
}

@Suite("ReviewRound2")
@MainActor
struct ReviewRound2Tests {
    @Test func appearanceRefreshNeverRecursesAndOnlyRealChangeReports() {
        let harness = ShellHarness()
        harness.capsule.onAppearanceChanged = { [weak shell = harness.shell] in
            shell?.handleAppearanceChanged()
        }

        harness.shell.start()
        let afterStart = harness.capsule.refreshBrandIconCount
        #expect(afterStart == 1)

        harness.capsule.simulateSystemAppearanceChange(isDark: true)
        #expect(harness.capsule.refreshBrandIconCount == afterStart + 1)

        harness.capsule.simulateSystemAppearanceChange(isDark: true)
        #expect(harness.capsule.refreshBrandIconCount == afterStart + 1)

        harness.capsule.simulateSystemAppearanceChange(isDark: false)
        #expect(harness.capsule.refreshBrandIconCount == afterStart + 2)
    }

    @Test func previewBesideInstalledAppLeavesMicrophoneKeyCompletelyAlone() async {
        let config = AppShellConfiguration(
            bundleIdentifier: "local.ahampo.preview",
            hasInstalledAppRunning: true,
            modelsReady: true
        )
        let harness = ShellHarness(configuration: config)
        harness.defaults.set(true, forKey: PreferenceKey.microphoneKeyShortcut)

        harness.shell.start()
        harness.shell.handleMicrophoneKeyRequested()
        await Task.yield()
        await Task.yield()
        harness.shell.prepareForQuit()

        #expect(harness.microphoneKey.configureCalls.isEmpty)
        #expect(harness.microphoneKey.releaseOnQuitCount == 0)
        #expect(!harness.shortcuts.boundSummonOptions.isEmpty)
        #expect(harness.shortcuts.boundMicrophoneStates.isEmpty)
        #expect(harness.shortcuts.summonHandler != nil)
    }

    @Test func captureCompletesBeforeFocusAndHiddenInvocationNeverFocuses() async {
        var destinationCont: CheckedContinuation<DestinationCapture, Never>?
        let config = AppShellConfiguration(focusPolicy: .afterShortcut)
        let harness = ShellHarness(configuration: config)
        harness.selection.destinationHook = {
            await withCheckedContinuation { cont in
                destinationCont = cont
            }
        }
        harness.shell.start()
        await harness.waitUntil { destinationCont != nil }
        destinationCont?.resume(returning: .destination(ShellHarness.verifiedDestination()))
        await harness.waitUntil { harness.capsule.focusPanelCount == 1 }
        #expect(harness.capsule.showCalls == [true])
        #expect(harness.capsule.focusPanelCount == 1)
        #expect(harness.capsule.focusCount == 0)

        destinationCont = nil
        harness.shell.handle(.hide)
        harness.shell.handleSummonShortcut()
        await harness.waitUntil { destinationCont != nil }
        #expect(harness.capsule.focusPanelCount == 1)

        destinationCont?.resume(returning: .destination(ShellHarness.verifiedDestination()))
        await harness.waitUntil { harness.capsule.focusPanelCount == 2 }
        #expect(harness.capsule.focusPanelCount == 2)

        var secondCont: CheckedContinuation<DestinationCapture, Never>?
        harness.selection.destinationHook = {
            await withCheckedContinuation { cont in
                secondCont = cont
            }
        }
        harness.shell.handle(.hide)
        harness.shell.handleSummonShortcut()
        await harness.waitUntil { secondCont != nil }
        #expect(harness.capsule.focusPanelCount == 2)

        harness.shell.handle(.hide)
        secondCont?.resume(returning: .destination(ShellHarness.verifiedDestination()))
        await Task.yield()
        await Task.yield()
        await Task.yield()
        #expect(harness.capsule.focusPanelCount == 2)
    }

    @Test func focusPolicyEditingOnlyNeverFocusesInIdleOrCompact() async {
        let config = AppShellConfiguration(focusPolicy: .editingOnly)
        let harness = ShellHarness(configuration: config)
        harness.selection.destinationResult = .destination(ShellHarness.verifiedDestination())
        harness.shell.start()
        await Task.yield()
        await Task.yield()
        await Task.yield()

        #expect(harness.capsule.focusPanelCount == 0)
        harness.shell.handle(.startDictation)
        await Task.yield()
        await Task.yield()
        #expect(harness.capsule.focusPanelCount == 0)
        let taskID = try! #require(harness.dictation.started.first).taskID
        harness.shell.handle(.hide)
        #expect(harness.store.state.dictation?.phase == .finishing)
        harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "words"))
        harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
        #expect(harness.store.state.activity == .none)

        harness.shell.handle(.editDraft)
        #expect(harness.capsule.focusCount == 1)
    }

    @Test func focusPolicyAfterShortcutFocusesOnShortcutCaptureAndSpeechStart() async {
        let config = AppShellConfiguration(focusPolicy: .afterShortcut)
        let harness = ShellHarness(configuration: config)
        harness.selection.destinationResult = .destination(ShellHarness.verifiedDestination())
        harness.shell.start()
        await harness.waitUntil { harness.capsule.focusPanelCount == 1 }
        #expect(harness.capsule.focusPanelCount == 1)
        harness.shell.handle(.hide)

        harness.shell.handleSummonShortcut()
        await harness.waitUntil { harness.capsule.focusPanelCount == 2 }

        #expect(harness.capsule.focusPanelCount == 2)
        harness.capsule.isKeyWindow = true

        harness.shell.handle(.startDictation)
        let taskID = harness.dictation.started[0].taskID
        harness.dictation.emit(.destinationResolved(taskID: taskID, destination: .verified(label: "Notes")))
        #expect(harness.capsule.focusPanelCount == 2)
        harness.dictation.emit(.recordingStarted(taskID: taskID))
        #expect(harness.capsule.focusPanelCount == 3)
        harness.shell.handle(.hide)
        #expect(harness.store.state.dictation?.phase == .finishing)
        harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "words"))
        harness.dictation.emit(.deliveryCompleted(taskID: taskID, outcome: .confirmed))
        harness.shell.handle(.hide)
        #expect(!harness.store.state.isVisible)

        harness.selection.selectionResult = .text("Read this")
        harness.shell.handleSummonShortcut()
        await harness.waitUntil { harness.capsule.focusPanelCount == 4 }
        #expect(harness.capsule.focusPanelCount == 4)

        harness.shell.handle(.readAloud)
        await harness.waitUntil { harness.capsule.focusPanelCount == 5 }
        #expect(harness.capsule.focusPanelCount == 5)
    }

    @Test func invocationDestinationOwnerCachesAndClearsAcrossInvocations() async {
        let deliverer = FakeDeliverer()
        let notes = ShellHarness.verifiedDestination(label: "Notes")
        let safari = ShellHarness.verifiedDestination(label: "Safari")
        await deliverer.setCaptureResult(.destination(notes))

        let owner = InvocationDestinationOwner(
            deliverer: deliverer,
            capsuleHoldsKeyboard: { true }
        )
        await owner.beginInvocation()

        let first = await owner.captureDestination()
        let second = await owner.captureDestination()
        #expect(first == .destination(notes))
        #expect(second == .destination(notes))
        #expect(await deliverer.captureCalls == 1)

        let outcome = await owner.deliver("Hi", to: notes)
        #expect(outcome == .delivered)
        #expect(await deliverer.deliverCalls.count == 1)

        await owner.endInvocation()
        await deliverer.setCaptureResult(.destination(safari))
        let third = await owner.captureDestination()
        #expect(third == .destination(safari))
        #expect(await deliverer.captureCalls == 2)
    }

    @Test func startDictationDoesNotPerformLateShellDestinationCapture() async {
        let harness = ShellHarness()
        var captureCont: CheckedContinuation<DestinationCapture, Never>?
        harness.selection.destinationHook = {
            await withCheckedContinuation { cont in
                captureCont = cont
            }
        }
        harness.shell.start()
        await harness.waitUntil { harness.selection.destinationCaptureCount == 1 }
        #expect(harness.selection.destinationCaptureCount == 1)

        harness.capsule.isKeyWindow = true
        harness.shell.handle(.startDictation)
        await Task.yield()
        #expect(harness.selection.destinationCaptureCount == 1)
        #expect(harness.dictation.started.count == 1)
        #expect(harness.dictation.started[0].destination == .none)

        let beforeHide = harness.selection.endInvocationCount
        harness.shell.handle(.hide)
        #expect(harness.selection.endInvocationCount == beforeHide)
        #expect(harness.dictation.finished == [harness.dictation.started[0].taskID])
        captureCont?.resume(returning: .none)
        await Task.yield()
    }
}
