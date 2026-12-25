import AppKit
import AmapoaniCore
import Foundation

public enum CapsuleSnapshotError: Error, Equatable, Sendable {
    case invalidSize
    case renderFailed
    case encodingFailed
}

@MainActor
public enum CapsuleSnapshot {
    public static let defaultScale: CGFloat = 2

    public static func render(
        state: CapsuleViewState,
        appearance: CapsuleAppearance,
        scale: CGFloat = 2,
        expansion: CapsuleExpansion = .upward,
        displayScale: CGFloat = 1
    ) -> NSBitmapImageRep? {
        guard scale.isFinite, scale > 0, scale <= 16 else { return nil }
        _ = NSApplication.shared
        let view = CapsuleView()
        view.appearanceOverride = appearance
        view.expansion = expansion
        view.displayScale = displayScale
        view.update(state)
        view.layoutSubtreeIfNeeded()
        let viewSize = view.displaySize
        guard viewSize.width.isFinite, viewSize.height.isFinite, viewSize.width > 0, viewSize.height > 0 else {
            return nil
        }
        let chrome = CapsuleChromeView(capsuleView: view)
        chrome.fit()
        chrome.layoutSubtreeIfNeeded()
        let size = chrome.bounds.size
        let pixelsWide = Int((size.width * scale).rounded())
        let pixelsHigh = Int((size.height * scale).rounded())
        guard pixelsWide > 0, pixelsHigh > 0, pixelsWide <= 32_768, pixelsHigh <= 32_768 else { return nil }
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
        chrome.displayIgnoringOpacity(chrome.bounds, in: context)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    public static func pngData(
        state: CapsuleViewState,
        appearance: CapsuleAppearance,
        scale: CGFloat = 2,
        expansion: CapsuleExpansion = .upward
    ) -> Data? {
        guard let rep = render(state: state, appearance: appearance, scale: scale, expansion: expansion) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    public static func writePNG(
        state: CapsuleViewState,
        appearance: CapsuleAppearance,
        to url: URL,
        scale: CGFloat = 2,
        expansion: CapsuleExpansion = .upward
    ) throws {
        guard scale.isFinite, scale > 0, scale <= 16 else {
            throw CapsuleSnapshotError.invalidSize
        }
        guard let data = pngData(state: state, appearance: appearance, scale: scale, expansion: expansion) else {
            throw CapsuleSnapshotError.renderFailed
        }
        guard !data.isEmpty else {
            throw CapsuleSnapshotError.encodingFailed
        }
        try data.write(to: url, options: .atomic)
    }
}
