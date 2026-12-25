import AmapoaniCore
import AmapoaniUI
import CoreGraphics
import Foundation
import Testing

private let tolerance: CGFloat = 0.001

private func barKeepsItsPlace(_ layout: CapsuleLayoutResult, anchor: CGPoint) -> Bool {
    abs(layout.visibleFrame.minY - anchor.y) < tolerance
        || abs(layout.visibleFrame.maxY - (anchor.y + CapsuleMetrics.compactHeight)) < tolerance
}

@MainActor
@Test func preferredDownwardGrowsBelowTheBarWithoutMovingIt() {
    let screen = Fixtures.screen()
    let controller = CapsulePlacementController(
        position: .bottomCenter,
        preferredExpansion: .downward,
        screensProvider: { [screen] },
        mouseLocationProvider: { CGPoint(x: 100, y: 100) },
        mainScreenIndexProvider: { 0 }
    )
    let anchor = CGPoint(x: 300, y: 400)
    controller.setAnchor(anchor)

    let compact = controller.place(size: CGSize(width: 116, height: 38))
    #expect(compact?.visibleFrame.minY == anchor.y)

    let expanded = controller.place(size: CGSize(width: 360, height: 299))
    #expect(expanded?.visibleFrame.maxY == anchor.y + CapsuleMetrics.compactHeight)
    #expect(expanded?.visibleFrame.minY == anchor.y + CapsuleMetrics.compactHeight - 299)

    let collapsed = controller.place(size: CGSize(width: 116, height: 38))
    #expect(collapsed?.visibleFrame.minY == anchor.y)
}

@MainActor
@Test func automaticKeepsTheBarInPlaceAndEveryDirectionStaysOnScreen() {
    let first = CapsuleScreen(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)
    )
    let second = CapsuleScreen(
        frame: CGRect(x: 1440, y: -200, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 1440, y: -200, width: 1920, height: 1055)
    )
    let sizes = [
        CGSize(width: 116, height: 38),
        CGSize(width: 360, height: 103),
        CGSize(width: 360, height: 159),
        CGSize(width: 360, height: 299),
    ]
    for screen in [first, second] {
        let usable = CapsulePlacement.usableRect(for: screen)
        let anchors = [
            CGPoint(x: usable.midX, y: usable.midY),
            CGPoint(x: usable.minX + 1, y: usable.minY + 1),
            CGPoint(x: usable.midX, y: usable.maxY - 100),
            CGPoint(x: usable.maxX - 1, y: usable.midY),
            CGPoint(x: usable.minX + 1, y: usable.maxY - 100),
        ]
        for expansion in CapsuleExpansion.allCases {
            for anchor in anchors {
                let controller = CapsulePlacementController(
                    position: .bottomCenter,
                    preferredExpansion: expansion,
                    screensProvider: { [screen] },
                    mouseLocationProvider: { anchor },
                    mainScreenIndexProvider: { 0 }
                )
                controller.setAnchor(anchor)
                for size in sizes {
                    guard let layout = controller.place(size: size) else {
                        #expect(Bool(false), "no layout for \(size) on \(screen.frame)")
                        continue
                    }
                    if expansion == .automatic {
                        #expect(barKeepsItsPlace(layout, anchor: anchor))
                    } else {
                        #expect(layout.expansion == expansion)
                    }
                    #expect(layout.visibleFrame.minY >= usable.minY - tolerance)
                    #expect(layout.visibleFrame.maxY <= usable.maxY + tolerance)
                    #expect(layout.visibleFrame.minX >= usable.minX - tolerance)
                    #expect(layout.visibleFrame.maxX <= usable.maxX + tolerance)
                }
            }
        }
    }
}

@MainActor
@Test func explicitDirectionMovesJustEnoughToFit() {
    let screen = Fixtures.screen()
    let usable = CapsulePlacement.usableRect(for: screen)
    let expanded = CGSize(width: 360, height: 299)

    let upward = CapsulePlacementController(
        position: .bottomCenter,
        preferredExpansion: .upward,
        screensProvider: { [screen] },
        mouseLocationProvider: { CGPoint(x: 100, y: 100) },
        mainScreenIndexProvider: { 0 }
    )
    let highAnchor = CGPoint(x: usable.midX, y: usable.maxY - 100)
    upward.setAnchor(highAnchor)
    let high = upward.place(size: expanded)
    #expect(high?.expansion == .upward)
    #expect(high?.visibleFrame.maxY == usable.maxY)

    let downward = CapsulePlacementController(
        position: .bottomCenter,
        preferredExpansion: .downward,
        screensProvider: { [screen] },
        mouseLocationProvider: { CGPoint(x: 100, y: 100) },
        mainScreenIndexProvider: { 0 }
    )
    let lowAnchor = CGPoint(x: usable.midX, y: usable.minY + 10)
    downward.setAnchor(lowAnchor)
    let low = downward.place(size: expanded)
    #expect(low?.expansion == .downward)
    #expect(low?.visibleFrame.minY == usable.minY)
}

@MainActor
@Test func storedSettingChoosesTheDirection() {
    let isolated = IsolatedDefaults()
    isolated.defaults.set(CapsuleExpansion.downward.rawValue, forKey: PreferenceKey.capsuleExpansion)
    let preferences = Preferences(defaults: isolated.defaults)
    #expect(preferences.capsuleExpansion == .downward)

    let screen = Fixtures.screen()
    let controller = CapsulePlacementController(
        position: .bottomCenter,
        preferredExpansion: preferences.capsuleExpansion,
        screensProvider: { [screen] },
        mouseLocationProvider: { CGPoint(x: 100, y: 100) },
        mainScreenIndexProvider: { 0 }
    )
    let anchor = CGPoint(x: 300, y: 400)
    controller.setAnchor(anchor)
    let expanded = controller.place(size: CGSize(width: 360, height: 299))
    #expect(expanded?.visibleFrame.maxY == anchor.y + CapsuleMetrics.compactHeight)

    isolated.defaults.set(CapsuleExpansion.upward.rawValue, forKey: PreferenceKey.capsuleExpansion)
    let upwardPreferences = Preferences(defaults: isolated.defaults)
    #expect(upwardPreferences.capsuleExpansion == .upward)
    controller.preferredExpansion = upwardPreferences.capsuleExpansion
    controller.setAnchor(anchor)
    let upward = controller.place(size: CGSize(width: 360, height: 299))
    #expect(upward?.visibleFrame.minY == anchor.y)
}
