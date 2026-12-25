import AppKit
import AmapoaniCore
import AmapoaniUI
import Foundation
import Testing

@Test func paletteMatchesOwnerTokensInLightAndDark() {
    let light = CapsulePalette.palette(for: CapsuleAppearance(isDark: false))
    #expect(light.background.hexString == "F5F5F6")
    #expect(light.foreground.hexString == "111318")
    #expect(light.mutedForeground.hexString == "5C626C")
    #expect(light.border.hexString == "C4C6CA")
    #expect(light.divider.hexString == "DDDFE2")
    #expect(light.hover.hexString == "EBECEE")
    #expect(light.active.hexString == "DFE1E4")
    #expect(light.red.hexString == "C22E20")
    #expect(light.blue.hexString == "2563EB")
    #expect(light.blueTrack.hexString == "DDDFE2")
    #expect(light.scrollThumb.hexString == "C9CCD1")
    #expect(light.unspokenOpacity == 0.40)
    #expect(light.shadows.count == 2)
    if light.shadows.count == 2 {
        #expect(light.shadows[0].offsetY == 1)
        #expect(light.shadows[0].blurRadius == 2)
        #expect(light.shadows[0].color.alpha == 0.14)
        #expect(light.shadows[1].offsetY == 4)
        #expect(light.shadows[1].blurRadius == 10)
        #expect(light.shadows[1].spread == -2)
        #expect(light.shadows[1].color.alpha == 0.16)
    }

    let dark = CapsulePalette.palette(for: CapsuleAppearance(isDark: true))
    #expect(dark.background.hexString == "212225")
    #expect(dark.foreground.hexString == "F4F5F7")
    #expect(dark.mutedForeground.hexString == "A0A3AB")
    #expect(dark.border.hexString == "494A4F")
    #expect(dark.divider.hexString == "35363A")
    #expect(dark.hover.hexString == "2E2F33")
    #expect(dark.active.hexString == "393A3F")
    #expect(dark.red.hexString == "F4665B")
    #expect(dark.blue.hexString == "60A5FA")
    #expect(dark.blueTrack.hexString == "35363A")
    #expect(dark.scrollThumb.hexString == "4E5056")
    #expect(dark.unspokenOpacity == 0.40)
    #expect(dark.shadows.count == 2)
    if dark.shadows.count == 2 {
        #expect(dark.shadows[0].offsetY == 2)
        #expect(dark.shadows[0].blurRadius == 4)
        #expect(dark.shadows[0].color.alpha == 0.55)
        #expect(dark.shadows[1].offsetY == 6)
        #expect(dark.shadows[1].blurRadius == 14)
        #expect(dark.shadows[1].spread == -2)
        #expect(dark.shadows[1].color.alpha == 0.45)
    }
}

@Test func increaseContrastStrengthensColorsAndMutedText() {
    let light = CapsulePalette.palette(for: CapsuleAppearance(isDark: false, increaseContrast: false))
    let lightHigh = CapsulePalette.palette(for: CapsuleAppearance(isDark: false, increaseContrast: true))
    #expect(lightHigh.mutedForeground == lightHigh.foreground)
    #expect(lightHigh.border != light.border)
    #expect(lightHigh.divider != light.divider)
    #expect(lightHigh.unspokenOpacity > light.unspokenOpacity)
    #expect(lightHigh.disabledOpacity > light.disabledOpacity)
    #expect(lightHigh.appearance.increaseContrast)

    let dark = CapsulePalette.palette(for: CapsuleAppearance(isDark: true, increaseContrast: false))
    let darkHigh = CapsulePalette.palette(for: CapsuleAppearance(isDark: true, increaseContrast: true))
    #expect(darkHigh.mutedForeground == darkHigh.foreground)
    #expect(darkHigh.border != dark.border)
    #expect(darkHigh.unspokenOpacity > dark.unspokenOpacity)
    #expect(darkHigh.disabledOpacity > dark.disabledOpacity)
}

@Test func colorConvertsToNSColorAndBack() {
    let color = CapsuleColor(hex: 0xD93829)
    #expect(color.hexString == "D93829")
    let ns = color.nsColor.usingColorSpace(.sRGB)!
    #expect(abs(Double(ns.redComponent) - Double(color.red)) < 0.001)
    #expect(abs(Double(ns.greenComponent) - Double(color.green)) < 0.001)
    #expect(abs(Double(ns.blueComponent) - Double(color.blue)) < 0.001)
    #expect(abs(Double(ns.alphaComponent) - 1) < 0.001)
    #expect(color.withAlpha(0.4).alpha == 0.4)
    #expect(CapsuleColor(hex: 0x2563EB, alpha: 0.5).hexString == "2563EB")
}

@Test func reduceMotionDisablesTransitions() {
    let calm = CapsuleAppearance(isDark: false, reduceMotion: true)
    let normal = CapsuleAppearance(isDark: false, reduceMotion: false)
    #expect(CapsuleMotion.duration(0.13, appearance: calm) == 0)
    #expect(CapsuleMotion.duration(0.11, appearance: calm) == 0)
    #expect(CapsuleMotion.duration(0.13, appearance: normal) == 0.13)
    #expect(CapsuleMotion.duration(0.11, appearance: normal) == 0.11)
    #expect(CapsuleAppearance.system(isDark: true).isDark)
    #expect(!CapsuleAppearance.system(isDark: false).isDark)
}

@MainActor
@Test func snapshotRendersAllStatesAndPhasesAtTwoXInLightAndDark() {
    AppKitTestHost.prepare()
    let appearances = [CapsuleAppearance(isDark: false), CapsuleAppearance(isDark: true)]
    let states: [CapsuleViewState] = [
        CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker]),
        CapsuleViewState(state: .compactDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 12_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse]),
        CapsuleViewState(state: .expandedDictation, phase: .recording, isVisible: true, elapsedMilliseconds: 12_000, text: Fixtures.passage, cursor: Fixtures.passage.utf16.count, enabledControls: [.playPause, .stop, .cancel, .expandCollapse, .textEditor]),
        CapsuleViewState(state: .compactPlayback, phase: .playing, isVisible: true, elapsedMilliseconds: 48_000, totalMilliseconds: 152_000, enabledControls: [.playPause, .stop, .expandCollapse, .seek]),
        CapsuleViewState(state: .expandedText, phase: .playing, expandedTextMode: .followAlong, isVisible: true, elapsedMilliseconds: 48_000, totalMilliseconds: 152_000, text: Fixtures.passage, spokenWordRange: TextRange(location: 0, length: 8), enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear]),
        CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: Fixtures.passage, cursor: Fixtures.passage.utf16.count, enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]),
        CapsuleViewState(state: .expandedText, phase: .paused, expandedTextMode: .draft, isVisible: true, elapsedMilliseconds: 12_000, totalMilliseconds: 152_000, text: "My notes while listening", cursor: 25, enabledControls: [.playPause, .stop, .expandCollapse, .seek, .copy, .clear, .textEditor]),
        CapsuleViewState(state: .compactDictation, phase: .paused, isVisible: true, elapsedMilliseconds: 12_000, enabledControls: [.playPause, .stop, .cancel, .expandCollapse]),
        CapsuleViewState(state: .compactDictation, phase: .finishing, isVisible: true, elapsedMilliseconds: 12_000, enabledControls: [.stop, .cancel, .expandCollapse]),
        CapsuleViewState(state: .compactDictation, phase: .delivering, isVisible: true, elapsedMilliseconds: 12_000, enabledControls: [.stop, .cancel, .expandCollapse], destinationLabel: "Into Draft"),
        CapsuleViewState(state: .compactDictation, phase: .failed, isVisible: true, message: "Transcription failed after retrying.", enabledControls: [.expandCollapse, .retry, .discard]),
        CapsuleViewState(state: .expandedDictation, phase: .failed, isVisible: true, text: Fixtures.passage, cursor: Fixtures.passage.utf16.count, message: "Transcription failed after retrying.", enabledControls: [.expandCollapse, .retry, .discard, .textEditor]),
        CapsuleViewState(state: .compactPlayback, phase: .loading, isVisible: true, text: Fixtures.passage, enabledControls: [.expandCollapse, .stop]),
        CapsuleViewState(state: .expandedText, phase: .loading, expandedTextMode: .followAlong, isVisible: true, text: Fixtures.passage, enabledControls: [.expandCollapse, .stop, .copy, .clear]),
        CapsuleViewState(state: .idle, phase: .idle, isVisible: true, message: "Select text or type a draft.", enabledControls: [.microphone, .paste, .speaker]),
        CapsuleViewState(state: .expandedText, phase: .idle, expandedTextMode: .draft, isVisible: true, text: "", enabledControls: [.playPause, .copy, .clear, .expandCollapse, .textEditor]),
    ]
    let visibleBefore = NSApplication.shared.windows.filter(\.isVisible).count
    for appearance in appearances {
        for state in states {
            let expectedVisible = viewRequiredSize(for: state)
            let rep = CapsuleSnapshot.render(state: state, appearance: appearance, scale: 2)
            #expect(rep != nil)
            guard let rep else { continue }
            #expect(rep.pixelsWide == Int(((expectedVisible.width + 2 * CapsuleMetrics.shadowInset) * 2).rounded()))
            #expect(rep.pixelsHigh == Int(((expectedVisible.height + 2 * CapsuleMetrics.shadowInset) * 2).rounded()))
            #expect(abs(rep.size.width - (expectedVisible.width + 2 * CapsuleMetrics.shadowInset)) < 0.01)
            #expect(abs(rep.size.height - (expectedVisible.height + 2 * CapsuleMetrics.shadowInset)) < 0.01)
            let data = CapsuleSnapshot.pngData(state: state, appearance: appearance, scale: 2)
            #expect(data != nil)
            if let data {
                #expect(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
                #expect(data.count > 100)
            }
        }
    }
    let visibleAfter = NSApplication.shared.windows.filter(\.isVisible).count
    #expect(visibleAfter == visibleBefore)
}

@MainActor
@Test func snapshotBackgroundMatchesLightAndDarkColors() {
    AppKitTestHost.prepare()
    let idle = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    for isDark in [false, true] {
        let appearance = CapsuleAppearance(isDark: isDark)
        let palette = CapsulePalette.palette(for: appearance)
        guard let rep = CapsuleSnapshot.render(state: idle, appearance: appearance, scale: 2) else {
            #expect(Bool(false), "render returned nil")
            continue
        }
        let inset = CapsuleMetrics.shadowInset
        let xTop = Int((inset + 8) * 2)
        let yTop = Int((inset + 8) * 2)
        let yBottom = rep.pixelsHigh - yTop - 1
        let colors = [rep.colorAt(x: xTop, y: yTop), rep.colorAt(x: xTop, y: yBottom)].compactMap { $0?.usingColorSpace(.sRGB) }
        let matches = colors.contains { color in
            abs(Double(color.redComponent) - palette.background.red) < 0.03
                && abs(Double(color.greenComponent) - palette.background.green) < 0.03
                && abs(Double(color.blueComponent) - palette.background.blue) < 0.03
                && Double(color.alphaComponent) > 0.95
        }
        #expect(matches, "card background pixel should match palette background")
        let corner = rep.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB)
        #expect(corner == nil || Double(corner!.alphaComponent) < 0.1)
    }
}

@MainActor
@Test func snapshotWriteSucceedsAndFailuresLeaveNoPartialFile() throws {
    AppKitTestHost.prepare()
    let state = CapsuleViewState(state: .idle, phase: .idle, isVisible: true, enabledControls: [.microphone, .paste, .speaker])
    let appearance = CapsuleAppearance(isDark: false)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("capsule-snapshot-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let file = root.appendingPathComponent("idle.png")
    try CapsuleSnapshot.writePNG(state: state, appearance: appearance, to: file, scale: 2)
    #expect(FileManager.default.fileExists(atPath: file.path))
    let data = try Data(contentsOf: file)
    #expect(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
    #expect(data.count > 100)

    let missingFolder = root.appendingPathComponent("missing/deeper/idle.png")
    #expect(throws: (any Error).self) {
        try CapsuleSnapshot.writePNG(state: state, appearance: appearance, to: missingFolder, scale: 2)
    }
    #expect(!FileManager.default.fileExists(atPath: missingFolder.path))

    let directoryTarget = root.appendingPathComponent("existing-directory", isDirectory: true)
    try FileManager.default.createDirectory(at: directoryTarget, withIntermediateDirectories: true)
    let before = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    #expect(throws: (any Error).self) {
        try CapsuleSnapshot.writePNG(state: state, appearance: appearance, to: directoryTarget, scale: 2)
    }
    let after = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    #expect(after == before)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directoryTarget.path).isEmpty)

    for scale in [CGFloat(0), CGFloat(-1), CGFloat.nan, CGFloat.infinity] {
        #expect(CapsuleSnapshot.render(state: state, appearance: appearance, scale: scale) == nil)
        #expect(CapsuleSnapshot.pngData(state: state, appearance: appearance, scale: scale) == nil)
        let invalid = root.appendingPathComponent("invalid-\(UUID().uuidString).png")
        #expect(throws: CapsuleSnapshotError.invalidSize) {
            try CapsuleSnapshot.writePNG(state: state, appearance: appearance, to: invalid, scale: scale)
        }
        #expect(!FileManager.default.fileExists(atPath: invalid.path))
    }
}

@MainActor
private func viewRequiredSize(for state: CapsuleViewState) -> CGSize {
    let view = Fixtures.view()
    view.update(state)
    return view.requiredSize(for: state)
}
