import AmapoaniCore
import AmapoaniUI
import CoreGraphics
import Foundation
import Testing

private func expectInside(_ inner: CGRect, _ outer: CGRect, tolerance: CGFloat = 0.001) {
    #expect(inner.minX >= outer.minX - tolerance)
    #expect(inner.minY >= outer.minY - tolerance)
    #expect(inner.maxX <= outer.maxX + tolerance)
    #expect(inner.maxY <= outer.maxY + tolerance)
}

@Test func allFiveStatesMatchSpecifiedSizes() {
    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true)
    #expect(CapsuleLayout.size(for: idle) == CGSize(width: 116, height: 38))

    let compactDictation = CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true)
    #expect(CapsuleLayout.size(for: compactDictation) == CGSize(width: 210, height: 38))

    let expandedDictation = CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, text: "")
    #expect(CapsuleLayout.size(for: expandedDictation) == CGSize(width: 360, height: 103))

    let compactPlayback = CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true)
    #expect(CapsuleLayout.size(for: compactPlayback) == CGSize(width: 256, height: 38))

    let expandedText = CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true)
    #expect(CapsuleLayout.size(for: expandedText) == CGSize(width: 360, height: 2 + 72 + 1 + 36))
}

@Test func expandedDictationAutoGrowsBetweenMinAndMax() {
    let state = CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true)
    #expect(CapsuleLayout.size(for: state, measuredDictationTextHeight: 20).height == 103)
    #expect(CapsuleLayout.size(for: state, measuredDictationTextHeight: 120).height == 159)
    #expect(CapsuleLayout.size(for: state, measuredDictationTextHeight: 400).height == 299)
    #expect(CapsuleLayout.dictationTextHeight(for: state, measuredContentHeight: 20) == 64)
    #expect(CapsuleLayout.dictationTextHeight(for: state, measuredContentHeight: 120) == 120)
    #expect(CapsuleLayout.dictationTextHeight(for: state, measuredContentHeight: 400) == 260)
}

@Test func messageLineAddsHeightQuietly() {
    let message = "Transcription failed after retrying."
    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, message: message)
    #expect(CapsuleLayout.messageLineVisible(for: idle))
    let idleLayout = CapsuleLayout.messageLayout(for: idle)
    #expect(idleLayout != nil)
    #expect(abs(CapsuleLayout.size(for: idle).width - (idleLayout?.cardWidth ?? 0)) < 0.001)
    #expect(CapsuleLayout.size(for: idle).width > CapsuleMetrics.idleWidth)
    #expect(CapsuleLayout.size(for: idle).width <= 360)
    #expect(CapsuleLayout.size(for: idle).height == 59)

    let expanded = CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, message: message)
    #expect(abs(CapsuleLayout.size(for: expanded).height - (2 + 72 + 20 + 1 + 36)) < 0.001)
    #expect(CapsuleLayout.size(for: expanded).width == 360)

    let empty = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, message: "")
    #expect(!CapsuleLayout.messageLineVisible(for: empty))
    #expect(CapsuleLayout.size(for: empty).height == 38)
}

@Test func bottomEdgeDoesNotMoveOnExpandAndCollapse() {
    let screen = Fixtures.screen(width: 1440, height: 900)
    let visible = screen.visibleFrame
    let anchor = CGPoint(x: visible.midX - 180, y: 220)
    let compact = CapsuleLayout.size(for: CapsuleViewState(state: .idle, phase: .idle, isVisible: true))
    let expanded = CGSize(width: 360, height: 299)

    let compactLayout = CapsulePlacement.place(anchor: anchor, position: .bottomCenter, size: compact, screens: [screen])
    let expandedLayout = CapsulePlacement.place(anchor: anchor, position: .bottomCenter, size: expanded, screens: [screen])
    let collapsedAgain = CapsulePlacement.place(anchor: anchor, position: .bottomCenter, size: compact, screens: [screen])

    #expect(compactLayout != nil)
    #expect(expandedLayout != nil)
    #expect(collapsedAgain != nil)
    #expect(compactLayout?.visibleFrame.minY == anchor.y)
    #expect(expandedLayout?.visibleFrame.minY == anchor.y)
    #expect(expandedLayout?.visibleFrame.maxY == anchor.y + expanded.height)
    #expect(expandedLayout?.movedDown == 0)
    #expect(collapsedAgain?.visibleFrame.minY == compactLayout?.visibleFrame.minY)
    #expect(compactLayout?.panelFrame == compactLayout?.visibleFrame.insetBy(dx: -CapsuleMetrics.shadowInset, dy: -CapsuleMetrics.shadowInset))
}

@Test func automaticExpandsDownwardWhenNoRoomAboveAndReturns() {
    let screen = Fixtures.screen(width: 1440, height: 900)
    let anchor = CGPoint(x: 200, y: 800)
    let compact = CGSize(width: 360, height: 38)
    let expanded = CGSize(width: 360, height: 300)
    let compactLayout = CapsulePlacement.place(anchor: anchor, position: .topLeft, size: compact, screens: [screen])
    let expandedLayout = CapsulePlacement.place(anchor: anchor, position: .topLeft, size: expanded, preferredExpansion: .automatic, screens: [screen])
    let collapsedAgain = CapsulePlacement.place(anchor: anchor, position: .topLeft, size: compact, screens: [screen])

    #expect(compactLayout?.visibleFrame.minY == anchor.y)
    #expect(expandedLayout?.expansion == .downward)
    #expect(expandedLayout?.visibleFrame.maxY == anchor.y + CapsuleMetrics.compactHeight)
    #expect(expandedLayout?.visibleFrame.minY == anchor.y + CapsuleMetrics.compactHeight - expanded.height)
    #expect(expandedLayout?.movedDown == 0)
    #expect(expandedLayout?.anchor == anchor)
    #expect(collapsedAgain?.visibleFrame.minY == anchor.y)
    #expect(collapsedAgain?.movedDown == 0)

    let tiny = CapsuleScreen(frame: CGRect(x: 0, y: 0, width: 500, height: 400), visibleFrame: CGRect(x: 0, y: 0, width: 500, height: 376))
    let tinyUsable = CapsulePlacement.usableRect(for: tiny)
    let middleAnchor = CGPoint(x: 60, y: tinyUsable.midY)
    let shifted = CapsulePlacement.place(anchor: middleAnchor, position: .topLeft, size: expanded, screens: [tiny])
    #expect(shifted != nil)
    if let shifted {
        expectInside(shifted.visibleFrame, tinyUsable)
        #expect(shifted.movedDown > 0)
    }
}

@Test func placementFollowsAllSixPositionSettings() {
    let screen = Fixtures.screen(width: 1440, height: 900)
    let visible = screen.visibleFrame
    let width: CGFloat = 116
    let height: CGFloat = 38
    let inset = CapsuleMetrics.positionInset

    let expected: [CapsulePosition: (CGFloat, CGFloat)] = [
        .topLeft: (visible.minX + inset, visible.maxY - inset - height),
        .topCenter: (visible.midX - width / 2, visible.maxY - inset - height),
        .topRight: (visible.maxX - inset - width, visible.maxY - inset - height),
        .bottomLeft: (visible.minX + inset, visible.minY + inset),
        .bottomCenter: (visible.midX - width / 2, visible.minY + inset),
        .bottomRight: (visible.maxX - inset - width, visible.minY + inset),
    ]
    for position in CapsulePosition.allCases {
        let anchor = CapsulePlacement.anchor(for: position, in: visible, width: width)
        let layout = CapsulePlacement.place(anchor: nil, position: position, size: CGSize(width: width, height: height), screens: [screen])
        let pair = expected[position]!
        #expect(abs(anchor.x - pair.0) < 0.001)
        #expect(abs(anchor.y - pair.1) < 0.001)
        #expect(layout != nil)
        guard let layout else { continue }
        #expect(abs(layout.visibleFrame.minX - pair.0) < 0.001)
        #expect(abs(layout.visibleFrame.minY - pair.1) < 0.001)
        expectInside(layout.visibleFrame, screen.visibleFrame)
    }
}

@Test func staysOnScreenForEveryEdgeScaleAndTinyDisplay() {
    let scales: [CGFloat] = [1, 1.25, 1.5, 2, 3]
    let screenSizes: [(CGFloat, CGFloat)] = [(320, 240), (768, 500), (1440, 900), (3840, 2160), (120, 80)]
    let sizes = [
        CGSize(width: 116, height: 38),
        CGSize(width: 210, height: 38),
        CGSize(width: 256, height: 38),
        CGSize(width: 360, height: 131),
        CGSize(width: 360, height: 299),
    ]
    for (screenWidth, screenHeight) in screenSizes {
        for scale in scales {
            let width = screenWidth * scale
            let height = screenHeight * scale
            let frame = CGRect(x: -width * 0.25, y: 40, width: width, height: height)
            let visible = CGRect(x: frame.minX + 24, y: frame.minY + 24, width: width - 48, height: height - 48)
            let screen = CapsuleScreen(frame: frame, visibleFrame: visible)
            let anchors = [
                CGPoint(x: visible.minX, y: visible.minY),
                CGPoint(x: visible.midX, y: visible.minY),
                CGPoint(x: visible.maxX, y: visible.maxY),
                CGPoint(x: visible.midX, y: visible.maxY - 38),
                CGPoint(x: visible.minX - 2000, y: visible.minY - 2000),
                CGPoint(x: visible.maxX + 2000, y: visible.maxY + 2000),
                CGPoint(x: CGFloat.nan, y: 10),
                CGPoint(x: CGFloat.infinity, y: 10),
            ]
            for size in sizes {
                for anchor in anchors {
                    let layout = CapsulePlacement.place(anchor: anchor, position: .bottomCenter, size: size, screens: [screen])
                    #expect(layout != nil)
                    guard let layout else { continue }
                    #expect(layout.visibleFrame.origin.x.isFinite)
                    #expect(layout.visibleFrame.origin.y.isFinite)
                    #expect(layout.visibleFrame.width > 0)
                    #expect(layout.visibleFrame.height > 0)
                    #expect(layout.visibleFrame.width <= size.width + 0.001)
                    #expect(layout.visibleFrame.height <= size.height + 0.001)
                    expectInside(layout.visibleFrame, screen.visibleFrame)
                }
            }
        }
    }
}

@Test func removedDisplayFallsBackToRemainingScreen() {
    let first = CapsuleScreen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
    let second = CapsuleScreen(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055))
    let anchorOnSecond = CGPoint(x: 2000, y: 300)
    let size131 = CGSize(width: 360, height: 131)
    let firstLayout = CapsulePlacement.place(anchor: anchorOnSecond, position: .bottomCenter, size: size131, screens: [first, second])
    #expect(firstLayout?.screenIndex == 1)

    let afterRemoval = CapsulePlacement.place(anchor: anchorOnSecond, position: .bottomCenter, size: size131, screens: [first])
    #expect(afterRemoval != nil)
    #expect(afterRemoval?.screenIndex == 0)
    #expect(afterRemoval?.anchor.x == first.visibleFrame.midX - 180)
    #expect(afterRemoval?.anchor.y == first.visibleFrame.minY + CapsuleMetrics.positionInset)
    if let afterRemoval {
        expectInside(afterRemoval.visibleFrame, first.visibleFrame)
    }

    let mouseFallback = CapsulePlacement.place(anchor: CGPoint(x: -5000, y: 300), position: .bottomRight, size: CGSize(width: 116, height: 38), screens: [first, second], mouseLocation: CGPoint(x: 2000, y: 300), mainIndex: 0)
    #expect(mouseFallback?.screenIndex == 1)
    if let mouseFallback {
        expectInside(mouseFallback.visibleFrame, second.visibleFrame)
    }

    let mainFallback = CapsulePlacement.place(anchor: CGPoint(x: -5000, y: 300), position: .bottomLeft, size: CGSize(width: 116, height: 38), screens: [first, second], mouseLocation: nil, mainIndex: 1)
    #expect(mainFallback?.screenIndex == 1)
    if let mainFallback {
        expectInside(mainFallback.visibleFrame, second.visibleFrame)
    }

    let firstFallback = CapsulePlacement.place(anchor: CGPoint(x: -5000, y: 300), position: .bottomLeft, size: CGSize(width: 116, height: 38), screens: [first, second], mouseLocation: nil, mainIndex: 99)
    #expect(firstFallback?.screenIndex == 0)
}

@MainActor
@Test func positionControllerDragsClampsAndSurvivesDisplayRemoval() {
    let first = CapsuleScreen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
    let second = CapsuleScreen(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055))
    var screens = [first, second]
    let controller = CapsulePlacementController(
        position: .bottomCenter,
        preferredExpansion: .automatic,
        screensProvider: { screens },
        mouseLocationProvider: { CGPoint(x: 100, y: 100) },
        mainScreenIndexProvider: { 0 }
    )
    let size = CGSize(width: 360, height: 131)
    let initial = controller.place(size: size)
    #expect(initial != nil)
    #expect(initial?.screenIndex == 0)
    if let initial {
        expectInside(initial.visibleFrame, first.visibleFrame)
        #expect(initial.movedDown == 0)
        #expect(controller.anchor == initial.anchor)
    }

    let dragged = controller.dragged(visibleFrame: CGRect(x: 200, y: 150, width: 360, height: 131), size: size)
    #expect(dragged?.anchor.x == 200)
    #expect(dragged?.anchor.y == 150)
    if let dragged {
        expectInside(dragged.visibleFrame, first.visibleFrame)
    }

    let offEdge = controller.dragged(visibleFrame: CGRect(x: -5000, y: -5000, width: 360, height: 131), size: size)
    #expect(offEdge != nil)
    if let offEdge {
        expectInside(offEdge.visibleFrame, first.visibleFrame)
        #expect(offEdge.visibleFrame.minX >= CapsulePlacement.usableRect(for: first).minX - 0.001)
        #expect(offEdge.visibleFrame.minY >= CapsulePlacement.usableRect(for: first).minY - 0.001)
    }

    let onSecond = controller.dragged(visibleFrame: CGRect(x: 1900, y: 200, width: 360, height: 131), size: size)
    #expect(onSecond?.screenIndex == 1)
    if let onSecond {
        expectInside(onSecond.visibleFrame, second.visibleFrame)
    }

    screens = [first]
    let afterRemoval = controller.screensChanged(size: size)
    #expect(afterRemoval != nil)
    #expect(afterRemoval?.screenIndex == 0)
    if let afterRemoval {
        expectInside(afterRemoval.visibleFrame, first.visibleFrame)
    }
    #expect(controller.lastLayout == afterRemoval)

    controller.resetAnchor()
    #expect(controller.anchor == nil)
    let afterReset = controller.place(size: size)
    #expect(afterReset != nil)
    if let afterReset {
        expectInside(afterReset.visibleFrame, first.visibleFrame)
    }
}

@Test func placementFailurePathsReturnNil() {
    let screen = Fixtures.screen()
    #expect(CapsulePlacement.place(anchor: .zero, position: .bottomCenter, size: CGSize(width: 116, height: 38), screens: []) == nil)
    #expect(CapsulePlacement.place(anchor: .zero, position: .bottomCenter, size: CGSize(width: 0, height: 38), screens: [screen]) == nil)
    #expect(CapsulePlacement.place(anchor: .zero, position: .bottomCenter, size: CGSize(width: 116, height: -1), screens: [screen]) == nil)
    #expect(CapsulePlacement.place(anchor: .zero, position: .bottomCenter, size: CGSize(width: CGFloat.nan, height: 38), screens: [screen]) == nil)
    #expect(CapsulePlacement.place(anchor: .zero, position: .bottomCenter, size: CGSize(width: 116, height: CGFloat.infinity), screens: [screen]) == nil)
    let emptyScreen = CapsuleScreen(frame: CGRect(x: 0, y: 0, width: 100, height: 100), visibleFrame: .zero)
    #expect(CapsulePlacement.place(anchor: .zero, position: .bottomCenter, size: CGSize(width: 116, height: 38), screens: [emptyScreen]) == nil)
    let negativeScreen = CapsuleScreen(frame: CGRect(x: 0, y: 0, width: 100, height: 100), visibleFrame: CGRect(x: 0, y: 0, width: -10, height: 100))
    #expect(CapsulePlacement.place(anchor: .zero, position: .bottomCenter, size: CGSize(width: 116, height: 38), screens: [negativeScreen]) == nil)
}
