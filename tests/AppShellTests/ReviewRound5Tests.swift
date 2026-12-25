import Foundation
import Synchronization
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

private final class MinimalPasteboard: Pasteboard, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: ClipboardSnapshot
    private var count: Int

    init(text: String) {
        snapshot = ClipboardSnapshot(items: [
            ClipboardItem(entries: [ClipboardEntry(type: ClipboardOwner.textType, data: Data(text.utf8))])
        ])
        count = 1
    }

    var changeCount: Int { lock.withLock { count } }
    var isAccessRestricted: Bool { false }

    func read() -> ClipboardReadResult {
        lock.withLock { snapshot.isEmpty ? .empty : .snapshot(snapshot) }
    }

    func clearContents(expectedChangeCount: Int) -> PasteboardWriteResult {
        lock.withLock {
            guard count == expectedChangeCount else { return .changeCountMismatch }
            snapshot = ClipboardSnapshot(items: [])
            count += 1
            return .written(changeCount: count)
        }
    }

    func write(_ newSnapshot: ClipboardSnapshot, expectedChangeCount: Int) -> PasteboardWriteResult {
        lock.withLock {
            guard count == expectedChangeCount else { return .changeCountMismatch }
            snapshot = newSnapshot
            count += 1
            return .written(changeCount: count)
        }
    }

    func replaceExternally(text: String) {
        lock.withLock {
            snapshot = ClipboardSnapshot(items: [
                ClipboardItem(entries: [ClipboardEntry(type: ClipboardOwner.textType, data: Data(text.utf8))])
            ])
            count += 1
        }
    }

    func string() -> String? {
        lock.withLock { snapshot.string(forType: ClipboardOwner.textType) }
    }
}

private final class FastClock: DesktopClock, Sendable {
    var now: TimeInterval { 100 }
    func sleep(for duration: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(min(duration, 0.01) * 1_000_000_000))
    }
}

@Suite("ReviewRound5")
@MainActor
struct ReviewRound5Tests {
    @Test func slowSelectionAt2400msSucceedsAndRestoresClipboardWithoutCancelling() async throws {
        let board = MinimalPasteboard(text: "Original user clipboard")
        let owner = ClipboardOwner(pasteboard: board, clock: FastClock())
        let harness = ShellHarness()
        let copyCompleted = Mutex(false)
        harness.selection.selectionHook = {
            let result = await owner.enqueueCapture(
                expected: "Chromium page selection",
                whileFocused: { true },
                copy: {
                    Task.detached {
                        try? await Task.sleep(nanoseconds: 2_400_000_000)
                        board.replaceExternally(text: "Chromium page selection")
                    }
                    return true
                }
            )
            copyCompleted.withLock { $0 = true }
            if case .text(let text) = result {
                return .text(text)
            }
            return .unavailable
        }

        harness.shell.start()
        await harness.waitUntil(timeoutMilliseconds: 4_000) {
            harness.store.state.invocation?.selection == .text("Chromium page selection")
        }

        #expect(harness.store.state.invocation?.selection == .text("Chromium page selection"))
        #expect(copyCompleted.withLock { $0 })
        #expect(board.string() == "Original user clipboard")
    }

    @Test func timedOutSelectionIsNeverCancelledAndRestoresClipboardAndDeduplicatesReadAloud() async throws {
        let board = MinimalPasteboard(text: "Keep safe")
        let owner = ClipboardOwner(pasteboard: board, clock: FastClock())
        let finished = Mutex(false)
        let wasCancelled = Mutex(false)
        let harness = ShellHarness()
        harness.shell.start()
        await harness.waitUntil { harness.store.state.invocation?.selection != nil }

        let baselineReads = harness.selection.selectionReadCount
        harness.selection.selectionHook = {
            let result = await owner.enqueueCapture(
                expected: "Late copy",
                whileFocused: { true },
                copy: {
                    Task.detached {
                        try? await Task.sleep(nanoseconds: 4_200_000_000)
                        board.replaceExternally(text: "Late copy")
                    }
                    return true
                }
            )
            wasCancelled.withLock { $0 = Task.isCancelled }
            finished.withLock { $0 = true }
            if case .text(let text) = result {
                return .text(text)
            }
            return .unavailable
        }

        harness.shell.handle(.readAloud)
        await harness.waitUntil { harness.selection.selectionReadCount == baselineReads + 1 }
        harness.shell.handle(.readAloud)
        await Task.yield()
        await Task.yield()
        #expect(harness.selection.selectionReadCount == baselineReads + 1)

        await harness.waitUntil(timeoutMilliseconds: 6_000) {
            finished.withLock { $0 }
        }
        #expect(wasCancelled.withLock { $0 } == false)
        #expect(board.string() == "Keep safe")
    }

    @Test func destinationOwnerInvalidatesHeldCaptureAfterCapsuleLosesKeyFocus() async {
        @MainActor final class FocusTracker {
            var isKey = true
            var lossCount: UInt64 = 0
        }
        let deliverer = FakeDeliverer()
        let fieldA = ShellHarness.verifiedDestination(label: "Field A")
        let fieldB = ShellHarness.verifiedDestination(label: "Field B")
        let tracker = FocusTracker()

        let owner = InvocationDestinationOwner(
            deliverer: deliverer,
            keyboardFocus: {
                CapsuleKeyboardFocus(isKey: tracker.isKey, focusLossCount: tracker.lossCount)
            }
        )

        await deliverer.setCaptureResult(.destination(fieldA))
        await owner.beginInvocation(1)
        let initial = await owner.captureDestination()
        #expect(initial == .destination(fieldA))
        #expect(await deliverer.captureCalls == 1)

        let stillKey = await owner.captureDestination()
        #expect(stillKey == .destination(fieldA))
        #expect(await deliverer.captureCalls == 1)

        await deliverer.setCaptureResult(.destination(fieldB))
        tracker.isKey = false
        tracker.lossCount += 1
        tracker.isKey = true

        let afterReturn = await owner.captureDestination()
        #expect(afterReturn == .destination(fieldB))
        #expect(await deliverer.captureCalls == 2)
    }
}
