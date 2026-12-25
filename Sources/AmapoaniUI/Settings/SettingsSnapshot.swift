import AppKit
import Foundation

public enum SettingsSnapshotError: Error, Equatable, Sendable {
    case invalidSize
    case renderFailed
    case encodingFailed
}

@MainActor
public enum SettingsSnapshot {
    public static let defaultScale: CGFloat = 2

    public static func render(
        page: SettingsPage,
        defaults: UserDefaults,
        state: SettingsViewState = SettingsViewState(),
        appearance: CapsuleAppearance = CapsuleAppearance(isDark: false),
        labels: SettingsLabels = .english,
        size: CGSize = SettingsStyle.defaultWindowSize,
        scale: CGFloat = defaultScale
    ) -> NSBitmapImageRep? {
        guard scale.isFinite, scale > 0, scale <= 16,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            return nil
        }
        _ = NSApplication.shared
        let controller = SettingsWindowController(
            defaults: defaults,
            initialPage: page,
            initialState: state,
            labels: labels,
            appearanceOverride: appearance
        )
        let content = controller.rootView
        content.frame = NSRect(origin: .zero, size: size)
        content.layoutSubtreeIfNeeded()
        if let scroll = controller.allPageViews(for: page) as? NSScrollView,
           let document = scroll.documentView {
            document.layoutSubtreeIfNeeded()
            scroll.layoutSubtreeIfNeeded()
        }
        content.layoutSubtreeIfNeeded()
        let pixelsWide = Int((size.width * scale).rounded())
        let pixelsHigh = Int((size.height * scale).rounded())
        guard pixelsWide > 0, pixelsHigh > 0, pixelsWide <= 32_768, pixelsHigh <= 32_768 else {
            return nil
        }
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh))
        content.displayIgnoringOpacity(content.bounds, in: context)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    public static func pngData(
        page: SettingsPage,
        defaults: UserDefaults,
        state: SettingsViewState = SettingsViewState(),
        appearance: CapsuleAppearance = CapsuleAppearance(isDark: false),
        labels: SettingsLabels = .english,
        size: CGSize = SettingsStyle.defaultWindowSize,
        scale: CGFloat = defaultScale
    ) -> Data? {
        guard let rep = render(
            page: page,
            defaults: defaults,
            state: state,
            appearance: appearance,
            labels: labels,
            size: size,
            scale: scale
        ) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }

    public static func writePNG(
        page: SettingsPage,
        defaults: UserDefaults,
        state: SettingsViewState = SettingsViewState(),
        appearance: CapsuleAppearance = CapsuleAppearance(isDark: false),
        labels: SettingsLabels = .english,
        size: CGSize = SettingsStyle.defaultWindowSize,
        scale: CGFloat = defaultScale,
        to url: URL
    ) throws {
        guard scale.isFinite, scale > 0, scale <= 16,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            throw SettingsSnapshotError.invalidSize
        }
        guard let data = pngData(
            page: page,
            defaults: defaults,
            state: state,
            appearance: appearance,
            labels: labels,
            size: size,
            scale: scale
        ) else {
            throw SettingsSnapshotError.renderFailed
        }
        guard !data.isEmpty else {
            throw SettingsSnapshotError.encodingFailed
        }
        try data.write(to: url, options: .atomic)
    }
}
