import Foundation

public struct TextRange: Equatable, Hashable, Sendable {
    public var location: Int
    public var length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }

    public static let zero = TextRange(location: 0, length: 0)

    public var end: Int {
        let (sum, overflow) = max(0, location).addingReportingOverflow(max(0, length))
        return overflow ? Int.max : sum
    }

    public func clamped(toUTF16Count count: Int) -> TextRange {
        let limit = max(0, count)
        let start = min(max(0, location), limit)
        let length = min(max(0, length), limit - start)
        return TextRange(location: start, length: length)
    }

    public func clamped(to text: String) -> TextRange {
        TextEditing.clampedRange(self, in: text)
    }
}

public struct TextDelta: Equatable, Sendable {
    public var location: Int
    public var removed: String
    public var inserted: String

    public init(location: Int, removed: String, inserted: String) {
        self.location = location
        self.removed = removed
        self.inserted = inserted
    }
}

public enum TextEditing {
    private static let closingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "”", "’", "»", "…", "—"]

    public static func minimalDelta(from old: String, to new: String) -> TextDelta {
        if old == new {
            return TextDelta(location: 0, removed: "", inserted: "")
        }
        var oldCopy = old
        var newCopy = new
        let (prefixUTF8, suffixUTF8) = oldCopy.withUTF8 { oldBytes in
            newCopy.withUTF8 { newBytes in
                let minCount = min(oldBytes.count, newBytes.count)
                var prefix = 0
                while prefix < minCount, oldBytes[prefix] == newBytes[prefix] {
                    prefix += 1
                }
                var suffix = 0
                let remaining = minCount - prefix
                while suffix < remaining,
                      oldBytes[oldBytes.count - 1 - suffix] == newBytes[newBytes.count - 1 - suffix] {
                    suffix += 1
                }
                return (prefix, suffix)
            }
        }
        let oldUTF8 = old.utf8
        let newUTF8 = new.utf8
        var oldStart = utf8ScalarFloor(oldUTF8.index(oldUTF8.startIndex, offsetBy: prefixUTF8), in: old)
        var newStart = utf8ScalarFloor(newUTF8.index(newUTF8.startIndex, offsetBy: prefixUTF8), in: new)
        let oldRawEnd = oldUTF8.index(oldUTF8.endIndex, offsetBy: -suffixUTF8)
        let newRawEnd = newUTF8.index(newUTF8.endIndex, offsetBy: -suffixUTF8)
        var oldEnd = utf8CharacterCeil(oldRawEnd, in: old)
        var newEnd = utf8CharacterCeil(newRawEnd, in: new)
        oldStart = characterFloor(oldStart, in: old)
        newStart = characterFloor(newStart, in: new)
        while true {
            let oldPrefixLen = old[..<oldStart].utf16.count
            let newPrefixLen = new[..<newStart].utf16.count
            if oldPrefixLen == newPrefixLen { break }
            if oldPrefixLen > newPrefixLen {
                if oldStart == old.startIndex { break }
                oldStart = old.index(before: oldStart)
            } else {
                if newStart == new.startIndex { break }
                newStart = new.index(before: newStart)
            }
        }
        if oldEnd < oldStart { oldEnd = oldStart }
        if newEnd < newStart { newEnd = newStart }
        while true {
            let oldSuffixLen = old[oldEnd...].utf16.count
            let newSuffixLen = new[newEnd...].utf16.count
            if oldSuffixLen == newSuffixLen { break }
            if oldSuffixLen > newSuffixLen {
                if oldEnd == old.endIndex { break }
                oldEnd = old.index(after: oldEnd)
            } else {
                if newEnd == new.endIndex { break }
                newEnd = new.index(after: newEnd)
            }
        }
        let location = old[..<oldStart].utf16.count
        return TextDelta(
            location: location,
            removed: String(old[oldStart..<oldEnd]),
            inserted: String(new[newStart..<newEnd])
        )
    }

    private static func utf8ScalarFloor(_ index: String.Index, in string: String) -> String.Index {
        if index == string.endIndex { return index }
        return index.samePosition(in: string.unicodeScalars) ?? {
            var current = index
            while current > string.startIndex {
                current = string.utf8.index(before: current)
                if let scalar = current.samePosition(in: string.unicodeScalars) {
                    return scalar
                }
            }
            return string.startIndex
        }()
    }

    private static func characterFloor(_ index: String.Index, in string: String) -> String.Index {
        if index == string.endIndex { return index }
        if let aligned = index.samePosition(in: string) { return aligned }
        var current = index
        while current > string.startIndex {
            current = string.utf8.index(before: current)
            if let aligned = current.samePosition(in: string) {
                return aligned
            }
        }
        return string.startIndex
    }

    private static func utf8CharacterCeil(_ index: String.Index, in string: String) -> String.Index {
        if index == string.endIndex { return index }
        if let aligned = index.samePosition(in: string) { return aligned }
        var current = index
        while current < string.endIndex {
            current = string.utf8.index(after: current)
            if current == string.endIndex { return string.endIndex }
            if let aligned = current.samePosition(in: string) {
                return aligned
            }
        }
        return string.endIndex
    }

    static func replacingUTF16(
        in text: String,
        location: Int,
        length: Int,
        with replacement: String,
        utf16Count: Int? = nil
    ) -> String {
        let ns = text as NSString
        let count = utf16Count ?? ns.length
        let safeLocation = min(max(0, location), count)
        let safeLength = min(max(0, length), count - safeLocation)
        return ns.replacingCharacters(in: NSRange(location: safeLocation, length: safeLength), with: replacement)
    }

    public static func clampedOffset(_ offset: Int, in text: String) -> Int {
        clampedOffset(offset, in: text, utf16Count: text.utf16.count)
    }

    public static func clampedRange(_ range: TextRange, in text: String) -> TextRange {
        clampedRange(range, in: text, utf16Count: text.utf16.count)
    }

    public static func insertDictation(_ text: String, into draft: String, cursor: Int?) -> (text: String, cursor: Int) {
        insertDictation(text, into: draft, cursor: cursor, utf16Count: draft.utf16.count)
    }

    public static func insertReplacingSelection(_ insertion: String, into draft: String, selection: TextRange?) -> (text: String, cursor: Int) {
        insertReplacingSelection(insertion, into: draft, selection: selection, utf16Count: draft.utf16.count)
    }

    static func clampedOffset(_ offset: Int, in text: String, utf16Count count: Int) -> Int {
        if offset <= 0 { return 0 }
        if offset >= count { return count }
        guard let (start, end) = clusterBounds(containing: offset, in: text) else { return offset }
        if offset <= start { return start }
        if offset >= end { return end }
        return offset - start <= end - offset ? start : end
    }

    static func clampedRange(_ range: TextRange, in text: String, utf16Count count: Int) -> TextRange {
        let raw = range.clamped(toUTF16Count: count)
        if raw.length == 0 {
            let point = clampedOffset(raw.location, in: text, utf16Count: count)
            return TextRange(location: point, length: 0)
        }
        let start = floorBoundary(raw.location, in: text, utf16Count: count)
        let rawEnd = raw.location + raw.length
        let end = ceilBoundary(rawEnd, in: text, utf16Count: count)
        let finalEnd = max(start, end)
        return TextRange(location: start, length: finalEnd - start)
    }

    private static func floorBoundary(_ offset: Int, in text: String, utf16Count count: Int) -> Int {
        if offset <= 0 { return 0 }
        if offset >= count { return count }
        guard let (start, end) = clusterBounds(containing: offset, in: text) else { return offset }
        if offset >= end { return offset }
        return start
    }

    private static func ceilBoundary(_ offset: Int, in text: String, utf16Count count: Int) -> Int {
        if offset <= 0 { return 0 }
        if offset >= count { return count }
        guard let (start, end) = clusterBounds(containing: offset, in: text) else { return offset }
        if offset <= start { return offset }
        return end
    }

    private static func clusterBounds(containing offset: Int, in text: String) -> (Int, Int)? {
        let ns = text as NSString
        guard offset >= 0, offset < ns.length else { return nil }
        if offset > 0, ns.character(at: offset - 1) == 0x000D, ns.character(at: offset) == 0x000A {
            return (offset - 1, offset + 1)
        }
        let range = ns.rangeOfComposedCharacterSequence(at: offset)
        return (range.location, range.location + range.length)
    }

    static func insertDictation(_ text: String, into draft: String, cursor: Int?, utf16Count count: Int) -> (text: String, cursor: Int) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawCursor = cursor ?? count
        let insertionOffset = clampedOffset(rawCursor, in: draft, utf16Count: count)
        guard !trimmed.isEmpty else {
            return (draft, insertionOffset)
        }
        if cursor == nil {
            if !draft.isEmpty && !draft.hasSuffix("\n") {
                let result = draft + "\n" + trimmed
                return (result, result.utf16.count)
            }
            let result = draft + trimmed
            return (result, result.utf16.count)
        }
        let index = utf16Index(insertionOffset, in: draft)
        let prefix = draft[..<index]
        let suffix = draft[index...]
        var inserted = ""
        if let last = prefix.last, !last.isWhitespace {
            inserted.append(" ")
        }
        inserted.append(trimmed)
        if let first = suffix.first, !first.isWhitespace, !closingPunctuation.contains(first) {
            inserted.append(" ")
        }
        let result = String(prefix) + inserted + String(suffix)
        return (result, insertionOffset + inserted.utf16.count)
    }

    static func joinDictation(_ first: String, _ second: String) -> String {
        let a = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = second.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if let firstCharacter = b.first, closingPunctuation.contains(firstCharacter) {
            return a + b
        }
        return a + " " + b
    }

    static func insertReplacingSelection(_ insertion: String, into draft: String, selection: TextRange?, utf16Count count: Int) -> (text: String, cursor: Int) {
        let normalized: TextRange
        if let selection {
            normalized = clampedRange(selection, in: draft, utf16Count: count)
        } else {
            normalized = TextRange(location: count, length: 0)
        }
        let startIndex = utf16Index(normalized.location, in: draft)
        let endOffset = normalized.location + normalized.length
        let endIndex = utf16Index(endOffset, in: draft)
        let prefix = draft[..<startIndex]
        let suffix = draft[endIndex...]
        let result = String(prefix) + insertion + String(suffix)
        return (result, normalized.location + insertion.utf16.count)
    }

    private static func utf16Index(_ offset: Int, in text: String) -> String.Index {
        let utf16 = text.utf16
        return utf16.index(utf16.startIndex, offsetBy: offset)
    }
}
