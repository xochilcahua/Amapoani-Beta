import AppKit
import AmapoaniCore
import Foundation

public enum CapsuleButtonTone: Equatable, Sendable {
    case primary
    case muted
}

@MainActor
public final class CapsuleButton: NSControl {
    public var onActivate: (() -> Void)?
    public var kind: CapsuleIconKind {
        didSet {
            if oldValue != kind { invalidateDrawing() }
        }
    }
    public var palette: CapsulePalette {
        didSet {
            if oldValue != palette { invalidateDrawing() }
        }
    }
    public var tone: CapsuleButtonTone {
        didSet {
            if oldValue != tone { invalidateDrawing() }
        }
    }
    private(set) var invalidationCount = 0
    public private(set) var control: CapsuleControl?
    private var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?

    public override init(frame frameRect: NSRect) {
        kind = .microphone
        palette = CapsulePalette(appearance: CapsuleAppearance())
        tone = .primary
        control = nil
        super.init(frame: frameRect)
        configureBase()
    }

    public convenience init(control: CapsuleControl, kind: CapsuleIconKind, palette: CapsulePalette) {
        self.init(frame: NSRect(x: 0, y: 0, width: CapsuleMetrics.iconButtonSize, height: CapsuleMetrics.iconButtonSize))
        self.control = control
        self.kind = kind
        self.palette = palette
    }

    public required init?(coder: NSCoder) {
        nil
    }

    private func configureBase() {
        refusesFirstResponder = false
        focusRingType = .none
        setAccessibilityRole(.button)
        setAccessibilityElement(true)
        wantsLayer = false
    }

    public func configure(control: CapsuleControl?, kind: CapsuleIconKind, palette: CapsulePalette, label: String, help: String?, enabled: Bool) {
        let previousControl = self.control
        let previousKind = self.kind
        let previousPalette = self.palette
        let previousLabel = accessibilityLabel()
        let previousEnabled = isEnabled
        let previousHelp = accessibilityHelp()
        self.control = control
        self.kind = kind
        self.palette = palette
        self.isEnabled = enabled
        setAccessibilityLabel(label)
        setAccessibilityHelp(help)
        toolTip = help ?? label
        setAccessibilityEnabled(enabled)
        if previousControl != control || previousKind != kind || previousPalette != palette
            || previousLabel != label || previousEnabled != enabled || previousHelp != help {
            invalidateDrawing()
        }
    }

    private func invalidateDrawing() {
        invalidationCount += 1
        needsDisplay = true
    }

    public func performPress() {
        guard isEnabled, !isHidden else { return }
        onActivate?()
    }

    public override var needsPanelToBecomeKey: Bool {
        false
    }

    public override var acceptsFirstResponder: Bool {
        true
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
        if isEnabled { needsDisplay = true }
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    public override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        guard let window else {
            performPress()
            return
        }
        isPressed = true
        needsDisplay = true
        while true {
            guard let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) else {
                break
            }
            let point = convert(next.locationInWindow, from: nil)
            let inside = bounds.contains(point)
            isPressed = inside
            needsDisplay = true
            if next.type == .leftMouseUp {
                if inside { performPress() }
                break
            }
        }
        isPressed = false
        needsDisplay = true
    }

    public override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isEmpty, event.charactersIgnoringModifiers == " " || event.charactersIgnoringModifiers == "\r" {
            performPress()
            return
        }
        super.keyDown(with: event)
    }

    public override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !isHidden else { return false }
        performPress()
        return true
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        if isEnabled, isPressed || isHovered {
            let background = isPressed ? palette.active : palette.hover
            background.nsColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: CapsuleMetrics.buttonRadius, yRadius: CapsuleMetrics.buttonRadius).fill()
        }
        let iconColor: CapsuleColor
        if !isEnabled {
            iconColor = palette.mutedForeground.withAlpha(palette.disabledOpacity)
        } else if tone == .muted {
            iconColor = isHovered || isPressed ? palette.foreground : palette.mutedForeground
        } else {
            iconColor = palette.foreground
        }
        let iconSide = min(CapsuleMetrics.iconSize, min(bounds.width, bounds.height))
        let iconRect = NSRect(
            x: (bounds.width - iconSide) / 2,
            y: (bounds.height - iconSide) / 2,
            width: iconSide,
            height: iconSide
        )
        CapsuleIconDrawing.draw(kind, in: iconRect, color: iconColor)
        if window?.isKeyWindow == true, window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: CapsuleMetrics.buttonRadius + 1, yRadius: CapsuleMetrics.buttonRadius + 1)
            ring.lineWidth = 2
            ring.stroke()
        }
    }
}
