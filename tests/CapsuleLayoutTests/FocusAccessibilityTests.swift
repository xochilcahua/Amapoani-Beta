import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

@MainActor
private func controlView(_ control: CapsuleControl, in view: CapsuleView) -> NSView? {
    if control == .textEditor {
        return view.editorScrollView.isHidden ? nil : view.editor
    }
    if control == .seek {
        return view.scrubber.isHidden ? nil : view.scrubber
    }
    guard let button = view.buttons[control], !button.isHidden else { return nil }
    return button
}

@MainActor
private func accessibilityViews(in view: CapsuleView) -> [NSView] {
    (view.accessibilityChildren() ?? []).compactMap { $0 as? NSView }
}

@MainActor
private func assertControlOrder(_ expected: [CapsuleControl], in view: CapsuleView, sourceLocation: SourceLocation = #_sourceLocation) {
    let children = accessibilityViews(in: view)
    let indices = expected.compactMap { control -> Int? in
        guard let target = controlView(control, in: view) else { return nil }
        return children.firstIndex { $0 === target }
    }
    #expect(indices.count == expected.count, "missing accessible control", sourceLocation: sourceLocation)
    #expect(indices == indices.sorted(), "controls must follow logical order", sourceLocation: sourceLocation)
    for control in expected {
        guard let target = controlView(control, in: view) else { continue }
        let label = target.accessibilityLabel() ?? ""
        #expect(!label.isEmpty, "control \(control) needs a VoiceOver name", sourceLocation: sourceLocation)
    }
}

@MainActor
@Test func panelNeverTakesFocusInIdleOrCompactAndOnlyForInlineEditing() {
    AppKitTestHost.prepare()
    let panel = CapsulePanel()
    #expect(panel.styleMask.contains(.borderless))
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(!panel.isOpaque)
    #expect(panel.backgroundColor == .clear)
    #expect(!panel.hasShadow)
    #expect(panel.level == .floating)
    #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
    #expect(!panel.hidesOnDeactivate)
    #expect(panel.becomesKeyOnlyIfNeeded)
    #expect(!panel.isVisible)
    #expect(!panel.isKeyWindow)

    let states: [(CapsuleViewState, Bool)] = [
        (CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker]), false),
        (CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, enabledControls: [.playPause, .stop, .cancel, .expandCollapse]), false),
        (CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 1, totalMilliseconds: 2, enabledControls: [.playPause, .stop, .expandCollapse, .seek]), false),
        (CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .followAlong, isVisible: true, text: "Read", enabledControls: [.playPause, .stop, .expandCollapse]), false),
        (CapsuleViewState(state: .expandedDictation, phase: .delivering, isVisible: true, text: "Text", enabledControls: [.stop, .cancel, .expandCollapse]), false),
        (CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: "Draft", enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]), true),
        (CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .draft, isVisible: true, text: "Notes", enabledControls: [.playPause, .stop, .expandCollapse, .textEditor]), true),
        (CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, text: "Hello", enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]), true),
    ]
    for (state, canFocus) in states {
        panel.update(state)
        #expect(panel.allowsKeyFocus == canFocus)
        #expect(panel.canBecomeKey == canFocus)
        #expect(!panel.canBecomeMain)
        #expect(!panel.isVisible)
        #expect(!panel.isKeyWindow)
        #expect(CapsuleFocusPolicy.allowsPanelKeyFocus(state) == canFocus)
        #expect(view(for: .textEditor, in: panel.capsuleView)?.needsPanelToBecomeKey == canFocus)
        for button in panel.capsuleView.buttons.values {
            #expect(button.needsPanelToBecomeKey == false)
        }
        #expect(panel.capsuleView.scrubber.needsPanelToBecomeKey == false)
    }

    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    panel.update(idle)
    #expect(panel.allowsNonEditingKeyFocus == false)
    #expect(panel.canBecomeKey == false)

    panel.allowsNonEditingKeyFocus = true
    #expect(panel.allowsKeyFocus == true)
    #expect(panel.canBecomeKey == true)
    panel.update(idle)
    #expect(panel.canBecomeKey == true)
    #expect(!panel.isVisible)
    #expect(!panel.isKeyWindow)

    panel.allowsNonEditingKeyFocus = false
    #expect(panel.canBecomeKey == false)
}

@MainActor
private func view(for control: CapsuleControl, in view: CapsuleView) -> NSView? {
    view.view(for: control)
}

@MainActor
@Test func everyControlHasVoiceOverNameLogicalOrderAndKeyViewLoop() throws {
    let view = Fixtures.view()
    view.update(CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker]))
    assertControlOrder([.microphone, .paste, .speaker], in: view)

    view.update(CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 1_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse]))
    assertControlOrder([.playPause, .stop, .expandCollapse], in: view)

    view.update(CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 1_000, text: "Hello", cursor: 5, enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]))
    assertControlOrder([.textEditor, .playPause, .stop, .expandCollapse], in: view)
    #expect(view.editor.accessibilityRole() == .textArea)
    #expect(view.editor.accessibilityLabel() == "Live Transcript")

    view.update(CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 1_000, totalMilliseconds: 5_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek]))
    assertControlOrder([.playPause, .stop, .expandCollapse, .seek], in: view)
    #expect(view.scrubber.accessibilityRole() == .slider)
    #expect(view.scrubber.accessibilityLabel() == "Playback position")
    #expect(view.scrubber.accessibilityValue() != nil)
    #expect(view.scrubber.accessibilityHelp()?.isEmpty == false)

    view.update(CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .followAlong, isVisible: true, elapsedMilliseconds: 1_000, totalMilliseconds: 5_000, text: "Read along text", spokenWordRange: TextRange(location: 0, length: 4), enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear]))
    assertControlOrder([.textEditor, .playPause, .stop, .copy, .clear, .expandCollapse, .seek], in: view)
    #expect(view.editor.accessibilityLabel() == "Follow Along")
    #expect(view.editor.isEditable == false)

    view.update(CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: "Draft", cursor: 5, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]))
    assertControlOrder([.textEditor, .playPause, .copy, .clear, .expandCollapse], in: view)
    #expect(view.editor.accessibilityLabel() == "Draft")

    view.update(CapsuleViewState(state: .expandedDictation, phase: .failed, isVisible: true, text: "Speech", cursor: 6, message: "Failed", enabledControls: [.expandCollapse, .retry, .discard, .textEditor]))
    assertControlOrder([.textEditor, .retry, .discard, .expandCollapse], in: view)
    #expect(view.messageLabel.accessibilityLabel()?.isEmpty == false)

    view.update(CapsuleViewState(state: .expandedText, phase: .paused, expandedTextMode: .draft, isVisible: true, elapsedMilliseconds: 1_000, totalMilliseconds: 5_000, text: "Notes", cursor: 5, enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor]))
    let focusable = [.playPause, .stop, .copy, .clear, .expandCollapse, .seek].compactMap { controlView($0, in: view) }
    let start = try #require(focusable.first)
    var seen: [NSView] = []
    var current: NSView? = start
    while let next = current, !seen.contains(where: { $0 === next }) {
        seen.append(next)
        current = next.nextKeyView
    }
    #expect(seen.count == focusable.count)
    for target in focusable {
        #expect(seen.contains { $0 === target })
    }
}

@MainActor
@Test func keyboardRoutesExistForEveryControlAndMapToActions() throws {
    AppKitTestHost.prepare()
    let isolated = IsolatedDefaults()
    let shortcuts = isolated.shortcuts

    var seenDisplays = Set<String>()
    for control in CapsuleControl.allCases {
        let route = CapsuleKeyRouter.route(for: control, shortcuts: shortcuts)
        #expect(!route.key.isEmpty, "missing key route for \(control)")
        #expect(!route.display.isEmpty, "missing key hint for \(control)")
        #expect(seenDisplays.insert(route.display).inserted, "duplicate key hint \(route.display)")
    }
    #expect(CapsuleKeyRouter.route(for: .microphone, shortcuts: shortcuts).display == "⌃D")
    #expect(CapsuleKeyRouter.route(for: .speaker, shortcuts: shortcuts).display == "⌃S")
    #expect(CapsuleKeyRouter.route(for: .copy, shortcuts: shortcuts).display == "⌃C")
    #expect(CapsuleKeyRouter.route(for: .clear, shortcuts: shortcuts).display == "⌃K")
    #expect(CapsuleKeyRouter.route(for: .textEditor, shortcuts: shortcuts).display == "⌃E")
    #expect(CapsuleKeyRouter.route(for: .expandCollapse, shortcuts: shortcuts).display == "⌃T")
    #expect(CapsuleKeyRouter.route(for: .paste, shortcuts: shortcuts).display == "⌃V")

    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    let compactDictation = CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 2_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse])
    let compactPlayback = CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 5_000, totalMilliseconds: 20_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek])
    let draft = CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: "Hello", cursor: 5, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])
    let failed = CapsuleViewState(state: .compactDictation, phase: .failed, isVisible: true, message: "Failed", enabledControls: [.expandCollapse, .retry, .discard])

    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "d", modifiers: .control), state: idle, shortcuts: shortcuts) == .startDictation)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "s", modifiers: .control), state: idle, shortcuts: shortcuts) == .readAloud)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "v", modifiers: .command), state: idle, shortcuts: shortcuts) == .passCommandKeyToFront(key: "v", modifiers: .command))
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "d", modifiers: .control), state: compactPlayback, shortcuts: shortcuts) == .stopReadingAndStartDictation)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "s", modifiers: .control), state: draft, shortcuts: shortcuts) == .readAloud)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "t", modifiers: .control), state: compactPlayback, shortcuts: shortcuts) == .toggleDraft)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "e", modifiers: .control), state: compactPlayback, shortcuts: shortcuts) == .editDraft)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "z", modifiers: .command), state: draft, shortcuts: shortcuts) == .undoDraft)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "z", modifiers: [.command, .shift]), state: draft, shortcuts: shortcuts) == .redoDraft)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "z", modifiers: .command), state: idle, shortcuts: shortcuts) == .passCommandKeyToFront(key: "z", modifiers: .command))
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "v", modifiers: .command), state: draft, shortcuts: shortcuts) == .pasteAtCursor)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: []), state: compactDictation, shortcuts: shortcuts) == .toggleDictationPause)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: []), state: compactPlayback, shortcuts: shortcuts) == .togglePlayback)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: []), state: draft, shortcuts: shortcuts) == .readAloud)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: [], isEditingText: true), state: draft, shortcuts: shortcuts) == nil)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: []), state: compactDictation, shortcuts: shortcuts) == .finishDictation)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: []), state: failed, shortcuts: shortcuts) == .retryDictation)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\u{1b}", modifiers: []), state: failed, shortcuts: shortcuts) == .hide)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\u{1b}", modifiers: []), state: compactDictation, shortcuts: shortcuts) == .finishDictation)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\u{1b}", modifiers: []), state: compactPlayback, shortcuts: shortcuts) == .cancelSpeechTask)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\u{1b}", modifiers: []), state: idle, shortcuts: shortcuts) == .hide)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "left", modifiers: []), state: compactPlayback, shortcuts: shortcuts) == .seek(toMilliseconds: 0))
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "right", modifiers: []), state: compactPlayback, shortcuts: shortcuts) == .seek(toMilliseconds: 10_000))
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "d", modifiers: .control, isComposing: true), state: idle, shortcuts: shortcuts) == nil)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "d", modifiers: .control, isRepeat: true), state: idle, shortcuts: shortcuts) == nil)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "q", modifiers: .command), state: idle, shortcuts: shortcuts) == .passCommandKeyToFront(key: "q", modifiers: .command))

    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    view.update(draft)
    #expect(view.handleKey(CapsuleKeyInput(key: "z", modifiers: .command)) == .undoDraft)
    #expect(view.handleKey(CapsuleKeyInput(key: "z", modifiers: [.command, .shift])) == .redoDraft)
    #expect(view.handleKey(CapsuleKeyInput(key: "v", modifiers: .command)) == .pasteAtCursor)
    #expect(log.actions == [.undoDraft, .redoDraft, .pasteAtCursor])
    #expect(view.handleKey(CapsuleKeyInput(key: "q", modifiers: .command)) == nil)
    #expect(log.actions.count == 3)
}

@MainActor
@Test func spaceAndReturnWorkUnlessEditingText() {
    AppKitTestHost.prepare()
    let isolated = IsolatedDefaults()
    let shortcuts = isolated.shortcuts
    let compactPlayback = CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 5_000, totalMilliseconds: 20_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek])
    let draftPlaying = CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .draft, isVisible: true, elapsedMilliseconds: 1_000, totalMilliseconds: 5_000, text: "Notes", cursor: 5, enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor])
    let dictationDraft = CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, text: "Hi", cursor: 2, enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor])

    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: []), state: compactPlayback, shortcuts: shortcuts) == .togglePlayback)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: []), state: compactPlayback, shortcuts: shortcuts) == .stopPlayback)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: []), state: draftPlaying, shortcuts: shortcuts) == .togglePlayback)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: []), state: draftPlaying, shortcuts: shortcuts) == .stopPlayback)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: [], isEditingText: false), state: draftPlaying, shortcuts: shortcuts) == .togglePlayback)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: [], isEditingText: false), state: draftPlaying, shortcuts: shortcuts) == .stopPlayback)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: [], isEditingText: true), state: draftPlaying, shortcuts: shortcuts) == nil)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: [], isEditingText: true), state: draftPlaying, shortcuts: shortcuts) == nil)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: [], isEditingText: false), state: dictationDraft, shortcuts: shortcuts) == .finishDictation)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: [], isEditingText: true), state: dictationDraft, shortcuts: shortcuts) == nil)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: [], isEditingText: false), state: dictationDraft, shortcuts: shortcuts) == .toggleDictationPause)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: " ", modifiers: [], isEditingText: true), state: dictationDraft, shortcuts: shortcuts) == nil)
    #expect(CapsuleKeyRouter.action(for: CapsuleKeyInput(key: "\r", modifiers: []), state: CapsuleViewState(state: .compactDictation, phase: .failed, isVisible: true, message: "Failed", enabledControls: [.expandCollapse, .retry, .discard]), shortcuts: shortcuts) == .retryDictation)
}

@MainActor
@Test func contextMenuContentsComeAsDataAndEmitActions() throws {
    AppKitTestHost.prepare()
    let model = CapsuleMenuModel(
        voices: [.heart, .bella],
        selectedVoice: .bella,
        speedPercent: 125,
        speedPresets: [50, 75, 100, 125, 150, 175, 200],
        language: .spanish,
        textMode: .followAlong,
        settingsEnabled: true
    )
    let entries = CapsuleMenu.entries(for: model)
    let titles = entries.map(\.title)
    #expect(titles.contains("Voice"))
    #expect(titles.contains("Speed"))
    #expect(titles.contains("Language"))
    #expect(titles.contains("Draft"))
    #expect(titles.contains("Settings…"))

    let voice = try #require(entries.first { $0.title == "Voice" })
    #expect(voice.submenu.map(\.title) == [ReadingVoice.heart.label, ReadingVoice.bella.label])
    #expect(voice.submenu.first { $0.title == ReadingVoice.bella.label }?.isSelected == true)
    #expect(voice.submenu.first { $0.title == ReadingVoice.heart.label }?.isSelected == false)
    #expect(voice.submenu.first?.command == .voice(.heart))

    let speed = try #require(entries.first { $0.title == "Speed" })
    #expect(speed.submenu.map(\.title) == ["50%", "75%", "100%", "125%", "150%", "175%", "200%"])
    #expect(speed.submenu.first { $0.title == "125%" }?.isSelected == true)
    #expect(speed.submenu.first { $0.title == "125%" }?.command == .speed(percent: 125))

    let language = try #require(entries.first { $0.title == "Language" })
    #expect(language.submenu.map(\.title) == SpeechLanguage.allCases.map(\.label))
    #expect(language.submenu.first { $0.title == SpeechLanguage.spanish.label }?.isSelected == true)
    #expect(language.submenu.first { $0.title == SpeechLanguage.english.label }?.command == .language(.english))

    let mode = try #require(entries.first { $0.title == "Draft" })
    #expect(mode.command == .textMode(.draft))

    let draftModel = CapsuleMenuModel(selectedVoice: .heart, speedPercent: 100, language: .automatic, textMode: .draft, settingsEnabled: false)
    let draftEntries = CapsuleMenu.entries(for: draftModel)
    let follow = try #require(draftEntries.first { $0.title == "Follow Along" })
    #expect(follow.command == .textMode(.followAlong))
    let settings = try #require(draftEntries.first { $0.title == "Settings…" })
    #expect(settings.command == .settings)
    #expect(settings.isEnabled == false)
    #expect(settings.keyEquivalent == ",")
    #expect(settings.modifiers == .command)

    let idleEntries = CapsuleMenu.entries(for: CapsuleMenuModel(textMode: nil))
    #expect(!idleEntries.contains { $0.title == "Draft" || $0.title == "Follow Along" })

    #expect(CapsuleMenu.action(for: .voice(.bella)) == .selectVoice(.bella))
    #expect(CapsuleMenu.action(for: .speed(percent: 125)) == .setSpeed(percent: 125))
    #expect(CapsuleMenu.action(for: .language(.spanish)) == .setLanguage(.spanish))
    #expect(CapsuleMenu.action(for: .textMode(.draft)) == .showDraft)
    #expect(CapsuleMenu.action(for: .textMode(.followAlong)) == .showFollowAlong)
    #expect(CapsuleMenu.action(for: .settings) == .openSettings)

    let controller = CapsuleMenuController(model: model)
    #expect(controller.entries == entries)
    let menuTitles = controller.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
    #expect(menuTitles == ["Voice", "Speed", "Language", "Draft", "Settings…"])
    let voiceMenu = try #require(controller.menu.items.first { $0.title == "Voice" }?.submenu)
    #expect(voiceMenu.items.map(\.title) == [ReadingVoice.heart.label, ReadingVoice.bella.label])
    #expect(voiceMenu.items.first { $0.title == ReadingVoice.bella.label }?.state == .on)
    #expect(voiceMenu.items.first?.target === controller)
    #expect(voiceMenu.items.first?.action != nil)

    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    view.menuModel = model
    #expect(view.menu?.items.contains { $0.title == "Voice" } == true)
    for (command, action) in [
        (CapsuleMenuCommand.voice(.heart), CapsuleAction.selectVoice(.heart)),
        (.speed(percent: 150), .setSpeed(percent: 150)),
        (.language(.english), .setLanguage(.english)),
        (.textMode(.draft), .showDraft),
        (.textMode(.followAlong), .showFollowAlong),
        (.settings, .openSettings),
    ] {
        view.menuController.perform(command)
        #expect(log.actions.last == action)
    }
}

@MainActor
@Test func menuFailurePathsAreSafe() {
    let emptyVoices = CapsuleMenu.entries(for: CapsuleMenuModel(voices: [], selectedVoice: .heart, speedPercent: 999, speedPresets: [0, 999, 125, 125, -5, 150], language: .automatic, textMode: nil, settingsEnabled: true))
    let voice = emptyVoices.first { $0.title == "Voice" }
    #expect(voice != nil)
    #expect(voice?.submenu.isEmpty == false)
    #expect(voice?.submenu.allSatisfy { !$0.isEnabled } == true || voice?.submenu.first?.command == nil)
    let speed = emptyVoices.first { $0.title == "Speed" }
    #expect(speed?.submenu.map(\.title) == ["125%", "150%"])
    #expect(speed?.submenu.contains { $0.isSelected } == false)
    let clamped = CapsuleMenu.entries(for: CapsuleMenuModel(speedPercent: 1_000, speedPresets: [50, 200]))
    let clampedSpeed = clamped.first { $0.title == "Speed" }
    #expect(clampedSpeed?.submenu.first { $0.title == "200%" }?.isSelected == true)
    let low = CapsuleMenu.entries(for: CapsuleMenuModel(speedPercent: -100, speedPresets: [50, 200]))
    let lowSpeed = low.first { $0.title == "Speed" }
    #expect(lowSpeed?.submenu.first { $0.title == "50%" }?.isSelected == true)
    let controller = CapsuleMenuController()
    controller.perform(.settings)
    controller.update(CapsuleMenuModel(textMode: .draft))
    #expect(controller.entries.contains { $0.title == "Follow Along" })
}
