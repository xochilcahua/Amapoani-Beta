import AppKit
import Foundation

enum CapsuleTextStyle {
    static let bodyFontSize: CGFloat = 14
    static let messageFontSize: CGFloat = 11
    static let maximumMessageLines: Int = 3
    static let messageCellHorizontalPadding: CGFloat = 4

    static func bodyFont() -> NSFont {
        .systemFont(ofSize: bodyFontSize)
    }

    static func messageFont(size: CGFloat = messageFontSize) -> NSFont {
        .systemFont(ofSize: size)
    }

    static func bodyParagraphStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        let font = bodyFont()
        let lineHeight = font.ascender - font.descender + font.leading
        let target = bodyFontSize * 1.55
        style.lineSpacing = max(0, target - lineHeight)
        style.lineBreakMode = .byWordWrapping
        return style
    }

    static func measuredTextHeight(_ text: String, width: CGFloat, font: NSFont, paragraphStyle: NSParagraphStyle? = nil) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let paragraphStyle {
            attributes[.paragraphStyle] = paragraphStyle
        }
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: max(1, width), height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        return ceil(rect.height)
    }

    static func measuredTextWidth(_ text: String, font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return ceil(measuredTextHeight(text, width: CGFloat.greatestFiniteMagnitude, font: font))
    }

    static func singleLineWidth(_ text: String, font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return ceil(rect.width)
    }

    static func lineCount(textHeight: CGFloat, font: NSFont) -> Int {
        let lineHeight = max(1, ceil(font.ascender - font.descender + font.leading))
        return max(1, Int(ceil(textHeight / lineHeight)))
    }

    static func labelHeight(lines: Int, font: NSFont) -> CGFloat {
        let lineHeight = max(1, ceil(font.ascender - font.descender + font.leading)) + 1
        return CGFloat(max(1, lines)) * lineHeight
    }
}
