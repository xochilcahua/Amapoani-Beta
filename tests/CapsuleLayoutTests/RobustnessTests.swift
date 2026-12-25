import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

@MainActor
@Test func viewHandlesKeyWithoutStateAndIgnoresDisabledActions() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    #expect(view.handleKey(CapsuleKeyInput(key: "z", modifiers: .command)) == nil)
    #expect(view.handleKey(CapsuleKeyInput(key: "d", modifiers: .control)) == nil)
    #expect(log.actions.isEmpty)

    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    view.update(idle)
    _ = view.handleKey(CapsuleKeyInput(key: "q", modifiers: .command))
    _ = view.handleKey(CapsuleKeyInput(key: "z", modifiers: .command))
    #expect(log.actions == [
        .passCommandKeyToFront(key: "q", modifiers: .command),
        .passCommandKeyToFront(key: "z", modifiers: .command),
    ])
}

@MainActor
@Test func scrubberFailurePathsAndAccessibility() {
    let scrubber = CapsuleScrubberView()
    var seeks: [UInt64] = []
    scrubber.onSeek = { seeks.append($0) }
    scrubber.update(elapsedMilliseconds: 0, totalMilliseconds: 0, enabled: true, palette: CapsulePalette.palette(for: CapsuleAppearance()))
    scrubber.seek(atFraction: 0.5)
    #expect(seeks.isEmpty)
    scrubber.seekBy(milliseconds: 5_000)
    #expect(seeks.isEmpty)

    scrubber.update(elapsedMilliseconds: 1_000, totalMilliseconds: 10_000, enabled: false, palette: CapsulePalette.palette(for: CapsuleAppearance()))
    scrubber.seek(atFraction: 0.5)
    scrubber.seekBy(milliseconds: 1_000)
    #expect(seeks.isEmpty)

    scrubber.update(elapsedMilliseconds: 2_500, totalMilliseconds: 10_000, enabled: true, palette: CapsulePalette.palette(for: CapsuleAppearance()))
    scrubber.seek(atFraction: 0.5)
    #expect(seeks == [5_000])
    seeks.removeAll()
    scrubber.seek(atFraction: -1)
    #expect(seeks == [0])
    seeks.removeAll()
    scrubber.seek(atFraction: 2)
    #expect(seeks == [10_000])
    seeks.removeAll()
    scrubber.seek(atFraction: .nan)
    scrubber.seek(atFraction: .infinity)
    #expect(seeks.isEmpty)
    scrubber.seekBy(milliseconds: -5_000)
    #expect(seeks == [0])
    seeks.removeAll()
    scrubber.seekBy(milliseconds: 9_000)
    #expect(seeks == [10_000])
    seeks.removeAll()
    scrubber.seekBy(milliseconds: Int64.max)
    #expect(seeks == [10_000])
    seeks.removeAll()
    scrubber.seekBy(milliseconds: Int64.min)
    #expect(seeks == [0])
    seeks.removeAll()

    scrubber.update(elapsedMilliseconds: 99_000, totalMilliseconds: 10_000, enabled: true, palette: CapsulePalette.palette(for: CapsuleAppearance()))
    #expect(scrubber.accessibilityValue() != nil)
    scrubber.update(elapsedMilliseconds: 1_000, totalMilliseconds: 10_000, enabled: true, palette: CapsulePalette.palette(for: CapsuleAppearance()))
    #expect(scrubber.accessibilityPerformIncrement())
    #expect(seeks == [6_000])
    seeks.removeAll()
    scrubber.update(elapsedMilliseconds: 6_000, totalMilliseconds: 10_000, enabled: true, palette: CapsulePalette.palette(for: CapsuleAppearance()))
    #expect(scrubber.accessibilityPerformDecrement())
    #expect(seeks == [1_000])
}

@MainActor
@Test func programmaticUpdatesAndWrongDelegateObjectsEmitNothing() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let draft = CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: "Hello", cursor: 5, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])
    view.update(draft)
    #expect(log.actions.isEmpty)
    let other = NSTextView(frame: .zero)
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: other))
    view.textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: other))
    #expect(log.actions.isEmpty)
    let compact = CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, enabledControls: [.playPause, .stop, .cancel, .expandCollapse])
    view.update(compact)
    #expect(view.editorScrollView.isHidden)
    view.editor.string = "Hidden edit"
    view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.editor))
    #expect(log.actions.isEmpty)
}

@MainActor
@Test func buttonPressIsIgnoredWhenDisabledAndCanBeCalledTwice() {
    let view = Fixtures.view()
    let log = ActionLog()
    view.onAction = log.record
    let state = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    view.update(state)
    guard let mic = view.buttons[.microphone] else {
        #expect(Bool(false))
        return
    }
    mic.performPress()
    mic.performPress()
    #expect(log.actions == [.startDictation, .startDictation])
    log.reset()
    mic.isEnabled = false
    mic.performPress()
    #expect(log.actions.isEmpty)
    #expect(mic.accessibilityPerformPress() == false)
    mic.isEnabled = true
    #expect(mic.accessibilityPerformPress())
    #expect(log.actions == [.startDictation])
}

@MainActor
@Test func placementControllerWithoutScreensReturnsNil() {
    let controller = CapsulePlacementController(screensProvider: { [] }, mouseLocationProvider: { nil }, mainScreenIndexProvider: { nil })
    #expect(controller.place(size: CGSize(width: 116, height: 38)) == nil)
    #expect(controller.dragged(visibleFrame: CGRect(x: 0, y: 0, width: 116, height: 38), size: CGSize(width: 116, height: 38)) == nil)
    #expect(controller.screensChanged(size: CGSize(width: 116, height: 38)) == nil)
    #expect(controller.anchor == nil)
    #expect(controller.lastLayout == nil)
}

@MainActor
@Test func panelForwardsActionsAndKeepsShadowFrameWhenHidden() {
    AppKitTestHost.prepare()
    let panel = CapsulePanel()
    let log = ActionLog()
    panel.onAction = log.record
    let state = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    panel.update(state)
    #expect(!panel.isVisible)
    #expect(!panel.isKeyWindow)
    let visible = panel.capsuleFrame
    #expect(abs(visible.width - CapsuleMetrics.idleWidth) < 0.01)
    #expect(abs(visible.height - CapsuleMetrics.compactHeight) < 0.01)
    panel.capsuleView.buttons[.microphone]?.performPress()
    #expect(log.actions == [.startDictation])
    let targetFrame = NSRect(x: 120, y: 140, width: 210, height: 38)
    panel.setCapsuleFrame(targetFrame, display: false)
    #expect(abs(panel.capsuleFrame.origin.x - targetFrame.origin.x) < 0.01)
    #expect(abs(panel.capsuleFrame.origin.y - targetFrame.origin.y) < 0.01)
    #expect(abs(panel.capsuleFrame.width - targetFrame.width) < 0.01)
    #expect(abs(panel.capsuleFrame.height - targetFrame.height) < 0.01)
    #expect(!panel.isVisible)
}

@MainActor
@Test func snapshotHugeTextStaysBoundedAndViewHandlesIt() {
    AppKitTestHost.prepare()
    let text = Fixtures.longPassage(characters: 20_000)
    let state = CapsuleViewState(
        state: .expandedDictation,
        phase: .recording,
        isVisible: true,
        elapsedMilliseconds: 5_000,
        text: text,
        cursor: text.utf16.count,
        enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]
    )
    let view = Fixtures.view()
    view.update(state)
    let size = view.requiredSize(for: state)
    #expect(size.width == 360)
    #expect(size.height <= 299)
    #expect(view.bounds.size == size)
    let rep = CapsuleSnapshot.render(state: state, appearance: CapsuleAppearance(isDark: true), scale: 2)
    #expect(rep != nil)
    #expect(rep?.pixelsHigh == Int(((size.height + 2 * CapsuleMetrics.shadowInset) * 2).rounded()))
}

@MainActor
@Test func capsuleScreenshotScriptIsPresentAndExecutable() throws {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let script = root.appendingPathComponent("scripts/capsule-screenshots.sh")
    #expect(FileManager.default.fileExists(atPath: script.path))
    #expect(FileManager.default.isExecutableFile(atPath: script.path))
    let text = try String(contentsOf: script, encoding: .utf8)
    #expect(text.contains("evidence/T2-4"))
    #expect(text.contains("scripts/jobs.py") || text.contains("swift"))
    #expect(text.contains("png") || text.contains("PNG"))
}
