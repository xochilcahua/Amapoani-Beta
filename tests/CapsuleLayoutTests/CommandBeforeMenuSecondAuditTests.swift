import AppKit
import Testing
import AmapoaniCore
@testable import AmapoaniUI

@MainActor
private func compactCommandState() -> CapsuleViewState {
    CapsuleViewState(
        state: .idle,
        phase: .idle,
        isVisible: true,
        enabledControls: [.microphone, .paste, .speaker])
}

@MainActor
private func commandEvent(_ characters: String, keyCode: UInt16) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: .command,
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode)!
}

@Suite("Command before menu second audit")
@MainActor
struct CommandBeforeMenuSecondAuditTests {
    @Test("Command-Q in the small Capsule is passed on and never quits")
    func commandQIsPassedOn() {
        let decision = CapsuleCommandKeyInterception.decide(
            key: "q",
            keyCode: 12,
            modifiers: .command,
            state: compactCommandState())
        #expect(
            decision
                == .intercept(.passCommandKeyToFront(key: "q", keyCode: 12, modifiers: .command)))
        #expect(decision != .intercept(.quit))
    }

    @Test("The real Quit menu would take Command-Q if the Capsule did not intercept it first")
    func quitMenuWouldTakeCommandQ() {
        AppKitTestHost.prepare()
        let menu = NSMenu()
        let quit = NSMenuItem(title: "Quit Amapoani", action: nil, keyEquivalent: "q")
        quit.keyEquivalentModifierMask = [.command]
        menu.addItem(quit)
        let event = commandEvent("q", keyCode: 12)
        #expect(menu.performKeyEquivalent(with: event))
        #expect(
            CapsuleCommandKeyInterception.decide(
                key: "q",
                keyCode: 12,
                modifiers: .command,
                state: compactCommandState()) != .leaveForMenu)
    }

    @Test("Command-Control-A still reaches the summon shortcut")
    func summonShortcutIsNotIntercepted() {
        #expect(
            CapsuleCommandKeyInterception.decide(
                key: "a",
                keyCode: 0,
                modifiers: [.command, .control],
                state: compactCommandState()) == .leaveForMenu)
    }

    @Test("The Edit menu keeps its keys in the expanded text box")
    func expandedTextKeepsTheEditMenu() {
        let expanded = CapsuleViewState(
            state: .expandedText,
            phase: .playing,
            expandedTextMode: .draft,
            isVisible: true,
            text: "Hello",
            cursor: 5,
            enabledControls: [.playPause, .stop, .expandCollapse, .copy, .clear, .textEditor])
        for (key, keyCode) in [("c", UInt16(8)), ("v", UInt16(9)), ("z", UInt16(6)), ("q", UInt16(12))] {
            #expect(
                CapsuleCommandKeyInterception.decide(
                    key: key,
                    keyCode: keyCode,
                    modifiers: .command,
                    state: expanded) == .leaveForMenu)
        }
    }

    @Test("The Settings window has no Capsule interception")
    func settingsHasNoCapsuleInterception() {
        let settingsLike = CapsuleViewState(
            state: .expandedText,
            phase: .idle,
            expandedTextMode: .draft,
            isVisible: true,
            text: "Settings",
            cursor: 8,
            enabledControls: [.textEditor])
        #expect(
            CapsuleCommandKeyInterception.decide(
                key: "q",
                keyCode: 12,
                modifiers: .command,
                state: settingsLike) == .leaveForMenu)
    }
}
