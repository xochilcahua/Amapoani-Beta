import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

private let longestMessages = [
    "The microphone shortcut is unavailable. Check Setup Help or use the global shortcut.",
    "Allow Amapoani in Privacy & Security to read selected text.",
    "Couldn’t confirm insertion. The transcript is still here.",
    "There’s no text to read after applying your skip list.",
    "Whisper is unavailable. Your recording is still here.",
    "Couldn’t finish dictation. Press Finish to try again.",
    "Time limit reached. Finish to keep the transcript.",
    "Transcription failed after retrying.",
]

private func withMessage(_ state: CapsuleViewState, _ message: String) -> CapsuleViewState {
    CapsuleViewState(
        state: state.state,
        phase: state.phase,
        expandedTextMode: state.expandedTextMode,
        isVisible: state.isVisible,
        elapsedMilliseconds: state.elapsedMilliseconds,
        totalMilliseconds: state.totalMilliseconds,
        text: state.text,
        spokenWordRange: state.spokenWordRange,
        cursor: state.cursor,
        selection: state.selection,
        message: message,
        enabledControls: state.enabledControls,
        canUndo: state.canUndo,
        canRedo: state.canRedo,
        destinationLabel: state.destinationLabel
    )
}

private func baseStates() -> [CapsuleViewState] {
    [
        CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker]),
        CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 3_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse]),
        CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 3_000, totalMilliseconds: 20_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek]),
        CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]),
        CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]),
    ]
}

private func measuredHeight(_ text: String, width: CGFloat, fontSize: CGFloat) -> CGFloat {
    guard !text.isEmpty else { return 0 }
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize)]
    let rect = (text as NSString).boundingRect(
        with: NSSize(width: max(1, width), height: CGFloat.greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: attributes
    )
    return ceil(rect.height)
}

@Test func longestAppMessagesAreReadableInFullUpToThreeLines() throws {
    for message in longestMessages {
        for base in baseStates() {
            let state = withMessage(base, message)
            let layout = try #require(CapsuleLayout.messageLayout(for: state), "no message layout for \(base.state)")
            let baseWidth = CapsuleLayout.width(for: base)
            #expect(layout.text == message)
            #expect(layout.cardWidth >= baseWidth)
            #expect(layout.cardWidth <= 360)
            #expect(layout.lineCount >= 1)
            #expect(layout.lineCount <= 3)
            #expect(layout.labelWidth > 0)
            #expect(layout.blockHeight >= layout.textHeight)
            let needed = measuredHeight(message, width: layout.textWidth, fontSize: layout.fontSize)
            #expect(needed <= layout.textHeight + 1, "message clipped for \(base.state): \(message)")
            let size = CapsuleLayout.size(for: state)
            #expect(abs(size.width - layout.cardWidth) < 0.001)
            if base.state == .idle || base.state == .compactDictation || base.state == .compactPlayback {
                #expect(abs(size.height - (CapsuleMetrics.compactHeight + layout.blockHeight + CapsuleMetrics.dividerHeight)) < 0.001)
            } else if base.state == .expandedText {
                #expect(abs(size.height - (2 + CapsuleLayout.expandedTextHeight(for: state) + layout.blockHeight + 1 + CapsuleMetrics.rowHeight)) < 0.001)
            } else {
                #expect(abs(size.height - (2 + CapsuleMetrics.dictationTextMinHeight + layout.blockHeight + 1 + CapsuleMetrics.rowHeight)) < 0.001)
            }
        }
    }
}

@MainActor
@Test func messageCardWidensUpTo360BalancedAndStaysOnScreen() throws {
    AppKitTestHost.prepare()
    let screen = Fixtures.screen(width: 1440, height: 900)
    let usable = CapsulePlacement.usableRect(for: screen)
    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    let compact = CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, enabledControls: [.playPause, .stop, .cancel, .expandCollapse])
    let short = withMessage(idle, "Select text or type a draft.")
    let longIdle = withMessage(idle, longestMessages[0])
    let longCompact = withMessage(compact, longestMessages[0])
    let shortLayout = try #require(CapsuleLayout.messageLayout(for: short))
    let idleLayout = try #require(CapsuleLayout.messageLayout(for: longIdle))
    let compactLayout = try #require(CapsuleLayout.messageLayout(for: longCompact))
    #expect(shortLayout.cardWidth > CapsuleMetrics.idleWidth)
    #expect(shortLayout.cardWidth <= 360)
    #expect(shortLayout.lineCount == 1)
    #expect(idleLayout.cardWidth == 360)
    #expect(compactLayout.cardWidth == 360)
    #expect(compactLayout.lineCount <= 3)
    #expect(idleLayout.lineCount <= 3)

    let view = Fixtures.view()
    view.update(longCompact)
    let label = view.messageLabel
    #expect(label.stringValue == longestMessages[0])
    #expect(label.maximumNumberOfLines == 3)
    #expect(label.lineBreakMode == .byWordWrapping)
    #expect(label.cell?.wraps == true)
    #expect(label.cell?.truncatesLastVisibleLine == false)
    #expect(label.isHidden == false)
    #expect(abs(label.frame.width - compactLayout.labelWidth) < 1)
    #expect(label.frame.height >= compactLayout.textHeight - 1)
    #expect(abs(view.requiredSize(for: longCompact).width - compactLayout.cardWidth) < 0.001)

    let baseSize = CapsuleLayout.size(for: compact)
    let msgSize = CapsuleLayout.size(for: longCompact)
    let baseAnchor = CapsulePlacement.anchor(for: .bottomCenter, in: screen.visibleFrame, width: baseSize.width)
    let basePlacement = try #require(CapsulePlacement.place(anchor: baseAnchor, position: .bottomCenter, size: baseSize, screens: [screen]))
    let msgPlacement = try #require(CapsulePlacement.place(anchor: baseAnchor, position: .bottomCenter, size: msgSize, anchorWidth: baseSize.width, screens: [screen]))
    #expect(abs(msgPlacement.visibleFrame.midX - basePlacement.visibleFrame.midX) < 0.001)
    #expect(abs(msgPlacement.visibleFrame.minY - basePlacement.visibleFrame.minY) < 0.001)
    #expect(msgPlacement.visibleFrame.height > basePlacement.visibleFrame.height)
    #expect(msgPlacement.visibleFrame.width <= 360)

    for position in CapsulePosition.allCases {
        for base in [idle, compact, baseStates()[2], baseStates()[3]] {
            let state = withMessage(base, longestMessages[0])
            let baseW = CapsuleLayout.width(for: base)
            let size = CapsuleLayout.size(for: state)
            let anchor = CapsulePlacement.anchor(for: position, in: screen.visibleFrame, width: baseW)
            let placement = try #require(CapsulePlacement.place(anchor: anchor, position: position, size: size, anchorWidth: baseW, screens: [screen]))
            #expect(placement.visibleFrame.minX >= usable.minX - 0.001)
            #expect(placement.visibleFrame.maxX <= usable.maxX + 0.001)
            #expect(placement.visibleFrame.minY >= usable.minY - 0.001)
            #expect(placement.visibleFrame.maxY <= usable.maxY + 0.001)
            #expect(placement.visibleFrame.width <= 360)
        }
    }
}

@MainActor
@Test func expandedTextAreaGrowsFrom72To108ThenScrolls() {
    AppKitTestHost.prepare()
    let short = CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: "One line", enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])
    #expect(CapsuleLayout.expandedTextHeight(for: short) == 72)
    #expect(abs(CapsuleLayout.size(for: short).height - (2 + 72 + 1 + 36)) < 0.001)

    let threeLines = "First line of text\nSecond line of text\nThird line of text"
    let three = CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: threeLines, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])
    let threeHeight = CapsuleLayout.expandedTextHeight(for: three)
    #expect(threeHeight > 72)
    #expect(threeHeight < 108)
    #expect(abs(CapsuleLayout.size(for: three).height - (2 + threeHeight + 1 + 36)) < 0.001)

    let manyLines = (0..<12).map { "Line \($0) of the draft" }.joined(separator: "\n")
    let long = CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: manyLines, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])
    #expect(CapsuleLayout.expandedTextHeight(for: long) == 108)
    #expect(abs(CapsuleLayout.size(for: long).height - (2 + 108 + 1 + 36)) < 0.001)

    let follow = CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .followAlong, isVisible: true, text: manyLines, enabledControls: [.playPause, .stop, .expandCollapse])
    #expect(CapsuleLayout.expandedTextHeight(for: follow) == 108)

    let view = Fixtures.view()
    view.update(long)
    #expect(view.frame(for: .textEditor)?.height == 108)
    #expect(view.editor.frame.height > view.editorScrollView.frame.height)
    #expect(view.editorScrollView.hasVerticalScroller)
    view.update(short)
    #expect(view.frame(for: .textEditor)?.height == 72)
}

@MainActor
@Test func followAlongScrollKeepsInsetsAndWholeLines() throws {
    AppKitTestHost.prepare()
    let view = Fixtures.view()
    let lines = (0..<40).map { "Line \($0) has several words for scrolling." }.joined(separator: "\n")
    let firstWord = TextRange(location: 0, length: 4)
    let middleOffset = (lines as NSString).range(of: "Line 20").location
    let middleWord = TextRange(location: middleOffset, length: 8)
    let lastOffset = (lines as NSString).range(of: "Line 39").location
    let lastWord = TextRange(location: lastOffset, length: 8)

    func state(_ spoken: TextRange, _ elapsed: UInt64) -> CapsuleViewState {
        CapsuleViewState(
            state: .expandedText,
            phase: .playing,
            expandedTextMode: .followAlong,
            isVisible: true,
            elapsedMilliseconds: elapsed,
            totalMilliseconds: 100_000,
            text: lines,
            spokenWordRange: spoken,
            enabledControls: [.playPause, .stop, .expandCollapse, .seek]
        )
    }

    view.update(state(middleWord, 1_000))
    #expect(view.editor.string == lines)
    guard view.editor.string == lines else { return }
    let scroll = view.editorScrollView
    let editor = view.editor
    let layoutManager = try #require(editor.layoutManager)
    let origin = editor.textContainerOrigin

    func lineRect(at offset: Int) -> NSRect {
        let glyph = layoutManager.glyphIndexForCharacter(at: offset)
        var rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        rect.origin.x += origin.x
        rect.origin.y += origin.y
        return rect
    }

    let middleRect = lineRect(at: middleOffset)
    let visibleMiddle = scroll.documentVisibleRect
    #expect(middleRect.minY >= visibleMiddle.minY + 10 - 0.5)
    #expect(middleRect.maxY <= visibleMiddle.maxY - 10 + 0.5)
    #expect(scroll.documentVisibleRect.height > 0)

    view.update(state(lastWord, 1_500))
    let lastRect = lineRect(at: lastOffset)
    let visibleLast = scroll.documentVisibleRect
    #expect(lastRect.minY >= visibleLast.minY - 0.5)
    #expect(lastRect.maxY <= visibleLast.maxY - 10 + 0.5)
    #expect(lastRect.minY >= visibleLast.minY && lastRect.maxY <= visibleLast.maxY)

    view.update(state(firstWord, 2_000))
    let firstRect = lineRect(at: 0)
    let visibleFirst = scroll.documentVisibleRect
    #expect(abs(visibleFirst.minY) < 0.5)
    #expect(firstRect.minY >= 10 - 0.5)
    #expect(firstRect.maxY <= visibleFirst.maxY + 0.5)
    #expect(firstRect.minY >= visibleFirst.minY && firstRect.maxY <= visibleFirst.maxY)
}
