import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

private final class StorageEditCounter: NSObject {
    private(set) var edits = 0

    @objc func note(_ notification: Notification) {
        edits += 1
    }
}

@MainActor
private func visibleControls(in view: CapsuleView) -> [CapsuleControl] {
    let order: [CapsuleControl] = [.microphone, .paste, .speaker, .playPause, .stop, .expandCollapse, .copy, .clear, .retry, .discard]
    return order.filter { control in
        guard let button = view.buttons[control] else { return false }
        return !button.isHidden
    }
}

private func expectedAction(for control: CapsuleControl, state: CapsuleViewState) -> CapsuleAction? {
    switch control {
    case .microphone: return .startDictation
    case .paste: return .pasteDraft
    case .speaker: return .readAloud
    case .playPause:
        switch state.state {
        case .compactDictation, .expandedDictation:
            return .toggleDictationPause
        case .expandedText:
            return state.phase == .idle ? .readAloud : .togglePlayback
        case .compactPlayback:
            return .togglePlayback
        case .idle:
            return nil
        }
    case .stop:
        if state.state == .compactDictation || state.state == .expandedDictation { return .finishDictation }
        return .stopPlayback
    case .expandCollapse:
        if state.state == .expandedText || state.state == .expandedDictation { return .collapse }
        return .expand
    case .copy: return .copyDraft
    case .clear: return .clearDraft
    case .retry: return .retryDictation
    case .discard: return .discardDictation
    case .textEditor, .seek, .cancel: return nil
    }
}

@MainActor
@Test func updateIsIdempotentAndChangesOnlyWhatDiffers() {
    let view = Fixtures.view()
    let state = CapsuleViewState(
        state: .expandedText,
        phase: .paused,
        expandedTextMode: .draft,
        isVisible: true,
        elapsedMilliseconds: 4_000,
        totalMilliseconds: 20_000,
        text: "Hello draft world",
        cursor: 5,
        enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor]
    )
    view.update(state)
    let editor = view.editor
    #expect(editor.string == "Hello draft world")
    #expect(editor.selectedRange() == NSRange(location: 5, length: 0))

    let observer = StorageEditCounter()
    NotificationCenter.default.addObserver(observer, selector: #selector(StorageEditCounter.note(_:)), name: NSTextStorage.didProcessEditingNotification, object: editor.textStorage)
    defer { NotificationCenter.default.removeObserver(observer) }

    let selectionBefore = editor.selectedRange()
    let scrollBefore = view.editorScrollView.contentView.bounds.origin
    var sizeCallbacks = 0
    view.onSizeChange = { _ in sizeCallbacks += 1 }
    for _ in 0..<50 {
        view.update(state)
    }
    #expect(observer.edits == 0)
    #expect(editor.selectedRange() == selectionBefore)
    #expect(view.editorScrollView.contentView.bounds.origin == scrollBefore)
    #expect(sizeCallbacks == 0)

    let elapsedOnly = CapsuleViewState(
        state: .expandedText,
        phase: .paused,
        expandedTextMode: .draft,
        isVisible: true,
        elapsedMilliseconds: 4_500,
        totalMilliseconds: 20_000,
        text: "Hello draft world",
        cursor: 5,
        enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor]
    )
    view.update(elapsedOnly)
    #expect(observer.edits == 0)
    #expect(editor.string == "Hello draft world")
    #expect(editor.selectedRange() == selectionBefore)

    view.update(CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker]))
    #expect(sizeCallbacks == 1)
}

@MainActor
@Test func everyVisibleControlEmitsItsAction() {
    let states: [CapsuleViewState] = [
        CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker]),
        CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 3_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse]),
        CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 3_000, text: "Hello", cursor: 5, enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]),
        CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 4_000, totalMilliseconds: 20_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek]),
        CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .followAlong, isVisible: true, elapsedMilliseconds: 4_000, totalMilliseconds: 20_000, text: "Hello world", spokenWordRange: TextRange(location: 0, length: 5), enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear]),
        CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: "Hello world", cursor: 11, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]),
        CapsuleViewState(state: .compactDictation, phase: .failed, isVisible: true, message: "Failed", enabledControls: [.expandCollapse, .retry, .discard]),
        CapsuleViewState(state: .expandedDictation, phase: .failed, isVisible: true, text: "Hello", cursor: 5, message: "Failed", enabledControls: [.expandCollapse, .retry, .discard, .textEditor]),
    ]
    for state in states {
        let view = Fixtures.view()
        let log = ActionLog()
        view.onAction = log.record
        view.update(state)
        let controls = visibleControls(in: view)
        #expect(!controls.isEmpty)
        for control in controls {
            guard let button = view.buttons[control] else { continue }
            guard button.isEnabled else { continue }
            log.reset()
            button.performPress()
            #expect(log.actions == [expectedAction(for: control, state: state)])
        }
    }
}

@MainActor
@Test func inactiveControlsDoNotEmitActions() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let loading = CapsuleViewState(
        state: .compactPlayback,
        phase: .loading,
        isVisible: true,
        text: "Loading",
        enabledControls: [.expandCollapse, .stop]
    )
    view.update(loading)
    guard let playPause = view.buttons[.playPause] else {
        #expect(Bool(false), "missing play button")
        return
    }
    #expect(!playPause.isHidden)
    #expect(!playPause.isEnabled)
    playPause.performPress()
    #expect(log.actions.isEmpty)
    #expect(playPause.accessibilityPerformPress() == false)

    let failedOnce = CapsuleViewState(
        state: .compactDictation,
        phase: .failed,
        isVisible: true,
        message: "Not kept",
        enabledControls: [.expandCollapse, .discard]
    )
    view.update(failedOnce)
    guard let retry = view.buttons[.retry] else {
        #expect(Bool(false), "missing retry button")
        return
    }
    #expect(!retry.isEnabled)
    retry.performPress()
    #expect(log.actions.isEmpty)
    guard let discard = view.buttons[.discard] else { return }
    #expect(discard.isEnabled)
    discard.performPress()
    #expect(log.actions == [.discardDictation])
}

@MainActor
@Test func phaseLabelsAndMessageLineAreQuietAndVisible() {
    let view = Fixtures.view()
    let loading = CapsuleViewState(state: .compactPlayback, phase: .loading, isVisible: true, text: "Read me", enabledControls: [.expandCollapse, .stop])
    view.update(loading)
    #expect(view.timerLabel.stringValue == "Loading…")
    #expect(view.timerLabel.textColor == view.palette.mutedForeground.nsColor)
    #expect(!view.timerLabel.isHidden)

    let finishing = CapsuleViewState(state: .compactDictation, phase: .finishing, isVisible: true, elapsedMilliseconds: 12_000, enabledControls: [.stop, .cancel, .expandCollapse])
    view.update(finishing)
    #expect(view.timerLabel.stringValue == "Finishing…")
    #expect(view.timerLabel.textColor == view.palette.mutedForeground.nsColor)

    let delivering = CapsuleViewState(state: .compactDictation, phase: .delivering, isVisible: true, elapsedMilliseconds: 12_000, enabledControls: [.stop, .cancel, .expandCollapse], destinationLabel: "Into Draft")
    view.update(delivering)
    #expect(view.timerLabel.stringValue == "Delivering…")
    #expect(view.buttons[.stop]?.accessibilityHelp()?.contains("Into Draft") == true)

    let failed = CapsuleViewState(state: .compactDictation, phase: .failed, isVisible: true, message: "Transcription failed after retrying.", enabledControls: [.expandCollapse, .retry, .discard])
    view.update(failed)
    #expect(!view.messageLabel.isHidden)
    #expect(view.messageLabel.stringValue == "Transcription failed after retrying.")
    #expect(view.messageLabel.textColor == view.palette.mutedForeground.nsColor)
    #expect(view.requiredSize(for: failed).height == 59)
    #expect(view.buttons[.retry]?.isHidden == false)
    #expect(view.buttons[.discard]?.isHidden == false)
    #expect(view.buttons[.retry]?.kind == .retry)
    #expect(view.buttons[.discard]?.kind == .discard)
    let retryFrame = view.frame(for: .retry)
    let discardFrame = view.frame(for: .discard)
    #expect(retryFrame != nil && discardFrame != nil)
    if let retryFrame, let discardFrame {
        #expect(!retryFrame.intersects(discardFrame))
        #expect(retryFrame.minX < discardFrame.minX)
    }

    let expandedFailed = CapsuleViewState(
        state: .expandedDictation,
        phase: .failed,
        isVisible: true,
        text: "Spoken words",
        cursor: 12,
        message: "Transcription failed after retrying.",
        enabledControls: [.expandCollapse, .retry, .discard, .textEditor]
    )
    view.update(expandedFailed)
    #expect(view.messageLabel.stringValue == "Transcription failed after retrying.")
    #expect(view.frame(for: .textEditor) != nil)
    #expect(view.frame(for: .retry) != nil)
    #expect(view.frame(for: .discard) != nil)
    #expect(view.requiredSize(for: expandedFailed).height == 123)

    let noMessage = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    view.update(noMessage)
    #expect(view.messageLabel.isHidden)
    #expect(view.requiredSize(for: noMessage).height == 38)
}

@MainActor
@Test func timerFormattingMatchesPrototype() {
    let view = Fixtures.view()
    let recording = CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 65_900, enabledControls: [.playPause, .stop, .cancel, .expandCollapse])
    view.update(recording)
    #expect(view.timerLabel.stringValue == "01:05")
    #expect(view.timerLabel.textColor == view.palette.foreground.nsColor)

    let playing = CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 48_000, totalMilliseconds: 152_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek])
    view.update(playing)
    #expect(view.timerLabel.stringValue == "00:48 / 02:32")

    let paused = CapsuleViewState(state: .compactDictation, phase: .paused, isVisible: true, elapsedMilliseconds: 3_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse])
    view.update(paused)
    #expect(view.timerLabel.stringValue == "00:03")
    #expect(view.buttons[.playPause]?.kind == .play)
    view.update(recording)
    #expect(view.buttons[.playPause]?.kind == .pause)
}

@MainActor
@Test func selectionReadingShowsDraftForNotesAndKeepsReadingControls() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let state = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .draft,
        isVisible: true,
        elapsedMilliseconds: 12_000,
        totalMilliseconds: 30_000,
        text: "My notes",
        cursor: 8,
        enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor]
    )
    view.update(state)
    let editor = view.editor
    #expect(editor.string == "My notes")
    #expect(editor.isEditable)
    #expect(view.view(for: .textEditor) === editor)
    #expect(view.buttons[.playPause]?.kind == .pause)
    #expect(view.scrubber.isHidden == false)
    #expect(view.scrubber.totalMilliseconds == 30_000)
    #expect(view.frame(for: .seek) != nil)

    log.reset()
    editor.string = "My notes!"
    editor.setSelectedRange(NSRange(location: 9, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    #expect(log.actions.contains(.changeDraft(text: "My notes!", selection: TextRange(location: 9, length: 0))))
    #expect(!log.actions.contains(.togglePlayback))
    #expect(!log.actions.contains(.stopPlayback))
    #expect(!log.actions.contains(.clickFollowAlongText))

    log.reset()
    view.textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: editor))
    #expect(log.actions.contains(.selectDraft(TextRange(location: 9, length: 0))))

    log.reset()
    view.buttons[.playPause]?.performPress()
    #expect(log.actions == [.togglePlayback])

    let followAlong = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .followAlong,
        isVisible: true,
        elapsedMilliseconds: 12_000,
        totalMilliseconds: 30_000,
        text: "Selected words from the page",
        spokenWordRange: TextRange(location: 0, length: 8),
        enabledControls: [.playPause, .stop, .expandCollapse, .seek]
    )
    view.update(followAlong)
    #expect(!editor.isEditable)
    #expect(editor.string == "Selected words from the page")
    log.reset()
    editor.onFollowAlongClick?()
    #expect(log.actions == [.clickFollowAlongText])
}

@MainActor
@Test func followAlongDimsUnspokenWordsAndAdvancesSpokenPrefix() throws {
    let view = Fixtures.view()
    let text = Fixtures.passage
    let first = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .followAlong,
        isVisible: true,
        elapsedMilliseconds: 1_000,
        totalMilliseconds: 20_000,
        text: text,
        spokenWordRange: TextRange(location: 0, length: 8),
        enabledControls: [.playPause, .stop, .expandCollapse, .seek]
    )
    view.update(first)
    let editor = view.editor
    #expect(editor.string == text)
    guard editor.string == text else { return }
    let layoutManager = try #require(editor.layoutManager)
    let baseColor = try #require(editor.textStorage?.attribute(.foregroundColor, at: 20, effectiveRange: nil) as? NSColor)
    #expect(abs(Double(baseColor.alphaComponent) - view.palette.unspokenOpacity) < 0.02)
    let spokenAttrs = layoutManager.temporaryAttributes(atCharacterIndex: 2, effectiveRange: nil)
    let spokenColor = spokenAttrs[.foregroundColor] as? NSColor
    #expect(spokenColor != nil)
    #expect(abs(Double(spokenColor?.alphaComponent ?? 0) - 1) < 0.02)
    let unspokenAttrs = layoutManager.temporaryAttributes(atCharacterIndex: 20, effectiveRange: nil)
    let unspokenColor = unspokenAttrs[.foregroundColor] as? NSColor
    #expect(unspokenColor == nil || abs(Double(unspokenColor!.alphaComponent) - view.palette.unspokenOpacity) < 0.05)

    let second = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .followAlong,
        isVisible: true,
        elapsedMilliseconds: 2_000,
        totalMilliseconds: 20_000,
        text: text,
        spokenWordRange: TextRange(location: 9, length: 6),
        enabledControls: [.playPause, .stop, .expandCollapse, .seek]
    )
    view.update(second)
    let extended = layoutManager.temporaryAttributes(atCharacterIndex: 12, effectiveRange: nil)[.foregroundColor] as? NSColor
    #expect(extended != nil)
    #expect(abs(Double(extended?.alphaComponent ?? 0) - 1) < 0.02)

    let seekBack = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .followAlong,
        isVisible: true,
        elapsedMilliseconds: 500,
        totalMilliseconds: 20_000,
        text: text,
        spokenWordRange: TextRange(location: 0, length: 4),
        enabledControls: [.playPause, .stop, .expandCollapse, .seek]
    )
    view.update(seekBack)
    let reverted = layoutManager.temporaryAttributes(atCharacterIndex: 12, effectiveRange: nil)[.foregroundColor] as? NSColor
    #expect(reverted == nil || abs(Double(reverted!.alphaComponent) - view.palette.unspokenOpacity) < 0.05)
    let kept = layoutManager.temporaryAttributes(atCharacterIndex: 1, effectiveRange: nil)[.foregroundColor] as? NSColor
    #expect(abs(Double(kept?.alphaComponent ?? 0) - 1) < 0.02)
}

@MainActor
@Test func followAlongScrollsToSpokenWordUnlessUserScrolledInLastThreeSeconds() throws {
    let view = Fixtures.view()
    let clock = FakeClock(now: 100)
    view.clock = { clock.now }
    let lines = (0..<80).map { "Line \($0) has a few words to scroll through." }.joined(separator: "\n")
    let words = lines.components(separatedBy: " ")
    let nearStart = TextRange(location: 0, length: 4)
    let firstNearEnd = lines.range(of: "Line 70")!.lowerBound
    let firstNearEndOffset = lines.utf16.distance(from: lines.utf16.startIndex, to: firstNearEnd)
    let later1 = TextRange(location: firstNearEndOffset, length: 6)
    let later2 = TextRange(location: firstNearEndOffset + 7, length: 3)
    let later3 = TextRange(location: firstNearEndOffset + 11, length: 3)

    func state(spoken: TextRange, elapsed: UInt64) -> CapsuleViewState {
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

    view.update(state(spoken: nearStart, elapsed: 1_000))
    let scrollView = view.editorScrollView
    let clip = scrollView.contentView
    let editor = view.editor
    #expect(editor.string == lines)
    #expect(!words.isEmpty)
    #expect(editor.frame.height > scrollView.frame.height)
    guard editor.string == lines, editor.frame.height > scrollView.frame.height else { return }
    let layoutManager = try #require(editor.layoutManager)

    clip.scroll(to: NSPoint(x: 0, y: 0))
    scrollView.reflectScrolledClipView(clip)
    view.recordUserScroll()
    let originAfterUserScroll = clip.bounds.origin

    view.update(state(spoken: later1, elapsed: 1_500))
    #expect(clip.bounds.origin == originAfterUserScroll)
    clock.advance(2.9)
    view.update(state(spoken: later2, elapsed: 1_900))
    #expect(clip.bounds.origin == originAfterUserScroll)

    clock.advance(0.2)
    view.update(state(spoken: later3, elapsed: 2_000))
    #expect(clip.bounds.origin != originAfterUserScroll)
    let glyphIndex = layoutManager.glyphIndexForCharacter(at: later3.location)
    var lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
    lineRect.origin.y += editor.textContainerOrigin.y
    lineRect.origin.x += editor.textContainerOrigin.x
    #expect(scrollView.documentVisibleRect.intersects(lineRect))
}

@MainActor
@Test func typingKeepsCursorAndScrollAndProtectsMarkedText() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let lines = (0..<60).map { "Editable line \($0) with words that keep going." }.joined(separator: "\n")
    let draft = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: lines,
        cursor: 0,
        selection: TextRange(location: 0, length: 0),
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    )
    view.update(draft)
    let editor = view.editor
    let scrollView = view.editorScrollView
    let clip = scrollView.contentView
    #expect(editor.string == lines)
    #expect(editor.isEditable)
    #expect(editor.allowsUndo == false)
    guard editor.string == lines else { return }

    editor.string = lines + " typed"
    editor.setSelectedRange(NSRange(location: (lines + " typed").utf16.count, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    let typedLength = (lines + " typed").utf16.count
    #expect(log.actions == [.changeDraft(text: lines + " typed", selection: TextRange(location: typedLength, length: 0))])

    log.reset()
    let stale = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: lines + " typed",
        cursor: 0,
        selection: TextRange(location: 0, length: 0),
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    )
    view.update(stale)
    #expect(editor.selectedRange() == NSRange(location: typedLength, length: 0))
    #expect(log.actions.isEmpty)

    clip.scroll(to: NSPoint(x: 0, y: 24))
    scrollView.reflectScrolledClipView(clip)
    let originBefore = clip.bounds.origin
    let externalText = lines + " typed plus remote"
    let remote = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: externalText,
        cursor: typedLength,
        selection: TextRange(location: typedLength, length: 0),
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    )
    view.update(remote)
    #expect(editor.string == externalText)
    #expect(abs(clip.bounds.origin.y - originBefore.y) < 1.0)
    #expect(editor.selectedRange() == NSRange(location: typedLength, length: 0))

    editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
    #expect(editor.hasMarkedText())
    let specified = editor.string
    log.reset()
    let incoming = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: "Store text that would break composition",
        cursor: 2,
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    )
    view.update(incoming)
    #expect(editor.hasMarkedText())
    #expect(editor.string == specified)
    #expect(log.actions.isEmpty)
    editor.unmarkText()
    view.update(CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: "Final text",
        cursor: 5,
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    ))
    #expect(editor.string == "Final text")

    editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
    #expect(editor.hasMarkedText())
    let held = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: "Held store text",
        cursor: 5,
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    )
    view.update(held)
    #expect(editor.hasMarkedText())
    editor.unmarkText()
    view.update(held)
    #expect(editor.string == "Held store text")
}

@MainActor
@Test func undoRedoAndPasteGoToTheStore() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let state = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: "Hello",
        cursor: 5,
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    )
    view.update(state)
    let editor = view.editor
    #expect(editor.allowsUndo == false)

    let undo = view.handleKey(CapsuleKeyInput(key: "z", modifiers: .command))
    #expect(undo == .undoDraft)
    let redo = view.handleKey(CapsuleKeyInput(key: "z", modifiers: [.command, .shift]))
    #expect(redo == .redoDraft)
    let pasteKey = view.handleKey(CapsuleKeyInput(key: "v", modifiers: .command))
    #expect(pasteKey == .pasteAtCursor)
    #expect(log.actions == [.undoDraft, .redoDraft, .pasteAtCursor])

    log.reset()
    editor.paste(nil)
    #expect(log.actions == [.pasteAtCursor])
    #expect(editor.string == "Hello")
}

@MainActor
@Test func updateHandlesWrongOrderAndReentrantCalls() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    let compact = CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 2_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse])
    let expanded = CapsuleViewState(
        state: .expandedDictation,
        phase: .failed,
        isVisible: true,
        elapsedMilliseconds: 2_000,
        text: "Wrong order",
        cursor: 11,
        message: "Failed",
        enabledControls: [.expandCollapse, .retry, .discard, .textEditor]
    )
    let playback = CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 1_000, totalMilliseconds: 10_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek])

    view.update(idle)
    view.update(expanded)
    view.update(compact)
    view.update(playback)
    view.update(idle)
    #expect(view.lastAppliedState == idle)
    #expect(view.requiredSize(for: idle) == view.bounds.size)
    #expect(view.frame(for: .textEditor) == nil)
    #expect(view.frame(for: .seek) == nil)
    #expect(view.scrubber.isHidden)

    let second = CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: "Queued", cursor: 6, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])
    var nested = false
    view.onSizeChange = { _ in
        guard !nested else { return }
        nested = true
        view.update(second)
    }
    view.update(compact)
    #expect(view.lastAppliedState == second)
    #expect(view.editor.string == "Queued")
    #expect(view.bounds.size == view.requiredSize(for: second))

    view.onSizeChange = nil
    view.update(second)
    view.update(second)
    #expect(view.lastAppliedState == second)

    view.update(expanded)
    guard let retry = view.buttons[.retry] else { return }
    retry.performPress()
    view.update(playback)
    view.update(idle)
    #expect(view.lastAppliedState == idle)
    #expect(log.actions.contains(.retryDictation))
}

@MainActor
@Test func invalidRangesAreClampedAndEmptyDraftShowsPlaceholder() {
    let view = Fixtures.view()
    let state = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .followAlong,
        isVisible: true,
        elapsedMilliseconds: 5_000,
        totalMilliseconds: 5_000,
        text: "Short text",
        spokenWordRange: TextRange(location: 500, length: -20),
        cursor: -50,
        selection: TextRange(location: 10_000, length: 100),
        message: "",
        enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear]
    )
    view.update(state)
    #expect(view.editor.string == "Short text")
    #expect(view.scrubber.elapsedMilliseconds == 5_000)
    #expect(view.scrubber.totalMilliseconds == 5_000)
    #expect(view.editor.selectedRange().location <= view.editor.string.utf16.count)

    let draft = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: "",
        cursor: -10,
        selection: TextRange(location: -5, length: 100),
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]
    )
    view.update(draft)
    #expect(view.editor.string.isEmpty)
    #expect(!view.placeholderLabel.isHidden)
    #expect(view.placeholderLabel.stringValue == "Type or paste text to read aloud...")
    #expect(view.editor.selectedRange().location == 0)
    #expect(view.editor.selectedRange().length == 0)

    let dictation = CapsuleViewState(
        state: .expandedDictation,
        phase: .recording,
        isVisible: true,
        text: "",
        cursor: 0,
        enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]
    )
    view.update(dictation)
    #expect(!view.placeholderLabel.isHidden)
    #expect(view.placeholderLabel.stringValue == "Listening...")
}

@MainActor
@Test func editingDraftDuringSelectionReadingOnlyEmitsDraftActions() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let state = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .draft,
        isVisible: true,
        elapsedMilliseconds: 1_200,
        totalMilliseconds: 5_000,
        text: "My notes",
        cursor: 8,
        enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor]
    )
    view.update(state)
    let editor = view.editor
    editor.string = "My notes edited"
    editor.setSelectedRange(NSRange(location: 15, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    #expect(log.actions == [.changeDraft(text: "My notes edited", selection: TextRange(location: 15, length: 0))])
    log.reset()
    view.buttons[.copy]?.performPress()
    #expect(log.actions == [.copyDraft])
    log.reset()
    view.buttons[.clear]?.performPress()
    #expect(log.actions == [.clearDraft])
    #expect(view.timerLabel.stringValue == "00:01 / 00:05")
    #expect(view.buttons[.playPause]?.kind == .pause)
}
