import Foundation
import Testing
import AmapoaniCore

private struct ModelRNG {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }

    mutating func bound(_ count: Int) -> Int {
        Int(next() % UInt64(count))
    }
}

private struct DraftSnapshotModel: Equatable {
    var draft: String
    var cursor: Int?
    var selection: AmapoaniCore.TextRange?
    var dictated: [AmapoaniCore.TextRange] = []
}

private struct ModelDictation {
    var phase: DictationPhase
    var pending: String
    var lockedPrefix: Int?
    var staysInDraft: Bool
    var verified: Bool
    var dictated: [AmapoaniCore.TextRange] = []
    var undoAtStart: [DraftSnapshotModel] = []
}

private struct DraftModel {
    var draft = ""
    var cursor: Int? = nil
    var selection: AmapoaniCore.TextRange? = nil
    var undo: [DraftSnapshotModel] = []
    var redo: [DraftSnapshotModel] = []
    var lastTyping = false
    var lastDictation = false
    var isExpanded = false
    var dictation: ModelDictation? = nil
    var beforeDelivery: DraftSnapshotModel? = nil
    var undoBeforeDelivery: [DraftSnapshotModel] = []

    private static let closing: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "”", "’", "»", "…", "—"]

    private func boundaries(_ text: String) -> [Int] {
        var result = [0]
        var offset = 0
        for character in text {
            offset += character.utf16.count
            result.append(offset)
        }
        return result
    }

    private func clampPoint(_ offset: Int, _ text: String) -> Int {
        let count = text.utf16.count
        if offset <= 0 { return 0 }
        if offset >= count { return count }
        let points = boundaries(text)
        for (index, point) in points.enumerated() where point >= offset {
            if point == offset { return offset }
            let previous = points[index - 1]
            return offset - previous <= point - offset ? previous : point
        }
        return count
    }

    private func clampRange(_ range: AmapoaniCore.TextRange, _ text: String) -> AmapoaniCore.TextRange {
        let count = text.utf16.count
        let rawStart = min(max(0, range.location), count)
        let rawLength = min(max(0, range.length), count - rawStart)
        if rawLength == 0 {
            let point = clampPoint(rawStart, text)
            return AmapoaniCore.TextRange(location: point, length: 0)
        }
        let rawEnd = rawStart + rawLength
        let points = boundaries(text)
        let start = points.last { $0 <= rawStart } ?? 0
        let end = points.first { $0 >= rawEnd } ?? count
        let finalEnd = max(start, end)
        return AmapoaniCore.TextRange(location: start, length: finalEnd - start)
    }

    private func split(_ text: String, at offset: Int) -> (String, String) {
        var accumulated = 0
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            let length = String(text[index..<next]).utf16.count
            if accumulated + length > offset { break }
            accumulated += length
            index = next
        }
        return (String(text[..<index]), String(text[index...]))
    }

    private func insertDictation(_ text: String, into draft: String, cursor: Int?) -> (String, Int) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (draft, cursor.map { clampPoint($0, draft) } ?? draft.utf16.count)
        }
        if cursor == nil {
            if !draft.isEmpty && !draft.hasSuffix("\n") {
                let result = draft + "\n" + trimmed
                return (result, result.utf16.count)
            }
            let result = draft + trimmed
            return (result, result.utf16.count)
        }
        let offset = clampPoint(cursor ?? 0, draft)
        let (prefix, suffix) = split(draft, at: offset)
        var inserted = ""
        if let last = prefix.last, !last.isWhitespace {
            inserted += " "
        }
        inserted += trimmed
        if let first = suffix.first, !first.isWhitespace, !Self.closing.contains(first) {
            inserted += " "
        }
        return (prefix + inserted + suffix, offset + inserted.utf16.count)
    }

    private func insertReplacing(_ insertion: String, into draft: String, selection: AmapoaniCore.TextRange?) -> (String, Int) {
        let count = draft.utf16.count
        let normalized = selection.map { clampRange($0, draft) } ?? AmapoaniCore.TextRange(location: count, length: 0)
        let (prefix, _) = split(draft, at: normalized.location)
        let (_, suffix) = split(draft, at: normalized.location + normalized.length)
        let result = prefix + insertion + suffix
        return (result, normalized.location + insertion.utf16.count)
    }

    mutating func joinDictation(_ first: String, _ second: String) -> String {
        let a = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = second.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if let first = b.first, Self.closing.contains(first) { return a + b }
        return a + " " + b
    }

    private func snapshot() -> DraftSnapshotModel {
        DraftSnapshotModel(draft: draft, cursor: cursor, selection: selection)
    }

    private mutating func pushUndo() {
        undo.append(snapshot())
    }

    private mutating func recordEdit(coalescingTyping: Bool) {
        if coalescingTyping && lastTyping && !undo.isEmpty {
            redo.removeAll()
            return
        }
        pushUndo()
        redo.removeAll()
        lastTyping = coalescingTyping
        lastDictation = false
    }

    mutating func changeDraft(text: String, range: AmapoaniCore.TextRange) {
        let normalized = clampRange(range, text)
        let newCursor = normalized.length == 0 ? normalized.location : normalized.location + normalized.length
        if text != draft {
            recordEdit(coalescingTyping: true)
            draft = text
        } else {
            lastTyping = false
        }
        selection = normalized
        cursor = newCursor
    }

    mutating func selectDraft(_ range: AmapoaniCore.TextRange) {
        let normalized = clampRange(range, draft)
        selection = normalized
        cursor = normalized.length == 0 ? normalized.location : normalized.location + normalized.length
        lastTyping = false
    }

    mutating func pasteDraft(text: String) {
        if text != draft {
            recordEdit(coalescingTyping: false)
            draft = text
        }
        cursor = text.utf16.count
        selection = AmapoaniCore.TextRange(location: cursor ?? 0, length: 0)
    }

    mutating func pasteAtCursor(text: String) {
        let result = insertReplacing(text, into: draft, selection: selection ?? cursor.map { AmapoaniCore.TextRange(location: $0, length: 0) })
        if result.0 != draft {
            recordEdit(coalescingTyping: false)
            draft = result.0
        }
        cursor = result.1
        selection = AmapoaniCore.TextRange(location: result.1, length: 0)
    }

    mutating func clearDraft() {
        if !draft.isEmpty {
            recordEdit(coalescingTyping: false)
            draft = ""
        }
        cursor = 0
        selection = AmapoaniCore.TextRange(location: 0, length: 0)
    }

    mutating func undoDraft() {
        guard let entry = undo.popLast() else { return }
        var current = snapshot()
        current.dictated = entry.dictated
        redo.append(current)
        draft = entry.draft
        if entry.dictated.isEmpty {
            cursor = entry.cursor
            selection = entry.selection
        }
        for range in entry.dictated.reversed() {
            takeOut(range)
        }
        lastTyping = false
        lastDictation = false
    }

    mutating func redoDraft() {
        guard let entry = redo.popLast() else { return }
        var current = snapshot()
        current.dictated = entry.dictated
        undo.append(current)
        draft = entry.draft
        if entry.dictated.isEmpty {
            cursor = entry.cursor
            selection = entry.selection
        }
        for range in entry.dictated {
            putIn(range)
        }
        lastTyping = false
        lastDictation = false
    }

    private mutating func insertDictationContent(_ text: String, cursor insertionCursor: Int?) -> Int {
        let result = insertDictation(text, into: draft, cursor: insertionCursor)
        if result.0 != draft {
            if !(lastDictation && !undo.isEmpty) {
                pushUndo()
            }
            redo.removeAll()
            lastTyping = false
            lastDictation = true
            let length = result.0.utf16.count - draft.utf16.count
            let range = AmapoaniCore.TextRange(location: result.1 - length, length: length)
            undo[undo.count - 1].dictated.append(range)
            draft = result.0
            putIn(range)
        }
        if cursor == nil {
            cursor = result.1
            selection = AmapoaniCore.TextRange(location: result.1, length: 0)
        }
        return result.1
    }

    private mutating func putIn(_ range: AmapoaniCore.TextRange) {
        moveCursor(
            start: { $0 >= range.location ? $0 + range.length : $0 },
            end: { $0 > range.location ? $0 + range.length : $0 }
        )
    }

    private mutating func takeOut(_ range: AmapoaniCore.TextRange) {
        let move: (Int) -> Int = { $0 <= range.location ? $0 : max(range.location, $0 - range.length) }
        moveCursor(start: move, end: move)
    }

    private mutating func moveCursor(start: (Int) -> Int, end: (Int) -> Int) {
        if let current = selection, current.length > 0 {
            let first = start(current.location)
            let last = max(first, end(current.end))
            selection = AmapoaniCore.TextRange(location: first, length: last - first)
            cursor = last
        } else if let point = cursor {
            let moved = start(point)
            cursor = moved
            selection = AmapoaniCore.TextRange(location: moved, length: 0)
        }
    }

    mutating func startDictation(expanded: Bool, destination: DictationDestination) {
        let lock = cursor.map { clampPoint($0, draft) }
        if let lock {
            cursor = lock
            selection = AmapoaniCore.TextRange(location: lock, length: 0)
        }
        isExpanded = expanded
        dictation = ModelDictation(
            phase: .recording,
            pending: "",
            lockedPrefix: lock,
            staysInDraft: expanded,
            verified: destination.isVerified,
            undoAtStart: undo
        )
        lastTyping = false
        lastDictation = false
    }

    mutating func expand() {
        isExpanded = true
        guard var current = dictation else { return }
        if current.phase != .delivering, !current.pending.isEmpty {
            let newCursor = insertDictationContent(current.pending, cursor: current.lockedPrefix ?? cursor)
            current.lockedPrefix = newCursor
            current.pending = ""
            current.dictated = undo.last?.dictated ?? []
        }
        dictation = current
    }

    mutating func collapse() {
        isExpanded = false
    }

    mutating func cancelDictation() {
        guard let current = dictation,
              current.phase == .recording || current.phase == .paused else { return }
        dictation = nil
    }

    mutating func deliveryCompleted(_ outcome: DeliveryOutcome) {
        guard let current = dictation, current.phase == .delivering else { return }
        switch outcome {
        case .confirmed, .alreadyPresent:
            break
        case .unavailable, .uncertain, .failed:
            isExpanded = true
            let pending = current.pending.trimmingCharacters(in: .whitespacesAndNewlines)
            if let kept = beforeDelivery {
                draft = kept.draft
                cursor = kept.cursor
                selection = kept.selection
                undo = undoBeforeDelivery
            } else if !pending.isEmpty {
                _ = insertDictationContent(pending, cursor: current.lockedPrefix ?? cursor)
            }
        }
        beforeDelivery = nil
        dictation = nil
    }

    mutating func dictationSegment(_ text: String) {
        guard var current = dictation else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isExpanded {
            let newCursor = insertDictationContent(trimmed, cursor: current.lockedPrefix ?? cursor)
            current.lockedPrefix = newCursor
            current.dictated = undo.last?.dictated ?? []
            dictation = current
        } else {
            current.pending = joinDictation(current.pending, trimmed)
            dictation = current
        }
    }

    mutating func finishDictation() {
        guard var current = dictation else { return }
        current.phase = .finishing
        dictation = current
    }

    mutating func dictationFinished(_ remainingText: String) {
        guard var current = dictation else { return }
        if !current.staysInDraft, current.verified, !current.dictated.isEmpty {
            _ = insertDictationContent(
                joinDictation(current.pending, remainingText),
                cursor: current.lockedPrefix ?? cursor
            )
            beforeDelivery = snapshot()
            undoBeforeDelivery = undo
            for range in (undo.last?.dictated ?? []).reversed() {
                let (prefix, rest) = split(draft, at: range.location)
                draft = prefix + String(decoding: Array(rest.utf16).dropFirst(range.length), as: UTF16.self)
                takeOut(range)
            }
            undo = current.undoAtStart
            redo.removeAll()
            lastTyping = false
            lastDictation = false
            current.phase = .delivering
            dictation = current
            return
        }
        if !current.staysInDraft, current.verified {
            let combined = joinDictation(current.pending, remainingText)
            if combined.isEmpty {
                dictation = nil
                return
            }
            current.phase = .delivering
            current.pending = combined
            dictation = current
            return
        }
        if current.pending.isEmpty {
            let trimmed = remainingText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                isExpanded = true
                _ = insertDictationContent(trimmed, cursor: current.lockedPrefix ?? cursor)
            }
        } else {
            let combined = joinDictation(current.pending, remainingText)
            let trimmed = combined.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                isExpanded = true
                _ = insertDictationContent(trimmed, cursor: current.lockedPrefix ?? cursor)
            }
        }
        dictation = nil
    }
}

private let modelTexts = ["", "a", "ab", "Hello", "Hello world", "a😀b", "e\u{0301}x", " x ", "done!", "🇺🇸", "👨‍👩‍👧‍👦"]

@MainActor
@Test func randomDraftSequencesMatchIndependentModel() throws {
    var rng = ModelRNG(seed: 0xD9A47_2026)
    for sequence in 0..<600 {
        let store = InteractionStore()
        let model = Box()
        model.value = DraftModel()
        var history: [String] = []
        for _ in 0..<40 {
            let event: InteractionEvent
            if let active = model.value.dictation {
                let guardTaskID = {
                    store.state.activeTaskID
                }
                if rng.bound(100) < 15 {
                    if rng.bound(2) == 0 {
                        event = .expand
                        model.value.expand()
                    } else {
                        event = .collapse
                        model.value.collapse()
                    }
                } else if active.phase == .recording {
                    guard let taskID = guardTaskID() else {
                        #expect(Bool(false), "missing task id in sequence \(sequence)")
                        return
                    }
                    if rng.bound(100) < 65 {
                        let text = modelTexts[rng.bound(modelTexts.count)]
                        event = .dictationSegment(taskID: taskID, text: text)
                        model.value.dictationSegment(text)
                    } else if rng.bound(100) < 10 {
                        event = .cancelDictation
                        model.value.cancelDictation()
                    } else {
                        event = .finishDictation
                        model.value.finishDictation()
                    }
                } else if active.phase == .finishing {
                    guard let taskID = guardTaskID() else {
                        #expect(Bool(false), "missing task id in sequence \(sequence)")
                        return
                    }
                    if rng.bound(100) < 12 {
                        event = .cancelDictation
                        model.value.cancelDictation()
                    } else {
                        let text = rng.bound(3) == 0 ? "" : modelTexts[rng.bound(modelTexts.count)]
                        event = .dictationFinished(taskID: taskID, remainingText: text)
                        model.value.dictationFinished(text)
                    }
                } else {
                    guard let taskID = guardTaskID() else {
                        #expect(Bool(false), "missing task id in sequence \(sequence)")
                        return
                    }
                    if rng.bound(100) < 12 {
                        event = .cancelDictation
                        model.value.cancelDictation()
                    } else {
                        let outcomes: [DeliveryOutcome] = [
                            .confirmed, .alreadyPresent, .unavailable, .uncertain, .failed(message: "Blocked")
                        ]
                        let outcome = outcomes[rng.bound(outcomes.count)]
                        event = .deliveryCompleted(taskID: taskID, outcome: outcome)
                        model.value.deliveryCompleted(outcome)
                    }
                }
            } else {
                let draftLength = model.value.draft.utf16.count
                let range = AmapoaniCore.TextRange(
                    location: rng.bound(draftLength + 5) - 2,
                    length: rng.bound(5) - 1
                )
                switch rng.bound(100) {
                case 0..<22:
                    let text = modelTexts[rng.bound(modelTexts.count)]
                    event = .changeDraft(text: text, selection: range)
                    model.value.changeDraft(text: text, range: range)
                case 22..<38:
                    event = .selectDraft(range)
                    model.value.selectDraft(range)
                case 38..<47:
                    let text = modelTexts[rng.bound(modelTexts.count)]
                    event = .pasteDraft(text: text)
                    model.value.pasteDraft(text: text)
                case 47..<64:
                    let text = modelTexts[rng.bound(modelTexts.count)]
                    event = .pasteAtCursor(text: text)
                    model.value.pasteAtCursor(text: text)
                case 64..<70:
                    event = .clearDraft
                    model.value.clearDraft()
                case 70..<82:
                    event = .undoDraft
                    model.value.undoDraft()
                case 82..<90:
                    event = .redoDraft
                    model.value.redoDraft()
                case 90..<96:
                    let expanded = rng.bound(2) == 0
                    let destination: DictationDestination = rng.bound(3) == 0
                        ? .verified(label: "Notes")
                        : .none
                    event = .startDictation(expanded: expanded, destination: destination)
                    model.value.startDictation(expanded: expanded, destination: destination)
                default:
                    event = .expand
                }
            }
            history.append(String(describing: event))
            _ = store.apply(event)
            if store.state.draft != model.value.draft {
                let context = history.suffix(8).joined(separator: " | ")
                #expect(store.state.draft == model.value.draft, "sequence \(sequence): \(context)")
                return
            }
            #expect(store.state.isConsistent)
        }
    }
}

private final class Box {
    var value = DraftModel()
}
