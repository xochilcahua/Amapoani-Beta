import AppKit
import AmapoaniCore
import AmapoaniUI

enum AppResourceBundle {
    static let bundleName = "Amapoani_AmapoaniUI.bundle"

    static func locate(executableURL: URL? = Bundle.main.executableURL) -> Bundle? {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent(bundleName, isDirectory: true))
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(bundleName, isDirectory: true))
        if let executableURL {
            candidates.append(executableURL.deletingLastPathComponent().appendingPathComponent(bundleName, isDirectory: true))
        }
        for url in candidates {
            if let bundle = Bundle(url: url) {
                return bundle
            }
        }
        return nil
    }

    static func resourceURL(
        name: String,
        withExtension ext: String,
        subdirectory: String?
    ) -> URL? {
        let bundles = [locate(), Bundle.main].compactMap { $0 }
        for bundle in bundles {
            if let subdirectory,
               let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory) {
                return url
            }
            if let url = bundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }
        return nil
    }
}

enum BrandIcon {
    @MainActor private static var loadedImages: [String: NSImage] = [:]
    static let iconNames = ["Azul-dark", "Azul-light", "Rosa-dark", "Rosa-light"]

    static let templateMenuImage: NSImage = {
        let image = drawMenuImage { _ in .black }
        image.isTemplate = true
        return image
    }()

    static func menuImage(style: IconStyle) -> NSImage {
        guard style != .automatic else { return templateMenuImage }
        return drawMenuImage { dark in menuColor(style: style, dark: dark) }
    }

    static func menuColor(style: IconStyle, dark: Bool) -> NSColor {
        let hex: UInt32
        switch style {
        case .automatic: hex = dark ? 0xFFFFFF : 0x000000
        case .rosa: hex = dark ? 0xEC7B80 : 0xC0405A
        case .azul: hex = dark ? 0x9EB7F7 : 0x4056B0
        }
        return CapsuleColor(hex: hex).nsColor
    }

    private static func drawMenuImage(color: @escaping @Sendable (Bool) -> NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            color(dark).setStroke()
            let circle = NSBezierPath(ovalIn: NSRect(x: 1.5, y: 1.5, width: 15, height: 15))
            circle.lineWidth = 1
            circle.stroke()

            let wave = NSBezierPath()
            wave.move(to: NSPoint(x: 3.9, y: 12))
            for point in [
                NSPoint(x: 6.2, y: 6),
                NSPoint(x: 8.5, y: 12),
                NSPoint(x: 10, y: 8.2),
                NSPoint(x: 11.5, y: 10.7),
                NSPoint(x: 13, y: 8.2),
                NSPoint(x: 14.1, y: 12),
            ] {
                wave.line(to: point)
            }
            wave.lineWidth = 1.2
            wave.lineCapStyle = .round
            wave.lineJoinStyle = .round
            wave.stroke()
            return true
        }
        image.cacheMode = .never
        image.accessibilityDescription = "Amapoani"
        return image
    }

    static func resourceName(style: IconStyle, dark: Bool) -> String {
        let rose = style == .rosa || (style == .automatic && dark)
        return (rose ? "Rosa" : "Azul") + (dark ? "-dark" : "-light")
    }

    @MainActor
    static func image(appearance: NSAppearance, defaults: UserDefaults) -> NSImage? {
        let style = Preferences(defaults: defaults).iconStyle
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let name = resourceName(style: style, dark: dark)
        if let loaded = loadedImages[name] { return loaded }
        guard let url = AppResourceBundle.resourceURL(name: name, withExtension: "png", subdirectory: "Icons") else {
            return nil
        }
        let image = NSImage(contentsOf: url)
        loadedImages[name] = image
        return image
    }

    @MainActor
    static func apply(appearance: NSAppearance, defaults: UserDefaults) {
        guard let image = image(appearance: appearance, defaults: defaults) else {
            return
        }
        NSApp.applicationIconImage = image
    }
}
