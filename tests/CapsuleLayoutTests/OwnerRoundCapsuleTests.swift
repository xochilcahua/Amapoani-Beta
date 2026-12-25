import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

private let idle = CapsuleViewState(
    state: .idle, phase: .idle, isVisible: true,
    enabledControls: [.microphone, .paste, .speaker]
)

@MainActor
private final class KeyedPanel {
    let isolated = IsolatedDefaults()
    let log = ActionLog()
    let panel: CapsulePanel

    init() {
        AppKitTestHost.prepare()
        let view = CapsuleView()
        view.shortcuts = isolated.shortcuts
        panel = CapsulePanel(capsuleView: view)
        panel.onAction = { [log] in log.record($0) }
        panel.update(idle)
    }

    func key(_ letter: String, code: UInt16, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: letter,
            charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
    }

    func modifiersChanged(_ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!
    }
}

@MainActor
@Test func theKeyPanelLeavesAKeyOwnedByAGlobalShortcutAlone() {
    let keyed = KeyedPanel()
    keyed.panel.globalCommands = [.read, .dictate]
    keyed.panel.sendEvent(keyed.key("s", code: 1, .control))
    keyed.panel.sendEvent(keyed.key("d", code: 2, .control))
    #expect(keyed.log.actions.isEmpty)
}

@MainActor
@Test func theKeyPanelStillHandlesAKeyWhoseGlobalRegistrationFailed() {
    let keyed = KeyedPanel()
    keyed.panel.globalCommands = [.dictate]
    keyed.panel.sendEvent(keyed.key("s", code: 1, .control))
    keyed.panel.sendEvent(keyed.key("d", code: 2, .control))
    #expect(keyed.log.actions == [.readAloud])
}

@MainActor
@Test func commandStillHeldFromTheSummonShortcutIsIgnoredUntilItIsReleased() {
    let keyed = KeyedPanel()
    keyed.panel.commandHeldSinceFocus = true
    #expect(keyed.panel.handleCommandKey(keyed.key("s", code: 1, [.control, .command])))
    #expect(keyed.log.actions == [.readAloud])

    keyed.log.reset()
    keyed.panel.sendEvent(keyed.modifiersChanged([]))
    #expect(keyed.panel.handleCommandKey(keyed.key("s", code: 1, [.control, .command])))
    #expect(keyed.log.actions == [
        .passCommandKeyToFront(key: "s", keyCode: 1, modifiers: [.control, .command])
    ])
}

@MainActor
@Test func effectiveModifiersDropOnlyAHeldCommandThatAccompaniesControlOrOption() {
    #expect(CapsulePanel.effectiveModifiers([.control, .command], commandHeldSinceFocus: true) == .control)
    #expect(CapsulePanel.effectiveModifiers([.option, .command], commandHeldSinceFocus: true) == .option)
    #expect(CapsulePanel.effectiveModifiers([.command], commandHeldSinceFocus: true) == .command)
    #expect(CapsulePanel.effectiveModifiers([.command, .shift], commandHeldSinceFocus: true) == [.command, .shift])
    #expect(CapsulePanel.effectiveModifiers([.control, .command], commandHeldSinceFocus: false) == [.control, .command])
    #expect(CapsulePanel.effectiveModifiers([.command], commandHeldSinceFocus: false) == .command)
}

private func approximately(_ a: CGFloat, _ b: CGFloat) -> Bool {
    abs(a - b) < 0.0001
}

@Test func capsuleSizeStaysBetween85And160PercentWhateverIsStored() {
    let isolated = IsolatedDefaults()
    let cases: [(Any?, Int)] = [
        (nil, 100), (85, 85), (160, 160), (84, 85), (161, 160), (0, 85), (-40, 85),
        (100_000, 160), ("huge", 100), (Data([1]), 100),
    ]
    for (stored, expected) in cases {
        isolated.defaults.removeObject(forKey: PreferenceKey.capsuleSizePercent)
        if let stored {
            isolated.defaults.set(stored, forKey: PreferenceKey.capsuleSizePercent)
        }
        let percent = Preferences(defaults: isolated.defaults).capsuleSizePercent
        #expect(percent == expected, "stored \(String(describing: stored))")
    }
    var preferences = Preferences(defaults: isolated.defaults)
    preferences.capsuleSizePercent = 500
    #expect(isolated.defaults.integer(forKey: PreferenceKey.capsuleSizePercent) == 160)
    preferences.capsuleSizePercent = 1
    #expect(isolated.defaults.integer(forKey: PreferenceKey.capsuleSizePercent) == 85)
    #expect(approximately(CapsuleScale.requested(percent: 100), 1.15))
    #expect(approximately(CapsuleScale.requested(percent: 85), 0.9775))
    #expect(approximately(CapsuleScale.requested(percent: 160), 1.84))
}

@Test func capsuleScaleShrinksToFitTheSmallestScreen() {
    let large = Fixtures.screen(width: 3000, height: 2000)
    let narrow = Fixtures.screen(width: 500, height: 2000)
    let short = Fixtures.screen(width: 3000, height: 400)
    let requested = CapsuleScale.requested(percent: 160)
    #expect(CapsuleScale.fitting(requested, screens: [large]) == requested)
    #expect(CapsuleScale.fitting(requested, screens: []) == requested)
    let empty = CapsuleScreen(frame: .zero, visibleFrame: .zero)
    #expect(CapsuleScale.fitting(requested, screens: [empty]) == requested)
    for small in [narrow, short] {
        let scale = CapsuleScale.fitting(requested, screens: [large, small])
        let usable = CapsulePlacement.usableRect(for: small)
        #expect(scale < requested)
        #expect(scale > 0)
        #expect(CapsuleMetrics.expandedWidth * scale <= usable.width + 0.001)
        #expect(CapsuleMetrics.tallestHeight * scale <= usable.height + 0.001)
    }
}

@Test func theCapsuleStaysOnScreenAtBothSizeLimitsInEveryExpansionChoice() throws {
    let screens = [Fixtures.screen(), Fixtures.screen(width: 800, height: 600), Fixtures.screen(width: 500, height: 420)]
    for screen in screens {
        let usable = CapsulePlacement.usableRect(for: screen)
        let anchors = [
            CGPoint(x: 0, y: 0), CGPoint(x: screen.frame.maxX - 1, y: 0),
            CGPoint(x: 0, y: screen.frame.maxY - 1), CGPoint(x: screen.frame.maxX - 1, y: screen.frame.maxY - 1),
            CGPoint(x: screen.frame.midX, y: screen.frame.midY),
        ]
        for percent in [85, 160] {
            let scale = CapsuleScale.fitting(CapsuleScale.requested(percent: percent), screens: [screen])
            let sizes = [
                CGSize(width: 116 * scale, height: CapsuleMetrics.compactHeight * scale),
                CGSize(width: CapsuleMetrics.expandedWidth * scale, height: CapsuleMetrics.tallestHeight * scale),
            ]
            for expansion in [CapsuleExpansion.automatic, .upward, .downward] {
                for anchor in anchors {
                    for size in sizes {
                        let layout = try #require(CapsulePlacement.place(
                            anchor: anchor, position: .bottomCenter, size: size,
                            preferredExpansion: expansion, scale: scale, screens: [screen]))
                        #expect(usable.insetBy(dx: -0.001, dy: -0.001).contains(layout.visibleFrame))
                        #expect(approximately(layout.visibleFrame.width, size.width))
                        #expect(approximately(layout.visibleFrame.height, size.height))
                    }
                }
            }
        }
    }
}

private func expansion(
    _ preferred: CapsuleExpansion, barAt y: CGFloat, screen: CapsuleScreen
) -> CapsuleExpansion? {
    CapsulePlacement.place(
        anchor: CGPoint(x: 200, y: y), position: .bottomCenter,
        size: CGSize(width: 116, height: CapsuleMetrics.compactHeight),
        preferredExpansion: preferred, screens: [screen])?.expansion
}

@Test func automaticExpansionGoesWhereThereIsRoom() {
    let tall = Fixtures.screen(width: 1440, height: 900)
    let top = CapsulePlacement.usableRect(for: tall)
    #expect(expansion(.automatic, barAt: top.minY, screen: tall) == .upward)
    #expect(expansion(.automatic, barAt: top.maxY - CapsuleMetrics.compactHeight, screen: tall) == .downward)
    #expect(expansion(.automatic, barAt: top.midY, screen: tall) == .upward)

    let short = Fixtures.screen(width: 1440, height: CapsuleMetrics.tallestHeight)
    let usable = CapsulePlacement.usableRect(for: short)
    let middle = usable.midY - CapsuleMetrics.compactHeight / 2
    #expect(expansion(.automatic, barAt: middle - 30, screen: short) == .upward)
    #expect(expansion(.automatic, barAt: middle + 30, screen: short) == .downward)
}

@Test func upwardAndDownwardAlwaysExpandTheChosenWay() {
    for screen in [Fixtures.screen(), Fixtures.screen(width: 1440, height: CapsuleMetrics.tallestHeight)] {
        let usable = CapsulePlacement.usableRect(for: screen)
        for y in [usable.minY, usable.midY, usable.maxY - CapsuleMetrics.compactHeight] {
            #expect(expansion(.upward, barAt: y, screen: screen) == .upward)
            #expect(expansion(.downward, barAt: y, screen: screen) == .downward)
        }
    }
}
