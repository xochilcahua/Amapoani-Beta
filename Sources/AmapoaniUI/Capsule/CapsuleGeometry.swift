import AppKit
import AmapoaniCore
import Foundation

public struct CapsuleScreen: Equatable, Sendable {
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }

    public static func current() -> [CapsuleScreen] {
        NSScreen.screens.map { CapsuleScreen(frame: $0.frame, visibleFrame: $0.visibleFrame) }
    }

    public static func mainIndex(of screens: [CapsuleScreen] = CapsuleScreen.current()) -> Int? {
        guard let main = NSScreen.main else { return nil }
        return screens.firstIndex { $0.frame == main.frame }
    }
}

public enum CapsuleMetrics {
    public static let borderWidth: CGFloat = 1
    public static let cornerRadius: CGFloat = 6
    public static let compactHeight: CGFloat = 38
    public static let rowHeight: CGFloat = 36
    public static let iconButtonSize: CGFloat = 28
    public static let iconSize: CGFloat = 16
    public static let iconStrokeWidth: CGFloat = 1.6
    public static let buttonRadius: CGFloat = 4
    public static let dividerHeight: CGFloat = 1
    public static let idleWidth: CGFloat = 116
    public static let compactDictationWidth: CGFloat = 210
    public static let compactPlaybackWidth: CGFloat = 256
    public static let expandedWidth: CGFloat = 360
    public static let expandedTextHeight: CGFloat = 92
    public static let expandedTextMinHeight: CGFloat = 72
    public static let expandedTextMaxHeight: CGFloat = 108
    public static let dictationTextMinHeight: CGFloat = 64
    public static let dictationTextMaxHeight: CGFloat = 260
    public static let textHorizontalInset: CGFloat = 14
    public static let textVerticalInset: CGFloat = 10
    public static let messageLineHeight: CGFloat = 20
    public static let shadowInset: CGFloat = 16
    public static let positionInset: CGFloat = 24
    public static let progressHeight: CGFloat = 10
    public static let progressTrackHeight: CGFloat = 2
    public static let progressHoverTrackHeight: CGFloat = 4
    public static let progressDotDiameter: CGFloat = 9
    public static let scrollBarWidth: CGFloat = 4
    public static let tallestHeight: CGFloat = 2 * borderWidth + dictationTextMaxHeight
        + messageLineHeight + dividerHeight + rowHeight
    public static let baseScale: CGFloat = 1.15
    public static let followAlongUserScrollGrace: TimeInterval = 3
}

public struct CapsuleMessageLayout: Equatable, Sendable {
    public let text: String
    public let cardWidth: CGFloat
    public let labelWidth: CGFloat
    public let textWidth: CGFloat
    public let blockHeight: CGFloat
    public let textHeight: CGFloat
    public let lineCount: Int
    public let fontSize: CGFloat

    public init(text: String, cardWidth: CGFloat, labelWidth: CGFloat, textWidth: CGFloat, blockHeight: CGFloat, textHeight: CGFloat, lineCount: Int, fontSize: CGFloat) {
        self.text = text
        self.cardWidth = cardWidth
        self.labelWidth = labelWidth
        self.textWidth = textWidth
        self.blockHeight = blockHeight
        self.textHeight = textHeight
        self.lineCount = lineCount
        self.fontSize = fontSize
    }
}

public enum CapsuleScale {
    public static func requested(percent: Int) -> CGFloat {
        CapsuleMetrics.baseScale * CGFloat(percent) / 100
    }

    public static func fitting(_ scale: CGFloat, screens: [CapsuleScreen]) -> CGFloat {
        let limits = screens.map { screen -> CGFloat in
            let usable = CapsulePlacement.usableRect(for: screen)
            return min(usable.width / CapsuleMetrics.expandedWidth, usable.height / CapsuleMetrics.tallestHeight)
        }.filter { $0 > 0 }
        guard let limit = limits.min() else { return scale }
        return min(scale, limit)
    }
}

public enum CapsuleLayout {
    public static func messageLineVisible(for state: CapsuleViewState) -> Bool {
        !state.message.isEmpty
    }

    public static func messageLayout(for state: CapsuleViewState) -> CapsuleMessageLayout? {
        let message = state.message
        guard !message.isEmpty else { return nil }
        let maxCardWidth = CapsuleMetrics.expandedWidth
        let baseWidth = width(for: state)
        let leftInset = horizontalInset(for: state)
        let chrome = 2 * CapsuleMetrics.borderWidth + leftInset + 2 * CapsuleMetrics.textHorizontalInset
        let cellPadding = CapsuleTextStyle.messageCellHorizontalPadding
        let singleFont = CapsuleTextStyle.messageFont(size: CapsuleTextStyle.messageFontSize)
        let singleWidth = CapsuleTextStyle.singleLineWidth(message, font: singleFont)
        let cardWidth = min(maxCardWidth, max(baseWidth, singleWidth + chrome + cellPadding))
        let labelWidth = max(1, cardWidth - chrome)
        let textWidth = max(1, labelWidth - cellPadding)
        var fontSize = CapsuleTextStyle.messageFontSize
        var font = singleFont
        var rawHeight = CapsuleTextStyle.measuredTextHeight(message, width: textWidth, font: font)
        var lines = CapsuleTextStyle.lineCount(textHeight: rawHeight, font: font)
        var textHeight = CapsuleTextStyle.labelHeight(lines: lines, font: font)
        if lines > CapsuleTextStyle.maximumMessageLines {
            for candidate in stride(from: fontSize - 0.5, through: 8, by: -0.5) {
                let candidateFont = CapsuleTextStyle.messageFont(size: candidate)
                let candidateRaw = CapsuleTextStyle.measuredTextHeight(message, width: textWidth, font: candidateFont)
                let candidateLines = CapsuleTextStyle.lineCount(textHeight: candidateRaw, font: candidateFont)
                let candidateHeight = CapsuleTextStyle.labelHeight(lines: candidateLines, font: candidateFont)
                fontSize = candidate
                font = candidateFont
                rawHeight = candidateRaw
                lines = candidateLines
                textHeight = candidateHeight
                if candidateLines <= CapsuleTextStyle.maximumMessageLines {
                    break
                }
            }
        }
        let blockHeight = max(CapsuleMetrics.messageLineHeight, textHeight + 6)
        return CapsuleMessageLayout(
            text: message,
            cardWidth: cardWidth,
            labelWidth: labelWidth,
            textWidth: textWidth,
            blockHeight: blockHeight,
            textHeight: textHeight,
            lineCount: lines,
            fontSize: fontSize
        )
    }

    public static func expandedTextHeight(for state: CapsuleViewState) -> CGFloat {
        let width = width(for: state) - 2 * CapsuleMetrics.borderWidth - horizontalInset(for: state) - 2 * CapsuleMetrics.textHorizontalInset
        let measured = CapsuleTextStyle.measuredTextHeight(
            state.text,
            width: width,
            font: CapsuleTextStyle.bodyFont(),
            paragraphStyle: CapsuleTextStyle.bodyParagraphStyle()
        ) + 2 * CapsuleMetrics.textVerticalInset
        return min(max(measured, CapsuleMetrics.expandedTextMinHeight), CapsuleMetrics.expandedTextMaxHeight)
    }

    public static func horizontalInset(for state: CapsuleViewState) -> CGFloat {
        state.state == .expandedDictation ? 3 : 0
    }

    public static func hasDivider(for state: CapsuleViewState) -> Bool {
        state.state == .expandedText || state.state == .expandedDictation || messageLineVisible(for: state)
    }

    public static func dictationTextHeight(for state: CapsuleViewState, measuredContentHeight: CGFloat) -> CGFloat {
        let minHeight = CapsuleMetrics.dictationTextMinHeight
        let maxHeight = CapsuleMetrics.dictationTextMaxHeight
        guard measuredContentHeight.isFinite else { return minHeight }
        return min(max(measuredContentHeight, minHeight), maxHeight)
    }

    public static func width(for state: CapsuleViewState) -> CGFloat {
        switch state.state {
        case .idle: return CapsuleMetrics.idleWidth
        case .compactDictation: return CapsuleMetrics.compactDictationWidth
        case .compactPlayback: return CapsuleMetrics.compactPlaybackWidth
        case .expandedDictation, .expandedText: return CapsuleMetrics.expandedWidth
        }
    }

    public static func size(for state: CapsuleViewState, measuredDictationTextHeight: CGFloat? = nil) -> CGSize {
        let messageInfo = messageLayout(for: state)
        let width = messageInfo?.cardWidth ?? width(for: state)
        let message = messageInfo?.blockHeight ?? 0
        let border = CapsuleMetrics.borderWidth
        switch state.state {
        case .idle, .compactDictation, .compactPlayback:
            let divider = message > 0 ? CapsuleMetrics.dividerHeight : 0
            return CGSize(width: width, height: CapsuleMetrics.compactHeight + message + divider)
        case .expandedDictation:
            let textHeight = dictationTextHeight(for: state, measuredContentHeight: measuredDictationTextHeight ?? CapsuleMetrics.dictationTextMinHeight)
            return CGSize(
                width: width,
                height: border * 2 + textHeight + message + CapsuleMetrics.dividerHeight + CapsuleMetrics.rowHeight
            )
        case .expandedText:
            let textHeight = expandedTextHeight(for: state)
            return CGSize(
                width: width,
                height: border * 2 + textHeight + message + CapsuleMetrics.dividerHeight + CapsuleMetrics.rowHeight
            )
        }
    }
}

public struct CapsuleLayoutResult: Equatable, Sendable {
    public let visibleFrame: CGRect
    public let panelFrame: CGRect
    public let anchor: CGPoint
    public let screenIndex: Int?
    public let movedDown: CGFloat
    public let expansion: CapsuleExpansion

    public init(
        visibleFrame: CGRect,
        panelFrame: CGRect,
        anchor: CGPoint,
        screenIndex: Int?,
        movedDown: CGFloat,
        expansion: CapsuleExpansion = .upward
    ) {
        self.visibleFrame = visibleFrame
        self.panelFrame = panelFrame
        self.anchor = anchor
        self.screenIndex = screenIndex
        self.movedDown = movedDown
        self.expansion = expansion
    }
}

public enum CapsulePlacement {
    public static let screenInset: CGFloat = CapsuleMetrics.positionInset

    public static func anchor(for position: CapsulePosition, in visibleFrame: CGRect, width: CGFloat, compactHeight: CGFloat = CapsuleMetrics.compactHeight) -> CGPoint {
        let inset = CapsuleMetrics.positionInset
        let x: CGFloat
        switch position {
        case .topLeft, .bottomLeft: x = visibleFrame.minX + inset
        case .topCenter, .bottomCenter: x = visibleFrame.midX - width / 2
        case .topRight, .bottomRight: x = visibleFrame.maxX - inset - width
        }
        let isTop = position.rawValue <= CapsulePosition.topRight.rawValue
        let y = isTop ? visibleFrame.maxY - inset - compactHeight : visibleFrame.minY + inset
        return CGPoint(x: x, y: y)
    }

    public static func usableRect(for screen: CapsuleScreen) -> CGRect {
        let visible = screen.visibleFrame
        guard visible.size.width > 0, visible.size.height > 0,
              visible.origin.x.isFinite, visible.origin.y.isFinite,
              visible.size.width.isFinite, visible.size.height.isFinite else {
            return .zero
        }
        let inset = CapsuleMetrics.shadowInset
        if visible.size.width > inset * 2, visible.size.height > inset * 2 {
            return CGRect(
                x: visible.origin.x + inset,
                y: visible.origin.y + inset,
                width: visible.size.width - inset * 2,
                height: visible.size.height - inset * 2
            )
        }
        return visible
    }

    public static func screenIndex(containing point: CGPoint, in screens: [CapsuleScreen]) -> Int? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return screens.firstIndex { $0.frame.contains(point) }
    }

    public static func resolveScreenIndex(anchor: CGPoint?, screens: [CapsuleScreen], mouseLocation: CGPoint?, mainIndex: Int?) -> Int? {
        if let anchor, let index = screenIndex(containing: anchor, in: screens) {
            return index
        }
        if let mouseLocation, let index = screenIndex(containing: mouseLocation, in: screens) {
            return index
        }
        if let mainIndex, screens.indices.contains(mainIndex) {
            return mainIndex
        }
        return screens.isEmpty ? nil : 0
    }

    public static func place(
        anchor: CGPoint?,
        position: CapsulePosition,
        size: CGSize,
        anchorWidth: CGFloat? = nil,
        preferredExpansion: CapsuleExpansion = .upward,
        scale: CGFloat = 1,
        screens: [CapsuleScreen],
        mouseLocation: CGPoint? = nil,
        mainIndex: Int? = nil
    ) -> CapsuleLayoutResult? {
        guard !screens.isEmpty else { return nil }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        guard let index = resolveScreenIndex(anchor: anchor, screens: screens, mouseLocation: mouseLocation, mainIndex: mainIndex),
              screens.indices.contains(index) else {
            return nil
        }
        let screen = screens[index]
        let usable = usableRect(for: screen)
        guard usable.width > 0, usable.height > 0 else { return nil }
        let width = min(size.width, usable.width)
        let height = min(size.height, usable.height)
        guard width > 0, height > 0 else { return nil }

        let positionAnchorWidth = anchorWidth.map { min(max($0, 1), usable.width) } ?? width
        let rawAnchor: CGPoint
        if let anchor, anchor.x.isFinite, anchor.y.isFinite, screen.frame.contains(anchor) {
            rawAnchor = anchor
        } else {
            rawAnchor = CapsulePlacement.anchor(for: position, in: screen.visibleFrame, width: positionAnchorWidth, compactHeight: CapsuleMetrics.compactHeight * scale)
        }

        let maxAnchorX = max(usable.minX, usable.maxX - positionAnchorWidth)
        let compact = min(CapsuleMetrics.compactHeight * scale, usable.height)
        let maxAnchorY = max(usable.minY, usable.maxY - compact)
        let clampedAnchor = CGPoint(
            x: min(max(rawAnchor.x, usable.minX), maxAnchorX),
            y: min(max(rawAnchor.y, usable.minY), maxAnchorY)
        )
        let maxFrameX = max(usable.minX, usable.maxX - width)
        let frameX: CGFloat
        if let anchorWidth {
            let baseWidth = min(max(anchorWidth, 1), usable.width)
            let centerX = clampedAnchor.x + baseWidth / 2
            frameX = min(max(centerX - width / 2, usable.minX), maxFrameX)
        } else {
            frameX = min(max(clampedAnchor.x, usable.minX), maxFrameX)
        }

        let barBottom = clampedAnchor.y
        let barTop = clampedAnchor.y + compact
        let roomAbove = usable.maxY - barTop
        let roomBelow = barBottom - usable.minY
        let resolvedExpansion: CapsuleExpansion
        switch preferredExpansion {
        case .upward, .downward:
            resolvedExpansion = preferredExpansion
        case .automatic:
            let tallest = max(height, CapsuleMetrics.tallestHeight * scale)
            resolvedExpansion = roomAbove >= tallest - compact || roomAbove >= roomBelow ? .upward : .downward
        }

        let desiredY = resolvedExpansion == .downward ? barTop - height : barBottom
        var y = desiredY
        if y + height > usable.maxY {
            y = usable.maxY - height
        }
        if y < usable.minY {
            y = usable.minY
        }
        let shifted = resolvedExpansion == .downward ? max(0, y - desiredY) : max(0, desiredY - y)
        let visibleFrame = CGRect(x: frameX, y: y, width: width, height: height)
        let panelFrame = visibleFrame.insetBy(dx: -CapsuleMetrics.shadowInset, dy: -CapsuleMetrics.shadowInset)
        return CapsuleLayoutResult(
            visibleFrame: visibleFrame,
            panelFrame: panelFrame,
            anchor: clampedAnchor,
            screenIndex: index,
            movedDown: shifted,
            expansion: resolvedExpansion
        )
    }

    public static func place(
        position: CapsulePosition,
        size: CGSize,
        anchorWidth: CGFloat? = nil,
        preferredExpansion: CapsuleExpansion = .upward,
        scale: CGFloat = 1,
        screens: [CapsuleScreen],
        mouseLocation: CGPoint? = nil,
        mainIndex: Int? = nil
    ) -> CapsuleLayoutResult? {
        place(
            anchor: nil,
            position: position,
            size: size,
            anchorWidth: anchorWidth,
            preferredExpansion: preferredExpansion,
            scale: scale,
            screens: screens,
            mouseLocation: mouseLocation,
            mainIndex: mainIndex
        )
    }
}

public enum CapsuleFocusPolicy {
    public static func showsTextEditor(_ state: CapsuleViewState) -> Bool {
        state.state == .expandedText || state.state == .expandedDictation
    }

    public static func textEditorIsEditable(_ state: CapsuleViewState) -> Bool {
        guard showsTextEditor(state) else { return false }
        return state.isEnabled(.textEditor)
    }

    public static func isInlineEditing(_ state: CapsuleViewState) -> Bool {
        textEditorIsEditable(state)
    }

    public static func allowsPanelKeyFocus(_ state: CapsuleViewState) -> Bool {
        textEditorIsEditable(state)
    }
}

@MainActor
public final class CapsulePlacementController {
    public var screensProvider: () -> [CapsuleScreen]
    public var mouseLocationProvider: () -> CGPoint?
    public var mainScreenIndexProvider: () -> Int?
    public var position: CapsulePosition
    public var preferredExpansion: CapsuleExpansion
    public var scale: CGFloat = 1
    public var compactHeight: CGFloat { CapsuleMetrics.compactHeight * scale }
    public private(set) var anchor: CGPoint?
    public private(set) var lastLayout: CapsuleLayoutResult?

    public init(
        position: CapsulePosition = .bottomCenter,
        preferredExpansion: CapsuleExpansion = .upward,
        screensProvider: @escaping () -> [CapsuleScreen] = { CapsuleScreen.current() },
        mouseLocationProvider: @escaping () -> CGPoint? = { NSEvent.mouseLocation },
        mainScreenIndexProvider: @escaping () -> Int? = { CapsuleScreen.mainIndex() }
    ) {
        self.position = position
        self.preferredExpansion = preferredExpansion
        self.screensProvider = screensProvider
        self.mouseLocationProvider = mouseLocationProvider
        self.mainScreenIndexProvider = mainScreenIndexProvider
    }

    public func resetAnchor() {
        anchor = nil
        lastLayout = nil
    }

    public func setAnchor(_ anchor: CGPoint?) {
        self.anchor = anchor
    }

    public func place(size: CGSize, anchorWidth: CGFloat? = nil) -> CapsuleLayoutResult? {
        let screens = screensProvider()
        guard !screens.isEmpty else {
            anchor = nil
            lastLayout = nil
            return nil
        }
        var candidate = anchor
        if let candidateAnchor = candidate {
            if !candidateAnchor.x.isFinite || !candidateAnchor.y.isFinite || CapsulePlacement.screenIndex(containing: candidateAnchor, in: screens) == nil {
                candidate = nil
            }
        }
        let result = CapsulePlacement.place(
            anchor: candidate,
            position: position,
            size: size,
            anchorWidth: anchorWidth,
            preferredExpansion: preferredExpansion,
            scale: scale,
            screens: screens,
            mouseLocation: mouseLocationProvider(),
            mainIndex: mainScreenIndexProvider()
        )
        guard let result else {
            anchor = nil
            lastLayout = nil
            return nil
        }
        if let candidate, let screenIndex = result.screenIndex, screens.indices.contains(screenIndex) {
            let usable = CapsulePlacement.usableRect(for: screens[screenIndex])
            anchor = usable.contains(candidate) ? candidate : result.anchor
        } else {
            anchor = result.anchor
        }
        lastLayout = result
        return result
    }

    public func dragged(visibleFrame: CGRect, size: CGSize, anchorWidth: CGFloat? = nil) -> CapsuleLayoutResult? {
        let baseWidth = anchorWidth ?? size.width
        let anchorY: CGFloat
        if lastLayout?.expansion == .downward {
            anchorY = visibleFrame.maxY - compactHeight
        } else {
            anchorY = visibleFrame.minY
        }
        anchor = CGPoint(x: visibleFrame.midX - baseWidth / 2, y: anchorY)
        return place(size: size, anchorWidth: anchorWidth)
    }

    public func screensChanged(size: CGSize, anchorWidth: CGFloat? = nil) -> CapsuleLayoutResult? {
        place(size: size, anchorWidth: anchorWidth)
    }
}
