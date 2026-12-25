import AppKit
import Foundation

@MainActor
public final class CapsuleTextView: NSTextView {
    public var onRequestFocus: (() -> Void)?
    public var onFollowAlongClick: (() -> Void)?
    public var onPasteAction: (() -> Void)?
    public var onUndoAction: (() -> Void)?
    public var onRedoAction: (() -> Void)?
    var onCompositionEnd: (() -> Void)?
    private var isInsertingText = false
    public internal(set) var previewText: String = ""
    public internal(set) var previewLocation: Int?
    public var previewColor: NSColor = .clear
    public var previewFont: NSFont = .systemFont(ofSize: 14)
    public var previewParagraphStyle: NSParagraphStyle?

    public override var needsPanelToBecomeKey: Bool {
        isEditable
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func mouseDown(with event: NSEvent) {
        if isEditable {
            onRequestFocus?()
            if !previewText.isEmpty, !hasMarkedText() {
                let point = convert(event.locationInWindow, from: nil)
                let index = characterIndexForInsertion(at: point)
                let length = (string as NSString).length
                let clamped = min(max(index, 0), length)
                setSelectedRange(NSRange(location: clamped, length: 0))
                return
            }
            super.mouseDown(with: event)
            return
        }
        if let onFollowAlongClick {
            onFollowAlongClick()
            return
        }
        super.mouseDown(with: event)
    }

    public override func characterIndexForInsertion(at point: NSPoint) -> Int {
        guard !previewText.isEmpty, !hasMarkedText() else {
            return super.characterIndexForInsertion(at: point)
        }
        let (attributed, _) = visualAttributedString()
        let width = max(1, bounds.width - 2 * textContainerInset.width)
        let (manager, container) = visualLayout(for: attributed, width: width)
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyphCount = manager.numberOfGlyphs
        let visualLength = visualTextStorage.length
        let visualInsertion: Int
        if glyphCount == 0 {
            visualInsertion = 0
        } else {
            let glyphIndex = manager.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: nil)
            if glyphIndex >= glyphCount {
                visualInsertion = visualLength
            } else {
                let charIndex = manager.characterIndexForGlyph(at: glyphIndex)
                let glyphRect = manager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
                visualInsertion = charIndex + (local.x > glyphRect.midX ? 1 : 0)
            }
        }
        return draftOffset(forVisual: min(max(visualInsertion, 0), visualLength))
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        isInsertingText = true
        super.insertText(string, replacementRange: replacementRange)
        isInsertingText = false
    }

    public override func unmarkText() {
        super.unmarkText()
        if !isInsertingText {
            onCompositionEnd?()
        }
    }

    public override func paste(_ sender: Any?) {
        if let onPasteAction, isEditable {
            onPasteAction()
            return
        }
        super.paste(sender)
    }

    @objc func undo(_ sender: Any?) {
        onUndoAction?()
    }

    @objc func redo(_ sender: Any?) {
        onRedoAction?()
    }

    public override func draw(_ dirtyRect: NSRect) {
        if previewText.isEmpty || hasMarkedText() {
            super.draw(dirtyRect)
            return
        }
        drawVisualText(in: dirtyRect)
    }

    private let visualTextStorage = NSTextStorage()
    private let visualLayoutManager = NSLayoutManager()
    private let visualTextContainer = NSTextContainer(size: .zero)
    private var visualLayoutConfigured = false

    private func clampedPreviewLocation() -> Int {
        let length = (string as NSString).length
        return min(max(previewLocation ?? length, 0), length)
    }

    private func visualOffset(forDraft offset: Int) -> Int {
        let draftLength = (string as NSString).length
        let clamped = min(max(offset, 0), draftLength)
        let insertion = clampedPreviewLocation()
        let previewLength = (previewText as NSString).length
        if clamped <= insertion { return clamped }
        return clamped + previewLength
    }

    private func draftOffset(forVisual offset: Int) -> Int {
        let draftLength = (string as NSString).length
        let insertion = clampedPreviewLocation()
        let previewLength = (previewText as NSString).length
        if offset <= insertion { return min(max(offset, 0), insertion) }
        if offset < insertion + previewLength { return insertion }
        return min(offset - previewLength, draftLength)
    }

    private func visualAttributedString() -> (NSAttributedString, Int) {
        let draft = string as NSString
        let location = clampedPreviewLocation()
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: previewFont,
            .paragraphStyle: previewParagraphStyle ?? NSParagraphStyle.default,
        ]
        let draftAttributed: NSAttributedString
        if let storage = textStorage, storage.length == draft.length {
            draftAttributed = storage.attributedSubstring(from: NSRange(location: 0, length: draft.length))
        } else {
            draftAttributed = NSAttributedString(string: string, attributes: baseAttributes)
        }
        let result = NSMutableAttributedString(attributedString: draftAttributed)
        var previewAttributes: [NSAttributedString.Key: Any] = [
            .font: previewFont,
            .foregroundColor: previewColor,
        ]
        if let previewParagraphStyle {
            previewAttributes[.paragraphStyle] = previewParagraphStyle
        }
        result.insert(NSAttributedString(string: previewText, attributes: previewAttributes), at: location)
        return (result, location)
    }

    private func visualLayout(for attributed: NSAttributedString, width: CGFloat) -> (NSLayoutManager, NSTextContainer) {
        if !visualLayoutConfigured {
            visualTextContainer.lineFragmentPadding = 0
            visualTextContainer.widthTracksTextView = false
            visualTextContainer.heightTracksTextView = false
            visualLayoutManager.addTextContainer(visualTextContainer)
            visualTextStorage.addLayoutManager(visualLayoutManager)
            visualLayoutConfigured = true
        }
        visualTextContainer.size = NSSize(width: max(1, width), height: CGFloat.greatestFiniteMagnitude)
        visualTextStorage.setAttributedString(attributed)
        visualLayoutManager.ensureLayout(for: visualTextContainer)
        return (visualLayoutManager, visualTextContainer)
    }

    func visualContentHeight(forWidth width: CGFloat) -> CGFloat? {
        guard !previewText.isEmpty, !hasMarkedText() else { return nil }
        let (attributed, _) = visualAttributedString()
        let (manager, container) = visualLayout(for: attributed, width: max(1, width - 2 * textContainerInset.width))
        return manager.usedRect(for: container).maxY + 2 * textContainerInset.height
    }

    private func drawVisualText(in dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        let (attributed, _) = visualAttributedString()
        let width = max(1, bounds.width - 2 * textContainerInset.width)
        let (manager, container) = visualLayout(for: attributed, width: width)
        let origin = textContainerOrigin
        context.saveGraphicsState()
        NSBezierPath(rect: dirtyRect).addClip()
        let selection = selectedRange()
        if selection.length > 0 {
            let visualStart = visualOffset(forDraft: selection.location)
            let visualEnd = visualOffset(forDraft: selection.location + selection.length)
            if visualEnd > visualStart {
                let charRange = NSRange(location: visualStart, length: visualEnd - visualStart)
                let glyphRange = manager.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
                if let background = selectedTextAttributes[.backgroundColor] as? NSColor {
                    background.setFill()
                } else {
                    NSColor.selectedTextBackgroundColor.setFill()
                }
                manager.enumerateEnclosingRects(forGlyphRange: glyphRange, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                    NSRect(x: rect.minX + origin.x, y: rect.minY + origin.y, width: rect.width, height: rect.height).fill()
                }
            }
        }
        let glyphRange = manager.glyphRange(for: container)
        manager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
        if selection.length == 0, window?.firstResponder === self, window?.isKeyWindow == true {
            let visualCaret = visualOffset(forDraft: selection.location)
            let caret = caretRect(forVisualOffset: visualCaret, in: manager, container: container, origin: origin)
            insertionPointColor.setFill()
            NSRect(x: caret.minX, y: caret.minY, width: 1, height: max(14, caret.height)).fill()
        }
        context.restoreGraphicsState()
    }

    private func caretRect(forVisualOffset offset: Int, in manager: NSLayoutManager, container: NSTextContainer, origin: NSPoint) -> NSRect {
        let length = visualTextStorage.length
        let clamped = min(max(offset, 0), length)
        let lineY: CGFloat
        let x: CGFloat
        if length == 0 {
            lineY = manager.extraLineFragmentRect.minY
            x = manager.extraLineFragmentRect.minX
        } else if clamped < length {
            let glyphIndex = manager.glyphIndexForCharacter(at: clamped)
            var effective = NSRange()
            let lineRect = manager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effective)
            let glyphRect = manager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
            lineY = lineRect.minY
            x = glyphRect.minX
        } else {
            let lastGlyph = max(0, manager.numberOfGlyphs - 1)
            var effective = NSRange()
            let lineRect = manager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: &effective)
            let glyphRect = manager.boundingRect(forGlyphRange: NSRange(location: lastGlyph, length: 1), in: container)
            lineY = lineRect.minY
            x = glyphRect.maxX
        }
        return NSRect(x: origin.x + x, y: origin.y + lineY, width: 1, height: 18)
    }
}

@MainActor
public final class CapsuleEditorScrollView: NSScrollView {
    public var onUserScroll: (() -> Void)?

    public override var needsPanelToBecomeKey: Bool {
        false
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func scrollWheel(with event: NSEvent) {
        onUserScroll?()
        super.scrollWheel(with: event)
    }
}
