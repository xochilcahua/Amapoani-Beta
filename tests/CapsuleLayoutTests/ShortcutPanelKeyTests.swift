import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Testing

private let letterKeyCodes: [String: UInt16] = [
    "a": 0, "s": 1, "d": 2, "g": 5, "v": 9, "e": 14, "r": 15, "t": 17,
]

@MainActor
private final class PanelRig {
    let isolated = IsolatedDefaults()
    let view: CapsuleView
    let panel: CapsulePanel
    var keys: [CapsuleToggleKey] = []
    var actions: [CapsuleAction] = []

    init(expanded: Bool, text: String = "one two three", modifier: CapsuleModifier = .control,
         letters: [CapsuleCommand: String] = [:]) {
        view = Fixtures.view()
        var shortcuts = isolated.shortcuts
        shortcuts.modifier = modifier
        for (command, letter) in letters {
            shortcuts.setKey(letter, for: command)
        }
        view.shortcuts = shortcuts
        panel = CapsulePanel(capsuleView: view)
        panel.onAction = { [weak self] action in
            switch action {
            case .changeDraft, .selectDraft: break
            default: self?.actions.append(action)
            }
        }
        panel.onToggleKey = { [weak self] in self?.keys.append($0) }
        panel.update(CapsuleViewState(
            state: expanded ? .expandedText : .idle,
            phase: .idle,
            expandedTextMode: .draft,
            isVisible: true,
            text: text,
            cursor: text.utf16.count,
            enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor, .microphone, .speaker]
        ))
        if expanded {
            panel.makeFirstResponder(view.editor)
            view.editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        } else {
            panel.makeFirstResponder(view)
        }
    }

    func send(
        _ characters: String,
        ignoring: String? = nil,
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags = [],
        repeating: Bool = false
    ) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: ignoring ?? characters, isARepeat: repeating,
            keyCode: keyCode))
        panel.sendEvent(event)
    }

    func shortcut(_ letter: String, _ flags: NSEvent.ModifierFlags, repeating: Bool = false) throws {
        try send(letter, keyCode: try #require(letterKeyCodes[letter]), flags: flags, repeating: repeating)
    }

    func escape(repeating: Bool = false) throws {
        try send("\u{1b}", keyCode: 53, repeating: repeating)
    }
}

@MainActor
@Test(arguments: [false, true])
func aPanelPressSendsOneKeyAndItsRepeatsNothing(expanded: Bool) throws {
    let rig = PanelRig(expanded: expanded)
    for letter in ["d", "s", "t"] {
        try rig.shortcut(letter, .control)
        try rig.shortcut(letter, .control, repeating: true)
        try rig.shortcut(letter, .control, repeating: true)
    }
    try rig.escape()
    try rig.escape(repeating: true)
    #expect(rig.keys == [.dictate, .read, .toggleDraft, .escape])
    #expect(rig.actions.isEmpty)
    #expect(rig.view.editor.string == (expanded ? "one two three" : rig.view.editor.string))
}

@MainActor
@Test(arguments: [false, true])
func aPanelThatIsKeyLeavesOwnedGlobalKeysToTheGlobalPath(expanded: Bool) throws {
    let rig = PanelRig(expanded: expanded)
    rig.panel.globalCommands = [.read, .dictate, .toggleDraft]
    rig.panel.globalEscape = true
    for repeating in [false, true] {
        for letter in ["d", "s", "t"] {
            try rig.shortcut(letter, .control, repeating: repeating)
        }
        try rig.escape(repeating: repeating)
    }
    #expect(rig.keys.isEmpty)
    #expect(rig.actions.isEmpty)
    if expanded {
        #expect(rig.view.editor.string == "one two three")
    }
}

@MainActor
@Test(arguments: [false, true])
func anEscapeHeldPastTheEndOfAReadingOrRecordingDoesNothingMore(expanded: Bool) throws {
    let rig = PanelRig(expanded: expanded)
    rig.panel.globalEscape = true
    try rig.escape()
    rig.panel.globalEscape = false
    for _ in 0..<5 {
        try rig.escape(repeating: true)
    }
    #expect(rig.keys.isEmpty)
    #expect(rig.actions.isEmpty)
    try rig.escape()
    #expect(rig.keys == [.escape])
}

@MainActor
@Test(arguments: [false, true])
func changedLettersWithOptionWorkAndTheOldKeysDoNot(expanded: Bool) throws {
    let rig = PanelRig(
        expanded: expanded, modifier: .option,
        letters: [.read: "r", .dictate: "v", .toggleDraft: "g"])
    try rig.send("\u{221a}", ignoring: "v", keyCode: 9, flags: .option)
    try rig.send("\u{00ae}", ignoring: "r", keyCode: 15, flags: .option)
    try rig.send("\u{00a9}", ignoring: "g", keyCode: 5, flags: .option)
    #expect(rig.keys == [.dictate, .read, .toggleDraft])
    for letter in ["v", "r", "g", "s", "d", "t"] {
        try rig.shortcut(letter, .control)
    }
    try rig.send("\u{2202}", ignoring: "d", keyCode: 2, flags: .option)
    #expect(rig.keys == [.dictate, .read, .toggleDraft])
}

@MainActor
@Test func theTextBoxKeepsTheOtherMacEditingKeys() throws {
    let rig = PanelRig(expanded: true)
    let editor = rig.view.editor
    for (letter, code) in [("s", UInt16(1)), ("d", 2), ("t", 17)] {
        try rig.send(letter, keyCode: code)
    }
    #expect(editor.string == "one two threesdt")
    try rig.send("\u{7f}", keyCode: 51)
    #expect(editor.string == "one two threesd")
    try rig.send("\u{1}", ignoring: "a", keyCode: 0, flags: .control)
    #expect(editor.selectedRange().location == 0)
    try rig.send("\u{6}", ignoring: "f", keyCode: 3, flags: .control)
    #expect(editor.selectedRange().location == 1)
    try rig.send("\u{2}", ignoring: "b", keyCode: 11, flags: .control)
    #expect(editor.selectedRange().location == 0)
    try rig.send("\u{f703}", keyCode: 124, flags: [.function, .numericPad])
    #expect(editor.selectedRange().location == 1)
    try rig.send("\u{8}", ignoring: "h", keyCode: 4, flags: .control)
    #expect(editor.string == "ne two threesd")
    try rig.send("\u{f702}", keyCode: 123, flags: [.function, .numericPad])
    #expect(editor.selectedRange().location == 0)
    #expect(rig.keys.isEmpty)
}

@MainActor
@Test func controlLettersInTheTextBoxDoNotEditTheText() throws {
    let rig = PanelRig(expanded: true)
    rig.view.editor.setSelectedRange(NSRange(location: 0, length: 0))
    try rig.send("\u{4}", ignoring: "d", keyCode: 2, flags: .control)
    try rig.send("\u{14}", ignoring: "t", keyCode: 17, flags: .control)
    try rig.send("\u{13}", ignoring: "s", keyCode: 1, flags: .control)
    #expect(rig.view.editor.string == "one two three")
    #expect(rig.keys == [.dictate, .toggleDraft, .read])
}

@MainActor
@Test(arguments: [false, true])
func aShortcutDuringTextCompositionKeepsTheTextAndActsOnce(repeating: Bool) throws {
    let rig = PanelRig(expanded: true)
    rig.view.editor.setMarkedText(
        "ni", selectedRange: NSRange(location: 2, length: 0),
        replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(rig.view.editor.hasMarkedText())
    try rig.shortcut("d", .control, repeating: repeating)
    #expect(rig.keys == (repeating ? [] : [.dictate]))
    #expect(rig.view.editor.hasMarkedText() == repeating)
    #expect(rig.view.editor.string == "one two threeni")
}

@MainActor
@Test func theSystemThemeFollowsTheCapsuleWindowAndAPinnedThemeDoesNot() {
    let rig = PanelRig(expanded: false)
    let source = NSView()
    source.appearance = NSAppearance(named: .aqua)
    rig.panel.appearanceSource = source

    for (name, isDark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
        rig.panel.appearance = NSAppearance(named: name)
        rig.view.appearanceOverride = CapsuleAppearance.system(isDark: isDark)
        for system in [NSAppearance.Name.darkAqua, .aqua, .darkAqua] {
            source.appearance = NSAppearance(named: system)
            #expect(rig.view.capsuleAppearance.isDark == isDark)
            #expect(rig.panel.effectiveAppearance.name == name)
        }
    }

    source.appearance = NSAppearance(named: .aqua)
    rig.panel.appearance = NSAppearance(named: .aqua)
    rig.view.appearanceOverride = CapsuleAppearance.system(isDark: false)
    source.appearance = NSAppearance(named: .darkAqua)
    rig.panel.appearance = nil
    rig.view.appearanceOverride = nil
    #expect(rig.view.capsuleAppearance.isDark)
    source.appearance = NSAppearance(named: .aqua)
    #expect(!rig.view.capsuleAppearance.isDark)
    source.appearance = NSAppearance(named: .darkAqua)
    #expect(rig.view.capsuleAppearance.isDark)
}
