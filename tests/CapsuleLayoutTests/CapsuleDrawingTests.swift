import AppKit
import AmapoaniCore
import AmapoaniUI
import Foundation
import Testing

private struct PixelSample {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double
}

private func sample(_ color: NSColor?) -> PixelSample? {
    guard let color, let srgb = color.usingColorSpace(.sRGB) else { return nil }
    return PixelSample(
        red: Double(srgb.redComponent),
        green: Double(srgb.greenComponent),
        blue: Double(srgb.blueComponent),
        alpha: Double(srgb.alphaComponent)
    )
}

private func isOpaque(_ sample: PixelSample?, matching color: CapsuleColor, tolerance: Double = 0.03) -> Bool {
    guard let sample, sample.alpha > 0.95 else { return false }
    return abs(sample.red - color.red) < tolerance
        && abs(sample.green - color.green) < tolerance
        && abs(sample.blue - color.blue) < tolerance
}

private func point(_ x: Int, _ y: Int, scale: CGFloat) -> CGPoint {
    CGPoint(x: (CGFloat(x) + 0.5) / scale, y: (CGFloat(y) + 0.5) / scale)
}

private func pixel(_ rep: NSBitmapImageRep, card: CGPoint, point: CGPoint, scale: CGFloat) -> NSColor? {
    let x = Int(floor((card.x + point.x) * scale))
    let y = Int(floor((card.y + point.y) * scale))
    guard x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh else { return nil }
    return rep.colorAt(x: x, y: y)
}

private func insideRoundedRect(_ point: CGPoint, rect: CGRect, radius: CGFloat) -> Bool {
    guard rect.contains(point) else { return false }
    let centerX = min(max(point.x, rect.minX + radius), rect.maxX - radius)
    let centerY = min(max(point.y, rect.minY + radius), rect.maxY - radius)
    let dx = point.x - centerX
    let dy = point.y - centerY
    return dx * dx + dy * dy <= radius * radius
}

private enum Corner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    func origin(card size: CGSize, span: CGFloat) -> CGPoint {
        switch self {
        case .topLeft: return .zero
        case .topRight: return CGPoint(x: size.width - span, y: 0)
        case .bottomLeft: return CGPoint(x: 0, y: size.height - span)
        case .bottomRight: return CGPoint(x: size.width - span, y: size.height - span)
        }
    }
}

private let appearances: [(String, CapsuleAppearance)] = [
    ("light", CapsuleAppearance(isDark: false)),
    ("dark", CapsuleAppearance(isDark: true)),
    ("light-high", CapsuleAppearance(isDark: false, increaseContrast: true)),
    ("dark-high", CapsuleAppearance(isDark: true, increaseContrast: true)),
]

private let scales: [CGFloat] = [1, 2]

@MainActor
private func expandedStates() -> [CapsuleViewState] {
    [
        CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: Fixtures.passage, cursor: Fixtures.passage.utf16.count, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]),
        CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, text: Fixtures.passage, cursor: Fixtures.passage.utf16.count, enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]),
    ]
}

@MainActor
@Test func expandedCardContentStaysInsideRoundedShapeAtEveryCorner() throws {
    AppKitTestHost.prepare()
    for (name, appearance) in appearances {
        let palette = CapsulePalette.palette(for: appearance)
        for scale in scales {
            for state in expandedStates() {
                let rep = try #require(CapsuleSnapshot.render(state: state, appearance: appearance, scale: scale), "render \(name) \(scale)x")
                let size = CapsuleLayout.size(for: state, measuredDictationTextHeight: state.state == .expandedDictation ? viewRequiredDictationHeight(state) : nil)
                let card = CGPoint(x: CapsuleMetrics.shadowInset, y: CapsuleMetrics.shadowInset)
                let radius = CapsuleMetrics.cornerRadius - CapsuleMetrics.borderWidth
                let inner = CGRect(origin: .zero, size: size).insetBy(dx: CapsuleMetrics.borderWidth, dy: CapsuleMetrics.borderWidth)
                let span = CapsuleMetrics.cornerRadius + 1
                for corner in Corner.allCases {
                    let origin = corner.origin(card: size, span: span)
                    for py in 0..<Int((span * scale).rounded()) {
                        for px in 0..<Int((span * scale).rounded()) {
                            let samplePoint = point(px, py, scale: scale)
                            let local = CGPoint(x: samplePoint.x + origin.x, y: samplePoint.y + origin.y)
                            guard CGRect(origin: .zero, size: size).contains(local) else { continue }
                            let distance = distanceToRoundedRect(local, rect: inner, radius: radius)
                            guard distance > 0.75 else { continue }
                            let color = sample(pixel(rep, card: card, point: local, scale: scale))
                            #expect(!isOpaque(color, matching: palette.background), "content covers the rounded corner \(corner) at \(local) in \(name) \(scale)x")
                        }
                    }
                }
            }
        }
    }
}

@MainActor
@Test func progressBarStaysInsideRoundedShapeAndWholeWidthSeeks() throws {
    AppKitTestHost.prepare()
    let states = [
        CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 48_000, totalMilliseconds: 152_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek]),
        CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .followAlong, isVisible: true, elapsedMilliseconds: 48_000, totalMilliseconds: 152_000, text: Fixtures.passage, spokenWordRange: TextRange(location: 0, length: 8), enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear]),
    ]
    for (name, appearance) in appearances {
        let palette = CapsulePalette.palette(for: appearance)
        for scale in scales {
            for state in states {
                let rep = try #require(CapsuleSnapshot.render(state: state, appearance: appearance, scale: scale), "render \(name) \(scale)x")
                let size = CapsuleLayout.size(for: state)
                let card = CGPoint(x: CapsuleMetrics.shadowInset, y: CapsuleMetrics.shadowInset)
                let radius = CapsuleMetrics.cornerRadius - CapsuleMetrics.borderWidth
                let inner = CGRect(origin: .zero, size: size).insetBy(dx: CapsuleMetrics.borderWidth, dy: CapsuleMetrics.borderWidth)
                let span = CapsuleMetrics.cornerRadius + 1
                for corner in [Corner.bottomLeft, .bottomRight] {
                    let origin = corner.origin(card: size, span: span)
                    for py in 0..<Int((span * scale).rounded()) {
                        for px in 0..<Int((span * scale).rounded()) {
                            let samplePoint = point(px, py, scale: scale)
                            let local = CGPoint(x: samplePoint.x + origin.x, y: samplePoint.y + origin.y)
                            guard CGRect(origin: .zero, size: size).contains(local) else { continue }
                            guard distanceToRoundedRect(local, rect: inner, radius: radius) > 1.5 else { continue }
                            let color = sample(pixel(rep, card: card, point: local, scale: scale))
                            #expect(!isOpaque(color, matching: palette.blue), "progress fill covers the rounded corner \(corner) at \(local) in \(name) \(scale)x")
                            #expect(!isOpaque(color, matching: palette.blueTrack), "progress track covers the rounded corner \(corner) at \(local) in \(name) \(scale)x")
                        }
                    }
                }
            }
        }
    }

    let scrubber = CapsuleScrubberView(frame: NSRect(x: 0, y: 0, width: 100, height: CapsuleMetrics.progressHeight))
    var seeks: [UInt64] = []
    scrubber.onSeek = { seeks.append($0) }
    scrubber.update(elapsedMilliseconds: 0, totalMilliseconds: 10_000, enabled: true, palette: CapsulePalette.palette(for: CapsuleAppearance()))
    for x in [CGFloat(0.5), 99.5] {
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: x, y: 5),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
        scrubber.mouseDown(with: event)
    }
    #expect(seeks.count == 2)
    #expect(seeks.first == 50)
    #expect(seeks.last == 9_950)
}

@MainActor
@Test func dividerDoesNotBreakEdgeMarksOrDictationStripe() throws {
    AppKitTestHost.prepare()
    let dictation = CapsuleViewState(state: .compactDictation, phase: .failed, isVisible: true, elapsedMilliseconds: 12_000, message: "The microphone shortcut is unavailable. Check Setup Help or use the global shortcut.", enabledControls: [.expandCollapse, .retry, .discard])
    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, message: "Select text or type a draft.", enabledControls: [.microphone, .paste, .speaker])
    for (name, appearance) in appearances {
        let palette = CapsulePalette.palette(for: appearance)
        for scale in scales {
            let dictationRep = try #require(CapsuleSnapshot.render(state: dictation, appearance: appearance, scale: scale), "render dictation \(name) \(scale)x")
            let dictationSize = CapsuleLayout.size(for: dictation)
            let dictationInset = CapsuleLayout.horizontalInset(for: dictation)
            let dictationInner = CGRect(origin: .zero, size: dictationSize).insetBy(dx: CapsuleMetrics.borderWidth, dy: CapsuleMetrics.borderWidth)
            let stripeCenter = CGPoint(x: CapsuleMetrics.borderWidth + dictationInset + 1.5, y: 0)
            let dictationRadius = CapsuleMetrics.cornerRadius - CapsuleMetrics.borderWidth
            for y in stride(from: dictationInner.minY + dictationRadius + 1, through: dictationInner.maxY - dictationRadius - 1, by: 0.5) {
                let color = sample(pixel(dictationRep, card: CGPoint(x: CapsuleMetrics.shadowInset, y: CapsuleMetrics.shadowInset), point: CGPoint(x: stripeCenter.x, y: y), scale: scale))
                #expect(isOpaque(color, matching: palette.red, tolerance: 0.1), "dictation stripe is broken at y \(y) in \(name) \(scale)x")
            }

            let idleRep = try #require(CapsuleSnapshot.render(state: idle, appearance: appearance, scale: scale), "render idle \(name) \(scale)x")
            let idleSize = CapsuleLayout.size(for: idle)
            let idleInner = CGRect(origin: .zero, size: idleSize).insetBy(dx: CapsuleMetrics.borderWidth, dy: CapsuleMetrics.borderWidth)
            let idleRadius = CapsuleMetrics.cornerRadius - CapsuleMetrics.borderWidth
            for y in stride(from: idleInner.minY + 8 + idleRadius, through: idleInner.maxY - 8 - idleRadius, by: 0.5) {
                let left = sample(pixel(idleRep, card: CGPoint(x: CapsuleMetrics.shadowInset, y: CapsuleMetrics.shadowInset), point: CGPoint(x: CapsuleMetrics.borderWidth + 1, y: y), scale: scale))
                let right = sample(pixel(idleRep, card: CGPoint(x: CapsuleMetrics.shadowInset, y: CapsuleMetrics.shadowInset), point: CGPoint(x: idleSize.width - CapsuleMetrics.borderWidth - 1, y: y), scale: scale))
                #expect(isOpaque(left, matching: palette.red, tolerance: 0.1), "left edge mark is broken at y \(y) in \(name) \(scale)x")
                #expect(isOpaque(right, matching: palette.blue, tolerance: 0.1), "right edge mark is broken at y \(y) in \(name) \(scale)x")
            }
        }
    }
}

@MainActor
@Test func followAlongStartsAtCurrentParagraphWithoutEmptyLine() throws {
    AppKitTestHost.prepare()
    let paragraphText = "The harbor was quiet that morning, and the ferry had not yet left its dock. A thin line of light moved slowly across the water while gulls circled above the wooden pier."
    let longPassage = (1...7).map { "Paragraph \($0). \(paragraphText)" }.joined(separator: "\n\n")
    let line = longPassage.components(separatedBy: "\n").first { $0.hasPrefix("Paragraph 5.") } ?? ""
    let lineOffset = (longPassage as NSString).range(of: line).location
    let wordOffset = (line as NSString).range(of: "ferry").location
    let spoken = TextRange(location: lineOffset + wordOffset, length: 5)
    let state = CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .followAlong, isVisible: true, elapsedMilliseconds: 96_000, totalMilliseconds: 320_000, text: longPassage, spokenWordRange: spoken, enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear])
    for (name, appearance) in appearances {
        let palette = CapsulePalette.palette(for: appearance)
        for scale in scales {
            let rep = try #require(CapsuleSnapshot.render(state: state, appearance: appearance, scale: scale), "render \(name) \(scale)x")
            let size = CapsuleLayout.size(for: state)
            let textHeight = CapsuleLayout.expandedTextHeight(for: state)
            let textArea = CGRect(x: CapsuleMetrics.borderWidth, y: CapsuleMetrics.borderWidth, width: size.width - 2 * CapsuleMetrics.borderWidth, height: textHeight)
            let card = CGPoint(x: CapsuleMetrics.shadowInset, y: CapsuleMetrics.shadowInset)
            var firstInkRow: CGFloat?
            for y in stride(from: textArea.minY + CapsuleMetrics.textVerticalInset, to: textArea.minY + CapsuleMetrics.textVerticalInset + 20, by: 0.5) {
                var ink = 0
                for x in stride(from: textArea.minX + CapsuleMetrics.textHorizontalInset, to: textArea.maxX - CapsuleMetrics.textHorizontalInset, by: 0.5) {
                    let color = sample(pixel(rep, card: card, point: CGPoint(x: x, y: y), scale: scale))
                    if let color, color.alpha > 0.4 {
                        let distance = abs(color.red - palette.background.red) + abs(color.green - palette.background.green) + abs(color.blue - palette.background.blue)
                        if distance > 0.12 { ink += 1 }
                    }
                    if ink > 2 { break }
                }
                if ink > 2 {
                    firstInkRow = y
                    break
                }
            }
            let row = try #require(firstInkRow, "no ink in the first line in \(name) \(scale)x")
            #expect(row - textArea.minY - CapsuleMetrics.textVerticalInset < 8, "an empty line stands above the paragraph in \(name) \(scale)x")
        }
    }
}

@MainActor
private func viewRequiredDictationHeight(_ state: CapsuleViewState) -> CGFloat {
    let view = Fixtures.view()
    view.update(state)
    return view.requiredSize(for: state).height - (CapsuleMetrics.borderWidth * 2 + CapsuleMetrics.dividerHeight + CapsuleMetrics.rowHeight)
}

private func distanceToRoundedRect(_ point: CGPoint, rect: CGRect, radius: CGFloat) -> CGFloat {
    let centerX = min(max(point.x, rect.minX + radius), rect.maxX - radius)
    let centerY = min(max(point.y, rect.minY + radius), rect.maxY - radius)
    let dx = point.x - centerX
    let dy = point.y - centerY
    if dx * dx + dy * dy <= radius * radius {
        return -(radius - (dx * dx + dy * dy).squareRoot())
    }
    return (dx * dx + dy * dy).squareRoot() - radius
}
