import AppKit
import Foundation

public struct CapsuleColor: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(hex: UInt32, alpha: Double = 1) {
        self.red = Double((hex >> 16) & 0xFF) / 255
        self.green = Double((hex >> 8) & 0xFF) / 255
        self.blue = Double(hex & 0xFF) / 255
        self.alpha = alpha
    }

    public var hexString: String {
        let r = Int((min(max(red, 0), 1) * 255).rounded())
        let g = Int((min(max(green, 0), 1) * 255).rounded())
        let b = Int((min(max(blue, 0), 1) * 255).rounded())
        return String(format: "%02X%02X%02X", r, g, b)
    }

    public func withAlpha(_ value: Double) -> CapsuleColor {
        CapsuleColor(red: red, green: green, blue: blue, alpha: min(max(value, 0), 1))
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}

public struct CapsuleShadowLayer: Equatable, Sendable {
    public let offsetY: Double
    public let blurRadius: Double
    public let spread: Double
    public let color: CapsuleColor

    public init(offsetY: Double, blurRadius: Double, spread: Double = 0, color: CapsuleColor) {
        self.offsetY = offsetY
        self.blurRadius = blurRadius
        self.spread = spread
        self.color = color
    }
}

public struct CapsuleAppearance: Equatable, Sendable {
    public var isDark: Bool
    public var increaseContrast: Bool
    public var reduceMotion: Bool

    public init(isDark: Bool = false, increaseContrast: Bool = false, reduceMotion: Bool = false) {
        self.isDark = isDark
        self.increaseContrast = increaseContrast
        self.reduceMotion = reduceMotion
    }

    public static func system(isDark: Bool? = nil) -> CapsuleAppearance {
        let workspace = NSWorkspace.shared
        return CapsuleAppearance(
            isDark: isDark ?? false,
            increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion
        )
    }
}

public struct CapsulePalette: Equatable, Sendable {
    public let appearance: CapsuleAppearance
    public let background: CapsuleColor
    public let foreground: CapsuleColor
    public let mutedForeground: CapsuleColor
    public let border: CapsuleColor
    public let divider: CapsuleColor
    public let hover: CapsuleColor
    public let active: CapsuleColor
    public let red: CapsuleColor
    public let blue: CapsuleColor
    public let blueTrack: CapsuleColor
    public let scrollThumb: CapsuleColor
    public let shadows: [CapsuleShadowLayer]
    public let unspokenOpacity: Double
    public let disabledOpacity: Double

    public init(appearance: CapsuleAppearance) {
        self.appearance = appearance
        let high = appearance.increaseContrast
        if appearance.isDark {
            background = CapsuleColor(hex: 0x212225)
            foreground = CapsuleColor(hex: 0xF4F5F7)
            mutedForeground = high ? CapsuleColor(hex: 0xF4F5F7) : CapsuleColor(hex: 0xA0A3AB)
            border = high ? CapsuleColor(hex: 0x9A9DA5) : CapsuleColor(hex: 0x494A4F)
            divider = high ? CapsuleColor(hex: 0x6A6D75) : CapsuleColor(hex: 0x35363A)
            hover = high ? CapsuleColor(hex: 0x3A3B40) : CapsuleColor(hex: 0x2E2F33)
            active = high ? CapsuleColor(hex: 0x484A50) : CapsuleColor(hex: 0x393A3F)
            red = high ? CapsuleColor(hex: 0xFF7A6E) : CapsuleColor(hex: 0xF4665B)
            blue = high ? CapsuleColor(hex: 0x93C5FD) : CapsuleColor(hex: 0x60A5FA)
            blueTrack = high ? CapsuleColor(hex: 0x6A6D75) : CapsuleColor(hex: 0x35363A)
            scrollThumb = high ? CapsuleColor(hex: 0x9A9DA5) : CapsuleColor(hex: 0x4E5056)
            shadows = [
                CapsuleShadowLayer(offsetY: 2, blurRadius: 4, color: CapsuleColor(hex: 0x000000, alpha: high ? 0.7 : 0.55)),
                CapsuleShadowLayer(offsetY: 6, blurRadius: 14, spread: -2, color: CapsuleColor(hex: 0x000000, alpha: high ? 0.6 : 0.45)),
            ]
        } else {
            background = CapsuleColor(hex: 0xF5F5F6)
            foreground = CapsuleColor(hex: 0x111318)
            mutedForeground = high ? CapsuleColor(hex: 0x111318) : CapsuleColor(hex: 0x5C626C)
            border = high ? CapsuleColor(hex: 0x4B5563) : CapsuleColor(hex: 0xC4C6CA)
            divider = high ? CapsuleColor(hex: 0x9CA3AF) : CapsuleColor(hex: 0xDDDFE2)
            hover = high ? CapsuleColor(hex: 0xDFE1E4) : CapsuleColor(hex: 0xEBECEE)
            active = high ? CapsuleColor(hex: 0xCDD0D5) : CapsuleColor(hex: 0xDFE1E4)
            red = high ? CapsuleColor(hex: 0xB3261A) : CapsuleColor(hex: 0xC22E20)
            blue = high ? CapsuleColor(hex: 0x1D4ED8) : CapsuleColor(hex: 0x2563EB)
            blueTrack = high ? CapsuleColor(hex: 0x9CA3AF) : CapsuleColor(hex: 0xDDDFE2)
            scrollThumb = high ? CapsuleColor(hex: 0x6B7280) : CapsuleColor(hex: 0xC9CCD1)
            shadows = [
                CapsuleShadowLayer(offsetY: 1, blurRadius: 2, color: CapsuleColor(hex: 0x000000, alpha: high ? 0.25 : 0.14)),
                CapsuleShadowLayer(offsetY: 4, blurRadius: 10, spread: -2, color: CapsuleColor(hex: 0x000000, alpha: high ? 0.28 : 0.16)),
            ]
        }
        unspokenOpacity = high ? 0.65 : 0.40
        disabledOpacity = high ? 0.55 : 0.35
    }

    public static func palette(for appearance: CapsuleAppearance) -> CapsulePalette {
        CapsulePalette(appearance: appearance)
    }
}

public enum CapsuleMotion {
    public static func duration(_ base: TimeInterval, appearance: CapsuleAppearance) -> TimeInterval {
        appearance.reduceMotion ? 0 : base
    }
}
