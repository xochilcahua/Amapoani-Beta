import AmapoaniCore
import AmapoaniUI
import Foundation
import Testing

@MainActor
@Test func contractTypesAreAvailable() {
    let screen = CapsuleScreen(frame: CGRect(x: 0, y: 0, width: 100, height: 100), visibleFrame: CGRect(x: 0, y: 0, width: 100, height: 80))
    #expect(screen.frame.width == 100)
    #expect(CapsuleMenuCommand.settings == CapsuleMenuCommand.settings)
    let _ = CapsulePalette.palette(for: CapsuleAppearance())
    let _ = CapsuleView()
    let _ = CapsulePanel()
    let _ = CapsuleSnapshotError.renderFailed
}
