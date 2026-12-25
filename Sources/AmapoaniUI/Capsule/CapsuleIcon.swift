import AppKit
import Foundation

public enum CapsuleIconKind: String, CaseIterable, Sendable {
    case microphone
    case paste
    case speaker
    case pause
    case play
    case stop
    case chevronUp
    case chevronDown
    case copy
    case check
    case clear
    case retry
    case discard
}

public enum CapsuleIconDrawing {
    public static func draw(_ kind: CapsuleIconKind, in rect: CGRect, color: CapsuleColor, lineWidth: CGFloat = CapsuleMetrics.iconStrokeWidth) {
        let size = min(rect.width, rect.height)
        guard size > 0 else { return }
        let scale = size / 16
        let transform = NSAffineTransform()
        transform.translateX(by: rect.minX + (rect.width - size) / 2, yBy: rect.minY + (rect.height - size) / 2)
        transform.scale(by: scale)
        color.nsColor.setStroke()
        color.nsColor.setFill()
        let scaledStroke = lineWidth * scale

        func style(_ path: NSBezierPath, fill: Bool = false, stroke: Bool = true) {
            path.transform(using: transform as AffineTransform)
            if fill { path.fill() }
            if stroke { path.lineWidth = scaledStroke; path.lineCapStyle = .round; path.lineJoinStyle = .round; path.stroke() }
        }

        func rectPath(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius)
        }

        func linePath(_ points: [(CGFloat, CGFloat)], close: Bool = false) -> NSBezierPath {
            let path = NSBezierPath()
            guard let first = points.first else { return path }
            path.move(to: NSPoint(x: first.0, y: first.1))
            for point in points.dropFirst() {
                path.line(to: NSPoint(x: point.0, y: point.1))
            }
            if close { path.close() }
            return path
        }

        switch kind {
        case .microphone:
            style(rectPath(5.75, 2, 4.5, 7.5, 2.25))
            let arc = NSBezierPath()
            arc.move(to: NSPoint(x: 3.25, y: 7.5))
            arc.curve(to: NSPoint(x: 8, y: 12.25), controlPoint1: NSPoint(x: 3.25, y: 10.123), controlPoint2: NSPoint(x: 5.377, y: 12.25))
            arc.curve(to: NSPoint(x: 12.75, y: 7.5), controlPoint1: NSPoint(x: 10.623, y: 12.25), controlPoint2: NSPoint(x: 12.75, y: 10.123))
            style(arc)
            style(linePath([(8, 12.25), (8, 14.25)]))
        case .paste:
            style(rectPath(3, 3, 10, 11, 1.25))
            style(rectPath(5.75, 1.75, 4.5, 2.5, 0.75))
        case .speaker:
            let body = linePath([(2.5, 6.25), (4.75, 6.25), (8, 3.5), (8, 12.5), (4.75, 9.75), (2.5, 9.75)], close: true)
            style(body)
            let wave1 = NSBezierPath()
            wave1.move(to: NSPoint(x: 10.75, y: 5.75))
            wave1.curve(to: NSPoint(x: 10.75, y: 10.25), controlPoint1: NSPoint(x: 12.1, y: 6.9), controlPoint2: NSPoint(x: 12.1, y: 9.1))
            style(wave1)
            let wave2 = NSBezierPath()
            wave2.move(to: NSPoint(x: 12.75, y: 3.75))
            wave2.curve(to: NSPoint(x: 12.75, y: 12.25), controlPoint1: NSPoint(x: 15.3, y: 6.0), controlPoint2: NSPoint(x: 15.3, y: 10.0))
            style(wave2)
        case .pause:
            style(rectPath(4, 3, 2.5, 10, 0.6), fill: true, stroke: false)
            style(rectPath(9.5, 3, 2.5, 10, 0.6), fill: true, stroke: false)
        case .play:
            let triangle = linePath([(4.8, 3.2), (12.4, 7.5), (4.8, 11.8)], close: true)
            style(triangle, fill: true, stroke: false)
        case .stop:
            style(rectPath(3.75, 3.75, 8.5, 8.5, 1.0), fill: true, stroke: false)
        case .chevronUp:
            style(linePath([(4, 10), (8, 6), (12, 10)]))
        case .chevronDown:
            style(linePath([(4, 6), (8, 10), (12, 6)]))
        case .copy:
            style(rectPath(5.5, 5.5, 8, 8, 1.2))
            let back = NSBezierPath()
            back.move(to: NSPoint(x: 10.5, y: 5.5))
            back.line(to: NSPoint(x: 10.5, y: 3.75))
            back.curve(to: NSPoint(x: 9.25, y: 2.5), controlPoint1: NSPoint(x: 10.5, y: 3.06), controlPoint2: NSPoint(x: 9.94, y: 2.5))
            back.line(to: NSPoint(x: 3.75, y: 2.5))
            back.curve(to: NSPoint(x: 2.5, y: 3.75), controlPoint1: NSPoint(x: 3.06, y: 2.5), controlPoint2: NSPoint(x: 2.5, y: 3.06))
            back.line(to: NSPoint(x: 2.5, y: 9.25))
            back.curve(to: NSPoint(x: 3.75, y: 10.5), controlPoint1: NSPoint(x: 2.5, y: 9.94), controlPoint2: NSPoint(x: 3.06, y: 10.5))
            back.line(to: NSPoint(x: 5.5, y: 10.5))
            style(back)
        case .check:
            style(linePath([(3.25, 8.5), (6.25, 11.5), (12.75, 5)]))
        case .clear:
            style(linePath([(4.25, 4.25), (11.75, 11.75)]))
            style(linePath([(11.75, 4.25), (4.25, 11.75)]))
        case .retry:
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 8, y: 8), radius: 4.75, startAngle: 40, endAngle: 320, clockwise: false)
            style(arc)
            let tip = linePath([(10.2, 3.1), (11.7, 5.4), (9.0, 5.4)])
            style(tip)
        case .discard:
            style(linePath([(3, 4.5), (13, 4.5)]))
            style(rectPath(6, 2.5, 4, 2, 0.75))
            style(rectPath(4, 4.5, 8, 9, 1.2))
            style(linePath([(6.75, 7), (6.75, 11)]))
            style(linePath([(9.25, 7), (9.25, 11)]))
        }
    }

    public static func image(_ kind: CapsuleIconKind, size: CGFloat, color: CapsuleColor) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            draw(kind, in: rect, color: color)
            return true
        }
        return image
    }
}
