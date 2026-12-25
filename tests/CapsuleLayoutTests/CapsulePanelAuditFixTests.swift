import AppKit
import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniUI

@MainActor
@Test func capsulePanelReleaseKeyboardDoesNotCrashAndPreservesFocusPolicy() {
    let panel = CapsulePanel()
    panel.allowsNonEditingKeyFocus = true
    panel.update(CapsuleViewState(
        state: .expandedText,
        phase: .idle,
        isVisible: true,
        text: "Hello",
        enabledControls: [.expandCollapse, .textEditor, .copy, .clear, .playPause]
    ))
    #expect(panel.allowsKeyFocus)
    panel.releaseKeyboard()
    #expect(!panel.isKeyWindow)
    #expect(panel.allowsKeyFocus)
    panel.endInlineEditing()
    #expect(!panel.isKeyWindow)
}
