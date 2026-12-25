import AppKit
import Foundation

final class SettingsFlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class SettingsSurfaceView: NSView {
    var fillColor: NSColor = .windowBackgroundColor {
        didSet { needsDisplay = true }
    }
    var strokeColor: NSColor? {
        didSet { needsDisplay = true }
    }
    var cornerRadius: CGFloat = 0 {
        didSet { needsDisplay = true }
    }
    var borderWidth: CGFloat = 1 {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2)
        let path = cornerRadius > 0
            ? NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            : NSBezierPath(rect: bounds)
        fillColor.setFill()
        path.fill()
        if let strokeColor, borderWidth > 0 {
            strokeColor.setStroke()
            path.lineWidth = borderWidth
            path.stroke()
        }
    }
}

final class SettingsHairlineView: NSView {
    var lineColor: NSColor = .separatorColor {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        lineColor.setFill()
        bounds.fill()
    }
}

final class SettingsScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
    }

    required init?(coder: NSCoder) {
        nil
    }
}

public enum SettingsStyle {
    public static let defaultWindowSize = NSSize(width: 590, height: 590)
    public static let minimumWindowSize = NSSize(width: 560, height: 480)
    static let pageHorizontalInset: CGFloat = 24
    static let pageTopInset: CGFloat = 18
    static let pageBottomInset: CGFloat = 20
    static let labelColumnWidth: CGFloat = 188
    static let rowSpacing: CGFloat = 10
    static let sectionSpacing: CGFloat = 16
    static let cardCornerRadius: CGFloat = 6
    static let cardPaddingX: CGFloat = 14
    static let cardPaddingY: CGFloat = 10

    static func cardBackground(for palette: CapsulePalette) -> NSColor {
        if palette.appearance.isDark {
            return CapsuleColor(hex: 0x292A2E).nsColor
        }
        return CapsuleColor(hex: 0xFBFBFC).nsColor
    }

    static func windowBackground(for palette: CapsulePalette) -> NSColor {
        palette.background.nsColor
    }

    static func sectionTitleFont() -> NSFont {
        .systemFont(ofSize: 13, weight: .semibold)
    }

    static func labelFont() -> NSFont {
        .systemFont(ofSize: 13, weight: .regular)
    }

    static func secondaryFont() -> NSFont {
        .systemFont(ofSize: 11.5, weight: .regular)
    }

    static func monospaceFont() -> NSFont {
        .monospacedSystemFont(ofSize: 11, weight: .regular)
    }

    static func badgeColors(for status: SettingsModelStatus, palette: CapsulePalette) -> (text: NSColor, fill: NSColor) {
        let dark = palette.appearance.isDark
        switch status {
        case .ready:
            return (
                CapsuleColor(hex: dark ? 0x6EE7B7 : 0x047857).nsColor,
                CapsuleColor(hex: dark ? 0x132A22 : 0xECFDF5).nsColor
            )
        case .downloading, .verifying, .preparing:
            return (
                palette.blue.nsColor,
                CapsuleColor(hex: dark ? 0x17243A : 0xEFF6FF).nsColor
            )
        case .failed:
            return (
                palette.red.nsColor,
                CapsuleColor(hex: dark ? 0x331919 : 0xFEF2F2).nsColor
            )
        case .missing:
            return (
                palette.mutedForeground.nsColor,
                palette.hover.nsColor
            )
        }
    }
}

@MainActor
final class SettingsBadgeLabel: NSView {
    private let textField = NSTextField(labelWithString: "")
    private var badgeFill: NSColor = .clear

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        textField.font = .systemFont(ofSize: 11, weight: .medium)
        textField.lineBreakMode = .byTruncatingTail
        textField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textField)
        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            textField.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            textField.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    func update(text: String, textColor: NSColor, fillColor: NSColor) {
        textField.stringValue = text
        textField.textColor = textColor
        badgeFill = fillColor
        setAccessibilityLabel(text)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        badgeFill.setFill()
        path.fill()
    }
}
