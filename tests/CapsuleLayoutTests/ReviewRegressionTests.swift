import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

@MainActor
@Test func lateStoreEchoDoesNotEraseNewerTyping() {
    AppKitTestHost.prepare()
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    func state(_ text: String, cursor: Int) -> CapsuleViewState {
        CapsuleViewState(
            state: .expandedText,
            phase: .idle,
            expandedTextMode: .draft,
            isVisible: true,
            text: text,
            cursor: cursor,
            selection: TextRange(location: cursor, length: 0),
            enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
        )
    }
    view.update(state("", cursor: 0))
    let editor = view.editor
    editor.string = "a"
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    editor.string = "ab"
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    let changed = log.actions.compactMap { action -> String? in
        if case .changeDraft(let text, _) = action { return text }
        return nil
    }
    #expect(changed == ["a", "ab"])

    log.reset()
    view.update(state("a", cursor: 1))
    #expect(editor.string == "ab")
    #expect(editor.selectedRange() == NSRange(location: 2, length: 0))
    #expect(log.actions.isEmpty)

    view.update(state("ab", cursor: 2))
    #expect(editor.string == "ab")
    #expect(editor.selectedRange() == NSRange(location: 2, length: 0))

    view.update(state("ab X", cursor: 4))
    #expect(editor.string == "ab X")
    #expect(editor.selectedRange() == NSRange(location: 4, length: 0))
    #expect(log.actions.isEmpty)
}

@MainActor
@Test func storeSegmentsBetweenKeystrokesWinOverOlderEchoes() {
    AppKitTestHost.prepare()
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    func state(_ text: String, cursor: Int) -> CapsuleViewState {
        CapsuleViewState(
            state: .expandedText,
            phase: .idle,
            expandedTextMode: .draft,
            isVisible: true,
            text: text,
            cursor: cursor,
            selection: TextRange(location: cursor, length: 0),
            enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
        )
    }
    view.update(state("", cursor: 0))
    let editor = view.editor
    editor.string = "a"
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    view.update(state("a", cursor: 1))
    #expect(editor.string == "a")
    editor.string = "ab"
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    view.update(state("ab", cursor: 2))
    #expect(editor.string == "ab")
    view.update(state("ab X", cursor: 4))
    #expect(editor.string == "ab X")
    editor.string = "ab Xc"
    editor.setSelectedRange(NSRange(location: 5, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    view.update(state("ab X", cursor: 4))
    #expect(editor.string == "ab Xc")
    #expect(editor.selectedRange() == NSRange(location: 5, length: 0))
    view.update(state("ab Xc", cursor: 5))
    #expect(editor.string == "ab Xc")
}

@MainActor
@Test func lateEchoAndCompositionKeepMarkedText() {
    AppKitTestHost.prepare()
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    func state(_ text: String, cursor: Int) -> CapsuleViewState {
        CapsuleViewState(
            state: .expandedText,
            phase: .idle,
            expandedTextMode: .draft,
            isVisible: true,
            text: text,
            cursor: cursor,
            selection: TextRange(location: cursor, length: 0),
            enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
        )
    }
    view.update(state("", cursor: 0))
    let editor = view.editor
    editor.string = "a"
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 1, length: 0))
    #expect(editor.hasMarkedText())
    let composing = editor.string
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    view.update(state("a", cursor: 1))
    #expect(editor.hasMarkedText())
    #expect(editor.string == composing)
    view.update(state(composing, cursor: composing.utf16.count))
    #expect(editor.hasMarkedText())
    #expect(editor.string == composing)
    editor.unmarkText()
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    view.update(state(editor.string, cursor: editor.string.utf16.count))
    #expect(editor.string == composing)
}

@MainActor
@Test func previewInMiddleMovesFollowingTextInDrawingAndMapsClicks() throws {
    AppKitTestHost.prepare()
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let state = CapsuleViewState(
        state: .expandedDictation,
        phase: .recording,
        isVisible: true,
        text: "AB CD",
        cursor: 5,
        enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor],
        previewText: "XY ",
        previewLocation: 3
    )
    view.update(state)
    let editor = view.editor
    #expect(editor.string == "AB CD")
    #expect(editor.previewText == "XY ")

    let layoutManager = NSLayoutManager()
    let storage = NSTextStorage(string: "AB XY CD", attributes: [.font: CapsuleTextStyle.bodyFont(), .paragraphStyle: CapsuleTextStyle.bodyParagraphStyle()])
    let container = NSTextContainer(size: NSSize(width: max(1, editor.bounds.width - 2 * editor.textContainerInset.width), height: CGFloat.greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    layoutManager.addTextContainer(container)
    storage.addLayoutManager(layoutManager)
    layoutManager.ensureLayout(for: container)
    let origin = editor.textContainerOrigin
    let cGlyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: 6, length: 1), actualCharacterRange: nil)
    let cRect = layoutManager.boundingRect(forGlyphRange: cGlyphRange, in: container)
    let dGlyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: 7, length: 1), actualCharacterRange: nil)
    let dRect = layoutManager.boundingRect(forGlyphRange: dGlyphRange, in: container)
    let cPoint = NSPoint(x: origin.x + cRect.minX + 1, y: origin.y + cRect.midY)
    #expect(editor.characterIndexForInsertion(at: cPoint) == 3)
    let afterDPoint = NSPoint(x: origin.x + dRect.maxX + 2, y: origin.y + dRect.midY)
    #expect(editor.characterIndexForInsertion(at: afterDPoint) == 5)
    let previewPoint = NSPoint(x: origin.x + (cRect.minX - 1), y: origin.y + cRect.midY)
    #expect(editor.characterIndexForInsertion(at: previewPoint) == 3)

    log.reset()
    editor.string = "AB CDX"
    editor.setSelectedRange(NSRange(location: 6, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    #expect(log.actions == [.changeDraft(text: "AB CDX", selection: TextRange(location: 6, length: 0))])
    #expect(editor.string == "AB CDX")
    #expect(editor.previewText == "XY ")

    view.update(state)
    let rep = try #require(CapsuleSnapshot.render(state: state, appearance: CapsuleAppearance(isDark: false), scale: 2))
    let viewSize = view.requiredSize(for: state)
    let scale: CGFloat = 2
    let shadow = CapsuleMetrics.shadowInset
    let textOriginX = CapsuleMetrics.borderWidth + CapsuleLayout.horizontalInset(for: state) + origin.x
    let textOriginY = CapsuleMetrics.borderWidth + origin.y
    func hasInk(in rect: CGRect) -> Bool {
        let x0 = Int(((shadow + textOriginX + rect.minX) * scale).rounded(.down))
        let x1 = Int(((shadow + textOriginX + rect.maxX) * scale).rounded(.up))
        let y0 = Int(((shadow + textOriginY + rect.minY) * scale).rounded(.down))
        let y1 = Int(((shadow + textOriginY + rect.maxY) * scale).rounded(.up))
        for y in max(0, y0)...max(0, y1) {
            for x in max(0, x0)...max(0, x1) {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   color.alphaComponent > 0.5,
                   color.redComponent < 0.72,
                   color.greenComponent < 0.72,
                   color.blueComponent < 0.72 {
                    return true
                }
            }
        }
        return false
    }
    #expect(viewSize.width == 360)
    #expect(hasInk(in: cRect.insetBy(dx: -1, dy: -1)), "the following word must move right of the preview")
    #expect(hasInk(in: dRect.insetBy(dx: -1, dy: -1)), "the following word must move right of the preview")
}

@MainActor
@Test func scrubberFreeBottomEdgeAndButtonsWinHitTesting() {
    AppKitTestHost.prepare()
    let states: [CapsuleViewState] = [
        CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker]),
        CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 1_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse]),
        CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 2_000, totalMilliseconds: 10_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek]),
        CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .followAlong, isVisible: true, elapsedMilliseconds: 2_000, totalMilliseconds: 10_000, text: "Reading words", spokenWordRange: TextRange(location: 0, length: 7), enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear]),
        CapsuleViewState(state: .expandedText, phase: .paused, expandedTextMode: .draft, isVisible: true, elapsedMilliseconds: 2_000, totalMilliseconds: 10_000, text: "Notes", cursor: 5, enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor]),
    ]
    for state in states {
        let view = Fixtures.view()
        view.update(state)
        view.layoutSubtreeIfNeeded()
        for button in view.buttons.values where !button.isHidden {
            let frame = button.frame
            let xs: [CGFloat] = [frame.minX + 1, frame.midX, frame.maxX - 1]
            let ys: [CGFloat] = [frame.minY + 1, frame.midY, frame.maxY - 1]
            for x in xs {
                for y in ys {
                    let hit = view.hitTest(view.convert(NSPoint(x: x, y: y), to: nil))
                    #expect(hit === button || hit?.isDescendant(of: button) == true, "button \(String(describing: button.control)) missed at \(x),\(y) in \(state.state)")
                }
            }
        }
        if !view.scrubber.isHidden {
            let point = NSPoint(x: view.scrubber.frame.midX, y: view.bounds.height - 2)
            #expect(view.hitTest(view.convert(point, to: nil)) === view.scrubber, "scrubber keeps the free bottom edge in \(state.state)")
        }
    }
}

@MainActor
@Test func placementReturnsToOldXAfterCollapseAtEdges() throws {
    let screen = Fixtures.screen(width: 1200, height: 800)
    let base = CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, enabledControls: [.playPause, .stop, .cancel, .expandCollapse])
    let withMessage = CapsuleViewState(state: .compactDictation, phase: .failed, isVisible: true, message: "The microphone shortcut is unavailable. Check Setup Help or use the global shortcut.", enabledControls: [.expandCollapse, .retry, .discard])
    let baseSize = CapsuleLayout.size(for: base)
    let messageSize = CapsuleLayout.size(for: withMessage)
    for position in CapsulePosition.allCases {
        let anchor = CapsulePlacement.anchor(for: position, in: screen.visibleFrame, width: baseSize.width)
        let first = try #require(CapsulePlacement.place(anchor: anchor, position: position, size: baseSize, screens: [screen]))
        let expanded = try #require(CapsulePlacement.place(anchor: anchor, position: position, size: messageSize, anchorWidth: baseSize.width, screens: [screen]))
        let collapsed = try #require(CapsulePlacement.place(anchor: anchor, position: position, size: baseSize, anchorWidth: baseSize.width, screens: [screen]))
        #expect(expanded.visibleFrame.width == messageSize.width)
        #expect(abs(collapsed.visibleFrame.minX - first.visibleFrame.minX) < 0.001, "collapsed x at \(position)")
        #expect(abs(collapsed.visibleFrame.minY - first.visibleFrame.minY) < 0.001, "collapsed y at \(position)")

        let controller = CapsulePlacementController(position: position, screensProvider: { [screen] }, mouseLocationProvider: { nil }, mainScreenIndexProvider: { 0 })
        let open = try #require(controller.place(size: messageSize, anchorWidth: baseSize.width))
        let close = try #require(controller.place(size: baseSize))
        #expect(open.visibleFrame.width == messageSize.width)
        #expect(abs(close.visibleFrame.minX - first.visibleFrame.minX) < 0.001, "controller collapse x at \(position)")
    }
    let edgeController = CapsulePlacementController(position: .bottomRight, screensProvider: { [screen] }, mouseLocationProvider: { nil }, mainScreenIndexProvider: { 0 })
    let edgeFirst = try #require(edgeController.place(size: baseSize))
    let edgeOpen = try #require(edgeController.place(size: messageSize))
    let edgeClose = try #require(edgeController.place(size: baseSize))
    #expect(edgeOpen.visibleFrame.width == messageSize.width)
    #expect(abs(edgeClose.visibleFrame.minX - edgeFirst.visibleFrame.minX) < 0.001, "placed x returns after collapse at edge")
    #expect(edgeClose.visibleFrame.midX == edgeFirst.visibleFrame.midX || edgeClose.visibleFrame.minX >= CapsulePlacement.usableRect(for: screen).minX)
    let usable = CapsulePlacement.usableRect(for: screen)
    for edgeX in [usable.minX, usable.maxX - baseSize.width] {
        let anchor = CGPoint(x: edgeX, y: usable.minY + 10)
        let first = try #require(CapsulePlacement.place(anchor: anchor, position: .bottomLeft, size: baseSize, screens: [screen]))
        _ = try #require(CapsulePlacement.place(anchor: anchor, position: .bottomLeft, size: messageSize, anchorWidth: baseSize.width, screens: [screen]))
        let collapsed = try #require(CapsulePlacement.place(anchor: anchor, position: .bottomLeft, size: baseSize, anchorWidth: baseSize.width, screens: [screen]))
        #expect(abs(collapsed.visibleFrame.minX - first.visibleFrame.minX) < 0.001)
    }
}

@MainActor
@Test func buttonRedrawIsRequestedWhenDrawingChanges() {
    AppKitTestHost.prepare()
    let palette = CapsulePalette.palette(for: CapsuleAppearance(isDark: false))
    let button = CapsuleButton(control: .playPause, kind: .play, palette: palette)
    button.frame = NSRect(x: 0, y: 0, width: CapsuleMetrics.iconButtonSize, height: CapsuleMetrics.iconButtonSize)
    button.configure(control: .playPause, kind: .play, palette: palette, label: "Play", help: "Play", enabled: true)

    func renderedPixels() -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(CapsuleMetrics.iconButtonSize * 2),
            pixelsHigh: Int(CapsuleMetrics.iconButtonSize * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: CapsuleMetrics.iconButtonSize, height: CapsuleMetrics.iconButtonSize)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        button.displayIgnoringOpacity(button.bounds, in: context)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    let primaryPixels = renderedPixels()
    let afterConfigure = button.invalidationCount
    button.tone = .muted
    #expect(button.invalidationCount == afterConfigure + 1)
    let mutedPixels = renderedPixels()
    #expect(primaryPixels != nil && mutedPixels != nil && primaryPixels != mutedPixels)

    let afterTone = button.invalidationCount
    button.palette = CapsulePalette.palette(for: CapsuleAppearance(isDark: true))
    #expect(button.invalidationCount == afterTone + 1)
    let darkPixels = renderedPixels()
    #expect(darkPixels != nil && darkPixels != mutedPixels)

    let afterPalette = button.invalidationCount
    button.configure(control: .stop, kind: .stop, palette: palette, label: "Stop", help: "Stop", enabled: false)
    #expect(button.invalidationCount > afterPalette)
    let stopPixels = renderedPixels()
    #expect(stopPixels != nil && stopPixels != darkPixels)
}
