import Foundation
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

@Suite("AppShellFaults")
@MainActor
struct AppShellFaultTests {
    @Test func hideWhileDeliveringDoesNotCancelDelivery() async throws {
        let harness = ShellHarness()
        harness.selection.destinationResult = .destination(ShellHarness.verifiedDestination())
        harness.shell.start()
        await harness.waitUntil { harness.store.state.invocation?.destination != nil }

        harness.capsule.isKeyWindow = true
        harness.shell.handle(.startDictation)
        let taskID = try #require(harness.dictation.started.first).taskID
        harness.shell.handle(.finishDictation)
        harness.dictation.emit(.dictationFinished(taskID: taskID, remainingText: "Important"))
        #expect(harness.store.state.phase == .delivering)

        harness.shell.handle(.hide)
        #expect(harness.store.state.isVisible)
        #expect(harness.dictation.cancelled.isEmpty)
        #expect(harness.capsule.hideCount == 0)
    }

    @Test func hideWhileRecordingStopsDictationAndKeepsTheCapsule() throws {
        let harness = ShellHarness()
        harness.shell.start()
        harness.capsule.isKeyWindow = true
        harness.shell.handle(.startDictation)
        let taskID = try #require(harness.dictation.started.first).taskID

        harness.shell.handle(.hide)

        #expect(harness.dictation.finished == [taskID])
        #expect(harness.dictation.cancelled.isEmpty)
        #expect(harness.store.state.isVisible)
        #expect(harness.store.state.dictation?.phase == .finishing)
        #expect(harness.capsule.hideCount == 0)
    }

    @Test func cancelledSelectionReadWhileHiddenIsDiscarded() async {
        var continuations: [CheckedContinuation<SelectionReading, Never>] = []
        let harness = ShellHarness()
        harness.shell.start()
        await Task.yield()
        await Task.yield()
        harness.selection.selectionHook = {
            await withCheckedContinuation { cont in
                continuations.append(cont)
            }
        }

        harness.shell.handle(.readAloud)
        await Task.yield()
        harness.shell.handle(.hide)
        for cont in continuations {
            cont.resume(returning: .text("Late selection"))
        }
        await Task.yield()
        await Task.yield()

        #expect(harness.reading.started.isEmpty)
        #expect(!harness.store.state.isVisible)
    }

    @Test func pasteWhileHiddenAndReopenedDiscardsStaleInvocation() async {
        var continuation: CheckedContinuation<ClipboardTextResult, Never>?
        let harness = ShellHarness()
        harness.shell.start()
        harness.clipboard.readHook = {
            await withCheckedContinuation { cont in
                continuation = cont
            }
        }

        harness.shell.handle(.pasteDraft)
        await Task.yield()
        harness.shell.handle(.hide)
        harness.shell.handle(.showCapsule)
        continuation?.resume(returning: .text("Stale paste"))
        await Task.yield()
        await Task.yield()

        #expect(harness.store.state.draft.isEmpty)
    }

    @Test func clipboardFailuresReportHonestMessages() async {
        let harness = ShellHarness()
        harness.shell.start()
        harness.clipboard.readResult = .restricted
        harness.shell.handle(.pasteDraft)
        await Task.yield()
        await Task.yield()
        #expect(!harness.store.state.message.isEmpty)
        #expect(harness.store.state.draft.isEmpty)

        harness.clipboard.copyResult = .failed
        harness.shell.handle(.changeDraft(text: "Keep me", selection: TextRange(location: 7, length: 0)))
        harness.shell.handle(.copyDraft)
        await Task.yield()
        await Task.yield()
        #expect(harness.store.state.message.contains("clipboard"))
    }

    @Test func failedMicrophoneKeyConfigurationUnbindsShortcut() async {
        let harness = ShellHarness()
        harness.defaults.set(true, forKey: PreferenceKey.microphoneKeyShortcut)
        harness.microphoneKey.configureResult = .problem("No keyboard")
        harness.shell.start()
        await Task.yield()
        await Task.yield()

        #expect(harness.shortcuts.boundMicrophoneStates == [true, false])
        #expect(harness.settings.microphoneStatuses.last == .problem("No keyboard"))
    }

    @Test func microphoneKeyRequestIgnoredWhileAlreadyChecking() async {
        var continuation: CheckedContinuation<MicrophoneKey.Status, Never>?
        let harness = ShellHarness()
        harness.defaults.set(true, forKey: PreferenceKey.microphoneKeyShortcut)
        harness.microphoneKey.configureHook = { _ in
            await withCheckedContinuation { cont in
                continuation = cont
            }
        }
        harness.shell.start()
        await Task.yield()
        harness.shell.handleMicrophoneKeyRequested()
        await Task.yield()

        #expect(harness.microphoneKey.configureCalls.count == 1)
        continuation?.resume(returning: .active)
        await Task.yield()
        await Task.yield()
        #expect(harness.microphoneKey.status == .active)
    }

    @Test func unavailableSummonShortcutReportsMessageInStore() {
        let harness = ShellHarness()
        harness.shortcuts.bindSummonResult = false

        harness.shell.start()

        #expect(harness.statusMenu.states.last?.summonAvailable == false)
        #expect(harness.store.state.message.contains("Shortcut unavailable"))
    }

    @Test func wrongOrderAndStaleTaskEventsChangeNothing() {
        let harness = ShellHarness()
        harness.shell.handlePreferencesChanged()
        let fakeTask = SpeechTaskID(rawValue: 999)

        harness.reading.emit(.playing(taskID: fakeTask))
        harness.reading.emit(.finished(taskID: fakeTask))
        harness.dictation.emit(.dictationFinished(taskID: fakeTask, remainingText: "Ignored"))
        harness.dictation.emit(.deliveryCompleted(taskID: fakeTask, outcome: .confirmed))
        harness.shell.handle(.finishDictation)
        harness.shell.handle(.seek(toMilliseconds: 500))
        harness.shell.handle(.retryDictation)
        harness.shell.handle(.discardDictation)

        #expect(harness.store.state.activity == .none)
        #expect(harness.store.state.draft.isEmpty)
        #expect(harness.reading.started.isEmpty)
        #expect(harness.dictation.finished.isEmpty)
        #expect(harness.dictation.retried.isEmpty)
        #expect(harness.dictation.discarded.isEmpty)
    }

    @Test func doubleReadAloudStartsOnlyOneReading() async {
        var continuations: [CheckedContinuation<SelectionReading, Never>] = []
        let harness = ShellHarness()
        harness.shell.start()
        await harness.waitUntil { harness.store.state.invocation?.selection != nil }
        harness.selection.selectionHook = {
            await withCheckedContinuation { cont in
                continuations.append(cont)
            }
        }

        let baselineReads = harness.selection.selectionReadCount
        harness.shell.handle(.readAloud)
        await harness.waitUntil { continuations.count == 1 }
        harness.shell.handle(.readAloud)
        await Task.yield()
        #expect(harness.selection.selectionReadCount == baselineReads + 1)
        for cont in continuations {
            cont.resume(returning: .text("Shared"))
        }
        await harness.waitUntil { !harness.reading.started.isEmpty }
        await Task.yield()

        #expect(harness.reading.started.count == 1)
    }

    @Test func dictationRetryAndDiscardFlow() async throws {
        let harness = ShellHarness()
        harness.shell.start()
        harness.capsule.isKeyWindow = true
        harness.shell.handle(.startDictation)
        let taskID = try #require(harness.dictation.started.first).taskID
        harness.shell.handle(.finishDictation)

        harness.dictation.emit(.failed(taskID: taskID, message: "First failure", recordingKept: true))
        #expect(harness.dictation.retried == [taskID])

        harness.dictation.emit(.failed(taskID: taskID, message: "Second failure", recordingKept: true))
        #expect(harness.store.state.phase == .failed)
        #expect(harness.store.state.message == "Second failure")

        harness.shell.handle(.retryDictation)
        for _ in 0..<8 where harness.dictation.retried.count < 2 {
            await Task.yield()
        }
        #expect(harness.dictation.retried.count == 2)

        harness.dictation.emit(.failed(taskID: taskID, message: "Third failure", recordingKept: true))
        harness.shell.handle(.discardDictation)
        #expect(harness.dictation.discarded == [taskID])
        #expect(harness.store.state.activity == .none)
    }

    @Test func quitDuringPendingInvocationCaptureIsClean() async {
        var continuation: CheckedContinuation<SelectionReading, Never>?
        let harness = ShellHarness()
        harness.selection.selectionHook = {
            await withCheckedContinuation { cont in
                continuation = cont
            }
        }
        harness.shell.start()
        await Task.yield()
        harness.shell.prepareForQuit()
        continuation?.resume(returning: .text("Too late"))
        await Task.yield()
        await Task.yield()

        #expect(harness.store.state.invocation == nil)
        #expect(harness.workers.unloadCalls.count == 1)
        #expect(harness.shortcuts.unbindAllCount == 1)
    }
}
