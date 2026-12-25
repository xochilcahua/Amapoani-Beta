import AppKit
import AmapoaniCore
@testable import AmapoaniUI
import Testing

@Suite("Keyboard release audit")
@MainActor
struct KeyboardReleaseAuditTests {
    @Test("Releasing the keyboard on a hidden panel leaves it hidden and able to focus")
    func releaseOnHiddenPanelIsHarmless() {
        AppKitTestHost.prepare()
        let panel = CapsulePanel()
        let editing = CapsuleViewState(
            state: .expandedText,
            phase: .idle,
            expandedTextMode: .draft,
            isVisible: true,
            text: "Draft",
            enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor])
        panel.update(editing)
        #expect(panel.allowsKeyFocus)

        panel.releaseKeyboard()

        #expect(!panel.isVisible)
        #expect(!panel.isKeyWindow)
        #expect(panel.allowsKeyFocus)
    }
}
