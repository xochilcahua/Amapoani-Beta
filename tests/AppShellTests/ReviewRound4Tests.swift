import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

@MainActor
final class FakeSignalSource: SignalSourceControlling {
    var handler: (@MainActor @Sendable () -> Void)?
    var startCount = 0
    var cancelCount = 0

    func start(onSignal: @escaping @MainActor @Sendable () -> Void) {
        startCount += 1
        handler = onSignal
    }

    func cancel() {
        cancelCount += 1
        handler = nil
    }

    func fire() {
        handler?()
    }
}

@Suite("ReviewRound4")
@MainActor
struct ReviewRound4Tests {
    @Test func startDictationStartsImmediatelyWithoutWaitingWhenNotKey() async throws {
        let harness = ShellHarness()
        let notes = ShellHarness.verifiedDestination(label: "Notes")
        harness.selection.destinationResult = .destination(notes)
        harness.shell.start()
        await harness.waitUntil { harness.store.state.invocation?.destination != nil }

        harness.capsule.isKeyWindow = false
        let capturesBefore = harness.selection.destinationCaptureCount
        harness.shell.handle(.startDictation)

        let started = try #require(harness.dictation.started.first)
        #expect(started.destination == .none)
        #expect(harness.store.state.phase == .recording)
        #expect(harness.selection.destinationCaptureCount == capturesBefore)
    }

    @Test func destinationOwnerDecidesByCapsuleKeyboardFocusWithoutForceRefresh() async {
        @MainActor final class FocusBox { var holdsKeyboard = true }
        let deliverer = FakeDeliverer()
        let notes = ShellHarness.verifiedDestination(label: "Notes")
        let mail = ShellHarness.verifiedDestination(label: "Mail")
        let focus = FocusBox()

        let owner = InvocationDestinationOwner(
            deliverer: deliverer,
            capsuleHoldsKeyboard: { focus.holdsKeyboard },
            timeoutNanoseconds: 1_000_000_000
        )

        await deliverer.setCaptureResult(.destination(notes))
        await owner.beginInvocation(1)
        let first = await owner.captureDestination()
        #expect(first == .destination(notes))
        #expect(await deliverer.captureCalls == 1)

        await deliverer.setCaptureResult(.destination(mail))
        focus.holdsKeyboard = true
        let held = await owner.captureDestination()
        #expect(held == .destination(notes))
        #expect(await deliverer.captureCalls == 1)

        focus.holdsKeyboard = false
        let fresh = await owner.captureDestination()
        #expect(fresh == .destination(mail))
        #expect(await deliverer.captureCalls == 2)
    }

    @Test func destinationCaptureTimesOutWithinOneSecond() async {
        let deliverer = FakeDeliverer()
        let late = ShellHarness.verifiedDestination(label: "Late")
        await deliverer.setCaptureHook {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            return .destination(late)
        }

        let owner = InvocationDestinationOwner(
            deliverer: deliverer,
            capsuleHoldsKeyboard: { false },
            timeoutNanoseconds: 1_000_000_000
        )

        let start = ContinuousClock.now
        let result = await owner.captureDestination()
        let elapsed = ContinuousClock.now - start

        #expect(result == .unavailable)
        #expect(elapsed < .milliseconds(1_500))
    }

    @Test func invocationCaptureSelectionTimesOutAtConfiguredDesktopLimit() async {
        let harness = ShellHarness()
        harness.selection.selectionHook = {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            return .text("Too late")
        }

        let start = ContinuousClock.now
        harness.shell.start()
        while harness.store.state.invocation?.selection == nil {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if ContinuousClock.now - start > .seconds(5) { break }
        }
        let elapsed = ContinuousClock.now - start

        #expect(harness.store.state.invocation?.selection == .unavailable)
        #expect(elapsed >= .milliseconds(3_300))
        #expect(elapsed < .milliseconds(4_300))
    }

    @Test func terminationSignalHandlerCallsTerminateOnceAndCancels() {
        let source = FakeSignalSource()
        var terminateCalls = 0
        let handler = TerminationSignalHandler(source: source) {
            terminateCalls += 1
        }

        handler.start()
        #expect(source.startCount == 1)

        source.fire()
        source.fire()
        #expect(terminateCalls == 1)

        handler.stop()
        #expect(source.cancelCount == 1)
    }

    @Test func nextLaunchRepairsOwnedMicrophoneKeyWhenShortcutOffOrOnAndSkipsPreviewBesideInstalled() async {
        let offHarness = ShellHarness()
        offHarness.defaults.set(false, forKey: PreferenceKey.microphoneKeyShortcut)
        offHarness.defaults.set(true, forKey: PreferenceKey.ownsMicrophoneKeyMapping)
        offHarness.shell.start()
        await Task.yield()
        await Task.yield()
        #expect(offHarness.microphoneKey.configureCalls == [false])

        let onHarness = ShellHarness()
        onHarness.defaults.set(true, forKey: PreferenceKey.microphoneKeyShortcut)
        onHarness.defaults.set(true, forKey: PreferenceKey.ownsMicrophoneKeyMapping)
        onHarness.shell.start()
        await Task.yield()
        await Task.yield()
        #expect(onHarness.microphoneKey.configureCalls == [true])

        let previewHarness = ShellHarness(
            configuration: AppShellConfiguration(
                bundleIdentifier: "local.ahampo.preview",
                hasInstalledAppRunning: true
            )
        )
        previewHarness.defaults.set(false, forKey: PreferenceKey.microphoneKeyShortcut)
        previewHarness.defaults.set(true, forKey: PreferenceKey.ownsMicrophoneKeyMapping)
        previewHarness.shell.start()
        await Task.yield()
        await Task.yield()
        #expect(previewHarness.microphoneKey.configureCalls.isEmpty)
    }
}
