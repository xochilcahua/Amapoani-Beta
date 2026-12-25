import Testing
import Foundation
import AmapoaniDesktop

private func protectedSnapshot(_ protection: ClipboardProtection) -> ClipboardSnapshot {
    switch protection {
    case .concealed:
        return ClipboardSnapshot(items: [
            ClipboardItem(entries: [
                ClipboardEntry(type: "public.utf8-plain-text", data: Data("Hidden".utf8)),
                ClipboardEntry(type: "org.nspasteboard.ConcealedType", data: Data([1, 2, 3]))
            ])
        ])
    case .oversized:
        let data = Data(count: DesktopLimits.clipboardMaximumBytes + 1)
        return ClipboardSnapshot(items: [
            ClipboardItem(entries: [
                ClipboardEntry(type: "public.utf8-plain-text", data: data)
            ])
        ])
    case .promisedFile:
        return ClipboardSnapshot(items: [
            ClipboardItem(entries: [
                ClipboardEntry(type: "com.apple.pasteboard.promised-file-content", data: Data([7]))
            ])
        ])
    }
}

@Test func concurrentTemporaryWritesNeverLoseOriginalClipboard() async {
    let original = FakeFixtures.multiTypeSnapshot()
    let pasteboard = FakePasteboard(snapshot: original, changeCount: 7)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let results = await withTaskGroup(of: ClipboardOperation<Bool>.self) { group in
        for index in 0..<1_000 {
            let text = "Temporary-\(index)"
            group.addTask {
                await owner.enqueueTemporaryText(text, whileFocused: { true }) { owns in
                    let ownedBefore = await owns()
                    let markerPresent = pasteboard.currentSnapshot()
                        .data(forType: ClipboardOwner.temporaryPasteType) != nil
                    let textMatches = pasteboard.string() == text
                    await Task.yield()
                    let ownedAfter = await owns()
                    return ownedBefore && ownedAfter && markerPresent && textMatches
                }
            }
        }
        var collected: [ClipboardOperation<Bool>] = []
        for await result in group {
            collected.append(result)
        }
        return collected
    }
    #expect(results.count == 1_000)
    #expect(results.allSatisfy { $0 == .success(true) })
    #expect(pasteboard.currentSnapshot() == original)
}

@Test func severalItemsAndTypesAreRestoredAfterCapture() async {
    let original = FakeFixtures.multiTypeSnapshot()
    let pasteboard = FakePasteboard(snapshot: original, changeCount: 3)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let result = await owner.enqueueCapture(expected: nil, whileFocused: { true }, copy: {
        pasteboard.writeTextExternally("Fresh selection")
        return true
    })
    #expect(result == .text("Fresh selection"))
    #expect(pasteboard.currentSnapshot() == original)
}

@Test func outsideClipboardChangeIsKept() async {
    let original = FakeFixtures.textSnapshot("Original")
    let outside = FakeFixtures.textSnapshot("From another app")
    let pasteboard = FakePasteboard(snapshot: original, changeCount: 5)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let result = await owner.enqueueTemporaryText("Temporary", whileFocused: { true }) { owns in
        let ownedBefore = await owns()
        pasteboard.replaceExternally(with: outside)
        let ownedAfter = await owns()
        return [ownedBefore, ownedAfter]
    }
    #expect(pasteboard.currentSnapshot() == outside)
}

@Test(arguments: [ClipboardProtection.concealed, .oversized, .promisedFile])
func protectedClipboardIsReportedAndUntouched(_ protection: ClipboardProtection) async {
    let initial = protectedSnapshot(protection)
    let pasteboard = FakePasteboard(snapshot: initial, changeCount: 11)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let before = pasteboard.currentSnapshot()
    let beforeCount = pasteboard.changeCount

    let capture = await owner.enqueueCapture(expected: nil, whileFocused: { true }, copy: {
        pasteboard.writeTextExternally("Should not copy")
        return true
    })
    #expect(capture == .protected(protection))
    #expect(pasteboard.currentSnapshot() == before)
    #expect(pasteboard.changeCount == beforeCount)

    let temporary: ClipboardOperation<Bool> = await owner.enqueueTemporaryText(
        "Temporary",
        whileFocused: { true }
    ) { owns in
        pasteboard.writeTextExternally("Should not paste")
        return await owns()
    }
    #expect(temporary == .protected(protection))
    #expect(pasteboard.currentSnapshot() == before)
    #expect(pasteboard.changeCount == beforeCount)
}

@Test func failedSnapshotIsReportedAndUntouched() async {
    let initial = FakeFixtures.textSnapshot("Original")
    let pasteboard = FakePasteboard(snapshot: initial, changeCount: 2)
    pasteboard.setForcedRead(.failed)
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let before = pasteboard.currentSnapshot()
    let beforeCount = pasteboard.changeCount

    let capture = await owner.enqueueCapture(expected: nil, whileFocused: { true }, copy: {
        pasteboard.writeTextExternally("Should not copy")
        return true
    })
    #expect(capture == .snapshotFailed)
    #expect(pasteboard.currentSnapshot() == before)
    #expect(pasteboard.changeCount == beforeCount)

    let temporary: ClipboardOperation<Bool> = await owner.enqueueTemporaryText(
        "Temporary",
        whileFocused: { true }
    ) { owns in
        pasteboard.writeTextExternally("Should not paste")
        return await owns()
    }
    #expect(temporary == .snapshotFailed)
    #expect(pasteboard.currentSnapshot() == before)
    #expect(pasteboard.changeCount == beforeCount)
}

@Test func copyWritesTextAndReadReturnsText() async {
    let pasteboard = FakePasteboard()
    let owner = ClipboardOwner(pasteboard: pasteboard, clock: FakeClock())
    let copy = await owner.enqueueCopyText("Copied text")
    #expect(copy == .copied)
    #expect(pasteboard.string() == "Copied text")
    #expect(pasteboard.changeCount > 0)
    let read = await owner.enqueueReadText()
    #expect(read == .text("Copied text"))
}
