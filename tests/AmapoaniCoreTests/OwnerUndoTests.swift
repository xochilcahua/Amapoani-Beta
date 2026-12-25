import Foundation
import Testing
import AmapoaniCore

@MainActor
private func beginDictation(_ store: InteractionStore, expanded: Bool = true) throws -> SpeechTaskID {
    let effects = store.apply(.startDictation(expanded: expanded, destination: .none))
    let start = try #require(effects.compactMap { effect -> DictationStart? in
        if case .startDictation(let value) = effect { return value }
        return nil
    }.first)
    return start.taskID
}

@MainActor
@Test func undoDuringDictationTakesBackTypingAndKeepsWordsBeforeInsideAndAfter() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Start ", selection: TextRange(location: 6, length: 0)))
    let taskID = try beginDictation(store)
    store.apply(.dictationSegment(taskID: taskID, text: "one"))
    store.apply(.dictationSegment(taskID: taskID, text: "two"))
    store.apply(.changeDraft(text: "Start one twoX", selection: TextRange(location: 14, length: 0)))
    store.apply(.dictationSegment(taskID: taskID, text: "three"))
    #expect(store.state.draft == "Start one twoX three")

    store.apply(.undoDraft)
    #expect(store.state.draft == "Start one two three")
    #expect(store.state.isConsistent)

    store.apply(.undoDraft)
    #expect(store.state.draft == "Start one two three")

    store.apply(.redoDraft)
    #expect(store.state.draft == "Start one twoX three")

    store.apply(.dictationSegment(taskID: taskID, text: "four"))
    #expect(store.state.draft.hasSuffix("four"))
    #expect(store.state.draft.contains("one"))
    #expect(store.state.draft.contains("twoX"))
    #expect(store.state.draft.contains("three"))
    #expect(store.state.isConsistent)
}

@MainActor
@Test func undoDuringShortDictationKeepsPendingWordsAndTakesBackPaste() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store, expanded: false)
    store.apply(.pasteAtCursor(text: "note"))
    store.apply(.dictationSegment(taskID: taskID, text: "alpha"))
    store.apply(.expand)
    store.apply(.dictationSegment(taskID: taskID, text: "beta"))
    #expect(store.state.draft.contains("note"))

    store.apply(.undoDraft)
    #expect(!store.state.draft.contains("note"))
    #expect(store.state.draft.contains("alpha"))
    #expect(store.state.draft.contains("beta"))
    #expect(store.state.isConsistent)

    store.apply(.redoDraft)
    #expect(store.state.draft.contains("note"))
    #expect(store.state.draft.contains("alpha"))
    #expect(store.state.draft.contains("beta"))
    #expect(store.state.isConsistent)
}

@MainActor
@Test func undoWithoutAnyUserEditDuringDictationChangesNothing() throws {
    let store = InteractionStore()
    let taskID = try beginDictation(store)
    store.apply(.dictationSegment(taskID: taskID, text: "hello"))
    #expect(store.state.draft == "hello")

    store.apply(.undoDraft)
    #expect(store.state.draft == "hello")
    #expect(store.state.canUndoDraft == false)
}

@MainActor
@Test func undoAfterDictationRemovesItAndKeepsUserEditsThenRedoRestores() throws {
    let store = InteractionStore()
    store.apply(.changeDraft(text: "Base ", selection: TextRange(location: 5, length: 0)))
    let taskID = try beginDictation(store)
    store.apply(.dictationSegment(taskID: taskID, text: "hello"))
    store.apply(.changeDraft(text: "Base helloX", selection: TextRange(location: 11, length: 0)))
    store.apply(.dictationSegment(taskID: taskID, text: "world"))
    #expect(store.state.draft == "Base helloX world")
    store.apply(.finishDictation)
    store.apply(.dictationFinished(taskID: taskID, remainingText: ""))
    #expect(store.state.activity == .none)

    store.apply(.undoDraft)
    #expect(store.state.draft == "Base X")
    store.apply(.redoDraft)
    #expect(store.state.draft == "Base helloX world")

    store.apply(.undoDraft)
    store.apply(.undoDraft)
    #expect(store.state.draft == "Base ")
    #expect(store.state.isConsistent)
}

private struct RandomSource {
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

    mutating func int(_ upperBound: Int) -> Int {
        guard upperBound > 0 else { return 0 }
        return Int(next() % UInt64(upperBound))
    }
}

private struct UndoEntry {
    enum Kind {
        case user
        case dictation
    }

    var kind: Kind
    var location: Int
    var removed: String
    var inserted: String
    var undone = false
}

private let closingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "”", "’", "»", "…", "—"]

private func boundaries(_ text: String) -> [Int] {
    var result = [0]
    var offset = 0
    for character in text {
        offset += character.utf16.count
        result.append(offset)
    }
    return result
}

private func change(from old: String, to new: String) -> (location: Int, removed: String, inserted: String) {
    let oldCharacters = Array(old)
    let newCharacters = Array(new)
    var prefix = 0
    while prefix < oldCharacters.count, prefix < newCharacters.count,
          oldCharacters[prefix].unicodeScalars.elementsEqual(newCharacters[prefix].unicodeScalars) {
        prefix += 1
    }
    var suffix = 0
    while suffix < oldCharacters.count - prefix, suffix < newCharacters.count - prefix,
          oldCharacters[oldCharacters.count - 1 - suffix].unicodeScalars.elementsEqual(newCharacters[newCharacters.count - 1 - suffix].unicodeScalars) {
        suffix += 1
    }
    let removed = String(oldCharacters[prefix..<(oldCharacters.count - suffix)])
    let inserted = String(newCharacters[prefix..<(newCharacters.count - suffix)])
    let location = String(newCharacters[0..<prefix]).utf16.count
    return (location, removed, inserted)
}

private struct UndoLogModel {
    var text = ""
    var entries: [UndoEntry] = []
    var redo: [Int] = []
    var dictationStart = 0
    var lockedPrefix: Int?

    mutating func begin() {
        dictationStart = entries.count
        lockedPrefix = text.utf16.count
    }

    mutating func userEdit(_ newText: String) {
        let delta = change(from: text, to: newText)
        entries.append(UndoEntry(kind: .user, location: delta.location, removed: delta.removed, inserted: delta.inserted))
        redo.removeAll()
        text = newText
        movePlace(delta.location, delta.removed.utf16.count, delta.inserted.utf16.count)
    }

    mutating func paste(at location: Int, length: Int, _ insertion: String) {
        let ns = text as NSString
        let safeLocation = min(max(0, location), ns.length)
        let safeLength = min(max(0, length), ns.length - safeLocation)
        let removed = ns.substring(with: NSRange(location: safeLocation, length: safeLength))
        let newText = ns.replacingCharacters(in: NSRange(location: safeLocation, length: safeLength), with: insertion)
        if newText != text {
            entries.append(UndoEntry(kind: .user, location: safeLocation, removed: removed, inserted: insertion))
            redo.removeAll()
            text = newText
            movePlace(safeLocation, safeLength, insertion.utf16.count)
        }
    }

    mutating func clear() {
        guard !text.isEmpty else { return }
        entries.append(UndoEntry(kind: .user, location: 0, removed: text, inserted: ""))
        redo.removeAll()
        text = ""
        lockedPrefix = 0
    }

    mutating func dictate(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let ns = text as NSString
        let location = min(max(0, lockedPrefix ?? ns.length), ns.length)
        let prefix = ns.substring(to: location)
        let suffix = ns.substring(from: location)
        var inserted = ""
        if let last = prefix.last, !last.isWhitespace { inserted.append(" ") }
        inserted.append(trimmed)
        if let first = suffix.first, !first.isWhitespace, !closingPunctuation.contains(first) { inserted.append(" ") }
        entries.append(UndoEntry(kind: .dictation, location: location, removed: "", inserted: inserted))
        redo.removeAll()
        text = prefix + inserted + suffix
        lockedPrefix = location + inserted.utf16.count
    }

    mutating func undo() {
        guard let index = entries.indices.last(where: {
            $0 >= dictationStart && entries[$0].kind == .user && !entries[$0].undone
        }) else { return }
        entries[index].undone = true
        redo.append(index)
        replay()
    }

    mutating func redoLast() {
        guard let index = redo.popLast() else { return }
        entries[index].undone = false
        replay()
    }

    private mutating func replay() {
        text = ""
        lockedPrefix = 0
        for index in entries.indices where !entries[index].undone {
            if entries[index].kind == .dictation {
                entries[index].location = lockedPrefix ?? 0
            }
            let entry = entries[index]
            let range = NSRange(location: entry.location, length: entry.removed.utf16.count)
            text = (text as NSString).replacingCharacters(in: range, with: entry.inserted)
            movePlace(entry.location, range.length, entry.inserted.utf16.count)
        }
    }

    private mutating func movePlace(_ location: Int, _ removed: Int, _ inserted: Int) {
        guard let place = lockedPrefix, place >= location else { return }
        lockedPrefix = max(place - removed, location) + inserted
    }
}

@MainActor
@Test func thousandRandomInterleavingsMatchTheUndoLogModel() throws {
    let tokens = ["A", "é", "😀", "e\u{0301}", "🇺🇸", "👨‍👩‍👧‍👦", "word", " ", "x y"]
    let dictated = ["alpha", "beta", "ñ", "😀", "e\u{0301}", "done."]
    var random = RandomSource(seed: 0x5A17_2026)
    for sequence in 0..<1_000 {
        let store = InteractionStore()
        var model = UndoLogModel()
        store.apply(.selectDraft(TextRange(location: 0, length: 0)))
        let taskID = try beginDictation(store)
        model.begin()
        var history: [String] = []
        var lastWasUndoRedo = false
        for _ in 0..<25 {
            var choice = random.int(100)
            if lastWasUndoRedo, (48..<68).contains(choice) {
                choice = 92
            }
            let points = boundaries(model.text)
            switch choice {
            case 0..<28:
                let start = random.int(points.count)
                let end = start + random.int(points.count - start)
                let token = tokens[random.int(tokens.count)]
                let ns = model.text as NSString
                let range = NSRange(location: points[start], length: points[end] - points[start])
                let newText: String
                switch random.int(3) {
                case 0:
                    newText = ns.replacingCharacters(in: NSRange(location: points[start], length: 0), with: token)
                case 1:
                    newText = ns.replacingCharacters(in: range, with: "")
                default:
                    newText = ns.replacingCharacters(in: range, with: token)
                }
                store.apply(.selectDraft(TextRange(location: points[start], length: 0)))
                if newText != model.text {
                    store.apply(.changeDraft(text: newText, selection: TextRange(location: points[start], length: 0)))
                    model.userEdit(newText)
                }
                history.append("change \(newText.debugDescription)")
                lastWasUndoRedo = false
            case 28..<42:
                let start = random.int(points.count)
                let end = start + random.int(points.count - start)
                let token = tokens[random.int(tokens.count)]
                store.apply(.selectDraft(TextRange(location: points[start], length: points[end] - points[start])))
                store.apply(.pasteAtCursor(text: token))
                model.paste(at: points[start], length: points[end] - points[start], token)
                history.append("paste \(token.debugDescription) at \(points[start])")
                lastWasUndoRedo = false
            case 42..<48:
                store.apply(.clearDraft)
                model.clear()
                history.append("clear")
                lastWasUndoRedo = false
            case 48..<68:
                let word = dictated[random.int(dictated.count)]
                store.apply(.dictationSegment(taskID: taskID, text: word))
                model.dictate(word)
                history.append("dictate \(word.debugDescription)")
                lastWasUndoRedo = false
            case 68..<82:
                store.apply(.undoDraft)
                model.undo()
                history.append("undo")
                lastWasUndoRedo = true
            case 82..<92:
                store.apply(.redoDraft)
                model.redoLast()
                history.append("redo")
                lastWasUndoRedo = true
            default:
                let start = random.int(points.count)
                let end = start + random.int(points.count - start)
                store.apply(.selectDraft(TextRange(location: points[start], length: points[end] - points[start])))
                history.append("select \(points[start]) \(points[end] - points[start])")
                lastWasUndoRedo = false
            }
            let context = history.suffix(6).joined(separator: " | ")
            #expect(store.state.draft == model.text, "sequence \(sequence): \(context)")
            #expect(store.state.isConsistent, "sequence \(sequence): \(context)")
            if store.state.draft != model.text {
                return
            }
        }
    }
}
