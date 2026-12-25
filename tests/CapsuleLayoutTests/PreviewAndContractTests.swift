import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

@MainActor
@Test func previewTextIsDrawnOutsideStorageAndTypingSendsOnlyDraft() {
    AppKitTestHost.prepare()
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let dictation = CapsuleViewState(
        state: .expandedDictation,
        phase: .recording,
        isVisible: true,
        elapsedMilliseconds: 2_000,
        text: "Hello",
        cursor: 5,
        enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor],
        previewText: " world",
        previewLocation: 5
    )
    view.update(dictation)
    let editor = view.editor
    #expect(editor.string == "Hello")
    #expect(editor.previewText == " world")
    #expect(editor.previewLocation == 5)
    #expect(editor.previewColor == view.palette.mutedForeground.nsColor)
    #expect(editor.accessibilityValue() == "Hello")
    #expect(view.placeholderLabel.isHidden)

    let changedPreview = CapsuleViewState(
        state: .expandedDictation,
        phase: .recording,
        isVisible: true,
        elapsedMilliseconds: 2_500,
        text: "Hello",
        cursor: 5,
        enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor],
        previewText: " world again",
        previewLocation: 5
    )
    view.update(changedPreview)
    #expect(editor.string == "Hello")
    #expect(editor.previewText == " world again")
    #expect(editor.previewLocation == 5)

    log.reset()
    editor.string = "Hello!"
    editor.setSelectedRange(NSRange(location: 6, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
    #expect(log.actions == [.changeDraft(text: "Hello!", selection: TextRange(location: 6, length: 0))])
    #expect(editor.string == "Hello!")
    #expect(editor.accessibilityValue() == "Hello!")
    #expect(editor.previewText == " world again")

    let draft = CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        expandedTextMode: .draft,
        isVisible: true,
        text: "Draft",
        cursor: 5,
        enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor],
        previewText: " preview",
        previewLocation: 5
    )
    view.update(draft)
    #expect(editor.string == "Draft")
    #expect(editor.previewText == " preview")
    #expect(editor.previewLocation == 5)
    log.reset()
    view.buttons[.copy]?.performPress()
    #expect(log.actions == [.copyDraft])
    #expect(editor.string == "Draft")
    #expect(view.handleKey(CapsuleKeyInput(key: "z", modifiers: .command)) == .undoDraft)
    #expect(view.handleKey(CapsuleKeyInput(key: "z", modifiers: [.command, .shift])) == .redoDraft)
    #expect(editor.string == "Draft")

    let compact = CapsuleViewState(
        state: .compactDictation,
        phase: .recording,
        isVisible: true,
        elapsedMilliseconds: 2_000,
        text: "Hello",
        enabledControls: [.playPause, .stop, .cancel, .expandCollapse],
        previewText: " world",
        previewLocation: 5
    )
    view.update(compact)
    #expect(editor.previewText.isEmpty)
    #expect(editor.previewLocation == nil)
    #expect(view.editorScrollView.isHidden)

    let emptyPreview = CapsuleViewState(
        state: .expandedDictation,
        phase: .recording,
        isVisible: true,
        text: "",
        cursor: 0,
        enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor],
        previewText: "Listening",
        previewLocation: 0
    )
    view.update(emptyPreview)
    #expect(editor.string.isEmpty)
    #expect(editor.previewText == "Listening")
    #expect(view.placeholderLabel.isHidden)
}

@MainActor
@Test func readingSourceAndFollowAlongDraftMenuActions() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let selection = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .draft,
        isVisible: true,
        elapsedMilliseconds: 1_000,
        totalMilliseconds: 5_000,
        text: "My notes",
        cursor: 8,
        enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor],
        readingSource: .selection
    )
    #expect(selection.readingSource == .selection)
    view.update(selection)
    #expect(view.editor.string == "My notes")

    view.menuModel = CapsuleMenuModel(textMode: .draft)
    log.reset()
    view.menuController.perform(.textMode(.followAlong))
    #expect(log.actions == [.showFollowAlong])

    view.menuModel = CapsuleMenuModel(textMode: .followAlong)
    log.reset()
    view.menuController.perform(.textMode(.draft))
    #expect(log.actions == [.showDraft])
}
