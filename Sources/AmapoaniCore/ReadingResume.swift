import Foundation

public struct ReadingResumePoint: Equatable, Sendable {
    public var utf16Offset: Int
    public var elapsedMilliseconds: UInt64

    public init(utf16Offset: Int, elapsedMilliseconds: UInt64) {
        self.utf16Offset = utf16Offset
        self.elapsedMilliseconds = elapsedMilliseconds
    }
}

public enum ReadingResumeMapper {
    public static func anchorUTF16(
        in text: String,
        spokenWordRange: TextRange?,
        elapsedMilliseconds: UInt64,
        totalMilliseconds: UInt64
    ) -> Int {
        let count = text.utf16.count
        guard count > 0 else { return 0 }
        if let range = spokenWordRange {
            return TextEditing.clampedOffset(range.location, in: text, utf16Count: count)
        }
        guard elapsedMilliseconds > 0 else { return 0 }
        let estimated: Int
        if totalMilliseconds > 0 {
            let fraction = min(1.0, max(0.0, Double(elapsedMilliseconds) / Double(totalMilliseconds)))
            estimated = min(count - 1, max(0, Int((Double(count) * fraction).rounded(.down))))
        } else {
            estimated = 0
        }
        return sentenceStartUTF16(atOrBefore: estimated, in: text)
    }

    public static func sentenceStartUTF16(atOrBefore offset: Int, in text: String) -> Int {
        let count = text.utf16.count
        guard count > 0 else { return 0 }
        let clamped = min(max(0, TextEditing.clampedOffset(offset, in: text, utf16Count: count)), count - 1)
        let ns = text as NSString
        var index = clamped
        while index > 0 {
            let prev = ns.character(at: index - 1)
            if prev == 0x000A || prev == 0x000D || prev == 0x2029 {
                return skipLeadingWhitespaceUTF16(from: index, in: ns)
            }
            if (prev == 0x002E || prev == 0x0021 || prev == 0x003F),
               isWhitespaceUTF16(ns.character(at: index)) {
                return skipLeadingWhitespaceUTF16(from: index, in: ns)
            }
            index -= 1
        }
        return 0
    }

    public static func map(
        oldText: String,
        newText: String,
        anchorUTF16: Int
    ) -> Int? {
        let newCount = newText.utf16.count
        guard newCount > 0 else { return nil }
        let oldCount = oldText.utf16.count
        let clampedAnchor = TextEditing.clampedOffset(anchorUTF16, in: oldText, utf16Count: oldCount)
        let delta = TextEditing.minimalDelta(from: oldText, to: newText)
        let oldEditStart = delta.location
        let oldEditEnd = delta.location + delta.removed.utf16.count
        let lengthDelta = delta.inserted.utf16.count - delta.removed.utf16.count

        let mapped: Int
        if oldEditEnd <= clampedAnchor {
            mapped = clampedAnchor + lengthDelta
        } else if oldEditStart >= clampedAnchor {
            mapped = clampedAnchor
        } else {
            mapped = oldEditStart
        }

        let bounded = min(max(0, mapped), newCount)
        let safeMapped = TextEditing.clampedOffset(bounded, in: newText, utf16Count: newCount)
        guard safeMapped < newCount else { return nil }
        let ns = newText as NSString
        let nonWhitespace = skipLeadingWhitespaceUTF16(from: safeMapped, in: ns)
        guard nonWhitespace < newCount else { return nil }
        return TextEditing.clampedOffset(nonWhitespace, in: newText, utf16Count: newCount)
    }

    private static func skipLeadingWhitespaceUTF16(from offset: Int, in text: NSString) -> Int {
        var index = offset
        while index < text.length, isWhitespaceUTF16(text.character(at: index)) {
            index += 1
        }
        return index
    }

    private static func isWhitespaceUTF16(_ unit: unichar) -> Bool {
        guard let scalar = UnicodeScalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}
