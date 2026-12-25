import Foundation
import Synchronization

public enum ClipboardTextResult: Equatable, Sendable {
    case text(String)
    case empty
    case restricted
}

public enum ClipboardWriteResult: Equatable, Sendable {
    case copied
    case protected(ClipboardProtection)
    case snapshotFailed
    case failed
}

public enum ClipboardCaptureResult: Equatable, Sendable {
    case text(String)
    case protected(ClipboardProtection)
    case snapshotFailed
    case failed
}

public enum ClipboardOperation<Value: Sendable>: Sendable {
    case success(Value)
    case protected(ClipboardProtection)
    case snapshotFailed
    case failed
}

extension ClipboardOperation: Equatable where Value: Equatable {}

private final class ClipboardAsyncGate: Sendable {
    private struct State: Sendable {
        var locked = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    func acquire() async {
        await withCheckedContinuation { continuation in
            let granted = state.withLock { current -> Bool in
                if !current.locked {
                    current.locked = true
                    return true
                }
                current.waiters.append(continuation)
                return false
            }
            if granted {
                continuation.resume()
            }
        }
    }

    func release() {
        let next = state.withLock { current -> CheckedContinuation<Void, Never>? in
            if current.waiters.isEmpty {
                current.locked = false
                return nil
            }
            return current.waiters.removeFirst()
        }
        next?.resume()
    }
}

public actor ClipboardOwner {
    public static let temporaryPasteType = "local.ahampo.temporary-paste"
    public static let textType = "public.utf8-plain-text"

    public nonisolated let pasteboard: any Pasteboard
    public nonisolated let clock: any DesktopClock
    private let gate = ClipboardAsyncGate()

    public init(pasteboard: any Pasteboard, clock: any DesktopClock) {
        self.pasteboard = pasteboard
        self.clock = clock
    }

    private enum SnapshotLoad {
        case snapshot(ClipboardSnapshot, Int)
        case protected(ClipboardProtection)
        case snapshotFailed
        case failed
    }

    private func loadSnapshot() -> SnapshotLoad {
        let before = pasteboard.changeCount
        switch pasteboard.read() {
        case .snapshot(let snapshot):
            guard pasteboard.changeCount == before else { return .failed }
            return .snapshot(snapshot, before)
        case .empty:
            guard pasteboard.changeCount == before else { return .failed }
            return .snapshot(ClipboardSnapshot(items: []), before)
        case .protected(let protection):
            return .protected(protection)
        case .restricted, .timedOut, .failed:
            return .snapshotFailed
        }
    }

    private func restore(_ original: ClipboardSnapshot, expectedChangeCount: Int) -> Bool {
        switch pasteboard.replaceContents(
            with: original,
            restoring: original,
            expectedChangeCount: expectedChangeCount
        ) {
        case .written:
            return true
        case .changeCountMismatch, .failed:
            return false
        }
    }

    private func textSnapshot(_ text: String, marker: String? = nil) -> ClipboardSnapshot {
        var entries = [ClipboardEntry(type: Self.textType, data: Data(text.utf8))]
        if let marker {
            entries.append(ClipboardEntry(type: Self.temporaryPasteType, data: Data(marker.utf8)))
        }
        return ClipboardSnapshot(items: [ClipboardItem(entries: entries)])
    }

    public func enqueueReadText() async -> ClipboardTextResult {
        await gate.acquire()
        defer { gate.release() }
        if pasteboard.isAccessRestricted { return .restricted }
        switch pasteboard.read() {
        case .snapshot(let snapshot):
            let value = snapshot.string(forType: Self.textType) ?? pasteboard.string()
            guard let value, !value.isEmpty else { return .empty }
            return .text(value)
        case .empty:
            return .empty
        case .protected, .restricted, .timedOut, .failed:
            return .restricted
        }
    }

    public func enqueueCopyText(_ text: String) async -> ClipboardWriteResult {
        await gate.acquire()
        defer { gate.release() }
        let snapshot = textSnapshot(text)
        let changeCount = pasteboard.changeCount
        guard case .written = pasteboard.replaceContents(
            with: snapshot,
            restoring: ClipboardSnapshot(items: []),
            expectedChangeCount: changeCount
        ) else {
            return .failed
        }
        return .copied
    }

    public func enqueueCapture(
        expected: String? = nil,
        whileFocused: @escaping @Sendable () async -> Bool,
        copy: @escaping @Sendable () async -> Bool
    ) async -> ClipboardCaptureResult {
        await gate.acquire()
        defer { gate.release() }
        guard await whileFocused(), !Task.isCancelled else { return .failed }
        let original: ClipboardSnapshot
        let originalCount: Int
        switch loadSnapshot() {
        case .protected(let protection):
            return .protected(protection)
        case .snapshotFailed, .failed:
            return .snapshotFailed
        case .snapshot(let snapshot, let changeCount):
            original = snapshot
            originalCount = changeCount
        }
        guard await whileFocused(), !Task.isCancelled else { return .failed }
        let copySucceeded = await copy()
        let afterCopyCount = pasteboard.changeCount
        func restoreIfChanged() -> ClipboardCaptureResult {
            if afterCopyCount != originalCount {
                _ = restore(original, expectedChangeCount: afterCopyCount)
            }
            return .failed
        }
        if !copySucceeded { return restoreIfChanged() }
        if Task.isCancelled { return restoreIfChanged() }
        let deadline = clock.now + DesktopTimeouts.copyWait
        while pasteboard.changeCount == originalCount {
            if Task.isCancelled || clock.now >= deadline {
                let current = pasteboard.changeCount
                if current != originalCount {
                    _ = restore(original, expectedChangeCount: current)
                }
                return .failed
            }
            if !(await whileFocused()) {
                let current = pasteboard.changeCount
                if current != originalCount {
                    _ = restore(original, expectedChangeCount: current)
                }
                return .failed
            }
            await clock.sleep(for: 0.02)
        }
        let copyCount = pasteboard.changeCount
        func failAfterChange() -> ClipboardCaptureResult {
            _ = restore(original, expectedChangeCount: copyCount)
            return .failed
        }
        if Task.isCancelled { return failAfterChange() }
        guard await whileFocused() else { return failAfterChange() }
        if Task.isCancelled { return failAfterChange() }
        guard let text = pasteboard.string() else { return failAfterChange() }
        if let expected,
           text.trimmingCharacters(in: .whitespacesAndNewlines)
            != expected.trimmingCharacters(in: .whitespacesAndNewlines) {
            return failAfterChange()
        }
        guard restore(original, expectedChangeCount: copyCount) else {
            return .failed
        }
        return .text(text)
    }

    public func enqueueTemporaryText<Value: Sendable>(
        _ text: String,
        whileFocused: @escaping @Sendable () async -> Bool,
        _ paste: @escaping @Sendable (
            _ ownsPasteboard: @escaping @Sendable () async -> Bool
        ) async -> Value
    ) async -> ClipboardOperation<Value> {
        await gate.acquire()
        defer { gate.release() }
        guard await whileFocused() else { return .failed }
        let original: ClipboardSnapshot
        let originalCount: Int
        switch loadSnapshot() {
        case .protected(let protection):
            return .protected(protection)
        case .snapshotFailed, .failed:
            return .snapshotFailed
        case .snapshot(let snapshot, let changeCount):
            original = snapshot
            originalCount = changeCount
        }
        let marker = UUID().uuidString
        let markerData = Data(marker.utf8)
        let temporary = textSnapshot(text, marker: marker)
        let writtenCount: Int
        switch pasteboard.replaceContents(
            with: temporary,
            restoring: original,
            expectedChangeCount: originalCount
        ) {
        case .written(let final):
            writtenCount = final
        case .changeCountMismatch, .failed:
            return .failed
        }
        let board = pasteboard
        let owns: @Sendable () async -> Bool = {
            guard board.changeCount == writtenCount else { return false }
            switch board.read() {
            case .snapshot(let snapshot):
                return snapshot.data(forType: Self.temporaryPasteType) == markerData
                    && snapshot.string(forType: Self.textType) == text
            default:
                return false
            }
        }
        guard await whileFocused() else {
            if await owns() {
                _ = restore(original, expectedChangeCount: writtenCount)
            }
            return .failed
        }
        let value = await paste(owns)
        if await owns() {
            _ = restore(original, expectedChangeCount: writtenCount)
        }
        return .success(value)
    }
}
