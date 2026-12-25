import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

private func messagesInMainSwift() throws -> [String] {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let source = try String(contentsOf: root.appendingPathComponent("app/main.swift"), encoding: .utf8)
    let pattern = #""((?:[^"\\]|\\.)*)""#
    let regex = try NSRegularExpression(pattern: pattern)
    let ns = source as NSString
    var messages: [String] = []
    var seen = Set<String>()
    for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
        guard match.numberOfRanges > 1 else { continue }
        let raw = ns.substring(with: match.range(at: 1))
        guard !raw.contains("\\(") else { continue }
        let decoded = raw
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\\"", with: "\"")
        guard decoded.count >= 4, decoded.contains(" "), !decoded.contains("\\") else { continue }
        guard !decoded.hasPrefix("local."), !decoded.contains("://") else { continue }
        if seen.insert(decoded).inserted {
            messages.append(decoded)
        }
    }
    return messages
}

private func stateWithMessage(_ base: CapsuleViewState, _ message: String) -> CapsuleViewState {
    CapsuleViewState(
        state: base.state,
        phase: base.phase,
        expandedTextMode: base.expandedTextMode,
        isVisible: base.isVisible,
        elapsedMilliseconds: base.elapsedMilliseconds,
        totalMilliseconds: base.totalMilliseconds,
        text: base.text,
        spokenWordRange: base.spokenWordRange,
        cursor: base.cursor,
        selection: base.selection,
        message: message,
        enabledControls: base.enabledControls,
        canUndo: base.canUndo,
        canRedo: base.canRedo,
        destinationLabel: base.destinationLabel
    )
}

@MainActor
@Test func everyMainSwiftMessageShowsAllGlyphsInEveryState() throws {
    AppKitTestHost.prepare()
    let messages = try messagesInMainSwift()
    #expect(messages.count > 20)
    #expect(messages.contains("Select text or type a draft."))
    let bases: [CapsuleViewState] = [
        CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker]),
        CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 3_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse]),
        CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 3_000, totalMilliseconds: 20_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek]),
        CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]),
        CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]),
    ]
    let view = Fixtures.view()
    for message in messages {
        for base in bases {
            let state = stateWithMessage(base, message)
            view.update(state)
            let label = view.messageLabel
            #expect(!label.isHidden)
            #expect(label.stringValue == message)
            let layout = try #require(CapsuleLayout.messageLayout(for: state))
            #expect(layout.lineCount <= 3, "too many lines for \(message)")
            #expect(layout.cardWidth <= 360, "too wide for \(message)")
            let layoutManager = NSLayoutManager()
            let storage = NSTextStorage(string: message, attributes: [.font: label.font ?? CapsuleTextStyle.messageFont()])
            let containerWidth = max(1, label.bounds.width - 4)
            let containerHeight = max(1, label.bounds.height)
            let container = NSTextContainer(size: NSSize(width: containerWidth, height: containerHeight))
            container.lineFragmentPadding = 0
            container.lineBreakMode = .byWordWrapping
            layoutManager.addTextContainer(container)
            storage.addLayoutManager(layoutManager)
            layoutManager.ensureLayout(for: container)
            let full = layoutManager.glyphRange(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
            let visible = layoutManager.glyphRange(forBoundingRect: NSRect(origin: .zero, size: container.size), in: container)
            #expect(
                visible.location == full.location && NSMaxRange(visible) == NSMaxRange(full),
                "clipped message in \(base.state): \(message); visible \(visible) of \(full); frame \(label.frame)"
            )
        }
    }
}
