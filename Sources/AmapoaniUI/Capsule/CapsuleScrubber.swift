import AppKit
import Foundation

@MainActor
public final class CapsuleScrubberView: NSControl {
    public var onSeek: ((UInt64) -> Void)?
    public var palette: CapsulePalette {
        didSet {
            if oldValue != palette { needsDisplay = true }
        }
    }
    public var clipsBottomCorners: Bool = true {
        didSet {
            if oldValue != clipsBottomCorners { needsDisplay = true }
        }
    }
    public private(set) var elapsedMilliseconds: UInt64
    public private(set) var totalMilliseconds: UInt64
    private var isHovered = false
    private var isDragging = false
    private var trackingArea: NSTrackingArea?

    public override init(frame frameRect: NSRect) {
        palette = CapsulePalette(appearance: CapsuleAppearance())
        elapsedMilliseconds = 0
        totalMilliseconds = 0
        super.init(frame: frameRect)
        focusRingType = .none
        setAccessibilityRole(.slider)
        setAccessibilityElement(true)
        setAccessibilityLabel("Playback position")
        setAccessibilityHelp("Drag or use the arrow keys to seek")
    }

    public convenience init() {
        self.init(frame: NSRect(x: 0, y: 0, width: 100, height: CapsuleMetrics.progressHeight))
    }

    public required init?(coder: NSCoder) {
        nil
    }

    public func update(elapsedMilliseconds: UInt64, totalMilliseconds: UInt64, enabled: Bool, palette: CapsulePalette) {
        let changed = self.elapsedMilliseconds != elapsedMilliseconds || self.totalMilliseconds != totalMilliseconds
            || isEnabled != enabled || self.palette != palette
        self.elapsedMilliseconds = elapsedMilliseconds
        self.totalMilliseconds = totalMilliseconds
        self.palette = palette
        self.isEnabled = enabled
        setAccessibilityEnabled(enabled)
        if changed {
            setAccessibilityValue(accessibilityValueText())
            needsDisplay = true
        }
    }

    public func seek(atFraction fraction: Double) {
        guard isEnabled, totalMilliseconds > 0, fraction.isFinite else { return }
        let clamped = min(max(fraction, 0), 1)
        let milliseconds = UInt64((Double(totalMilliseconds) * clamped).rounded())
        onSeek?(milliseconds)
    }

    public func seekBy(milliseconds delta: Int64) {
        guard isEnabled, totalMilliseconds > 0 else { return }
        let current = min(elapsedMilliseconds, totalMilliseconds)
        let target: UInt64
        if delta >= 0 {
            let room = totalMilliseconds - current
            target = current + min(UInt64(clamping: delta), room)
        } else {
            let back: UInt64
            if delta == Int64.min {
                back = UInt64(Int64.max) + 1
            } else {
                back = UInt64(-delta)
            }
            target = current > back ? current - back : 0
        }
        onSeek?(target)
    }

    public override var acceptsFirstResponder: Bool {
        true
    }

    public override var needsPanelToBecomeKey: Bool {
        false
    }

    public override var isFlipped: Bool {
        true
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        if !isDragging { needsDisplay = true }
    }

    public override func mouseDown(with event: NSEvent) {
        guard isEnabled, totalMilliseconds > 0 else { return }
        isDragging = true
        isHovered = true
        needsDisplay = true
        seek(atPoint: convert(event.locationInWindow, from: nil))
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        seek(atPoint: convert(event.locationInWindow, from: nil))
    }

    public override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        seek(atPoint: convert(event.locationInWindow, from: nil))
        isDragging = false
        isHovered = bounds.contains(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    private func seek(atPoint point: NSPoint) {
        guard bounds.width > 0 else { return }
        seek(atFraction: Double(point.x / bounds.width))
    }

    public override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123:
            seekBy(milliseconds: -5_000)
        case 124:
            seekBy(milliseconds: 5_000)
        default:
            super.keyDown(with: event)
        }
    }

    private func accessibilityValueText() -> String {
        "\(Self.time(elapsedMilliseconds)) of \(Self.time(totalMilliseconds))"
    }

    private static func time(_ milliseconds: UInt64) -> String {
        let seconds = milliseconds / 1_000
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    public override func accessibilityValue() -> Any? {
        accessibilityValueText()
    }

    public override func accessibilityMinValue() -> Any? {
        0
    }

    public override func accessibilityMaxValue() -> Any? {
        totalMilliseconds
    }

    public override func accessibilityPerformIncrement() -> Bool {
        guard isEnabled, totalMilliseconds > 0 else { return false }
        seekBy(milliseconds: 5_000)
        return true
    }

    public override func accessibilityPerformDecrement() -> Bool {
        guard isEnabled, totalMilliseconds > 0 else { return false }
        seekBy(milliseconds: -5_000)
        return true
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        if clipsBottomCorners {
            let clipRadius = max(0, CapsuleMetrics.cornerRadius - CapsuleMetrics.borderWidth)
            NSBezierPath(roundedRect: bounds, xRadius: clipRadius, yRadius: clipRadius).addClip()
        }
        let progress: Double = totalMilliseconds > 0
            ? min(max(Double(min(elapsedMilliseconds, totalMilliseconds)) / Double(totalMilliseconds), 0), 1)
            : 0
        let height = isHovered || isDragging ? CapsuleMetrics.progressHoverTrackHeight : CapsuleMetrics.progressTrackHeight
        let trackRect = NSRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
        palette.blueTrack.nsColor.setFill()
        trackRect.fill()
        if progress > 0 {
            let fillRect = NSRect(x: 0, y: trackRect.minY, width: bounds.width * CGFloat(progress), height: height)
            palette.blue.nsColor.setFill()
            fillRect.fill()
        }
        if isHovered || isDragging {
            let center = NSPoint(x: bounds.width * CGFloat(progress), y: bounds.height - height / 2)
            let ringRadius: CGFloat = CapsuleMetrics.progressDotDiameter / 2 + 1.5
            palette.background.nsColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2)).fill()
            palette.blue.nsColor.setFill()
            let dotRadius = CapsuleMetrics.progressDotDiameter / 2
            NSBezierPath(ovalIn: NSRect(x: center.x - dotRadius, y: center.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)).fill()
        }
    }
}
