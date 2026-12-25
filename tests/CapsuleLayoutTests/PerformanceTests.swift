import AmapoaniCore
@testable import AmapoaniUI
import Foundation
import Testing

@MainActor
@Test func followAlongWordStepsStayUnderFourMillisecondsOnLongPassage() {
    let text = Fixtures.longPassage(characters: 20_000)
    #expect(text.utf16.count >= 20_000)
    var ranges: [TextRange] = []
    var location = 0
    for part in text.split(separator: " ", omittingEmptySubsequences: false) {
        let length = part.utf16.count
        if length > 0 {
            ranges.append(TextRange(location: location, length: length))
        }
        location += length + 1
    }
    #expect(ranges.count > 1_000)

    let view = Fixtures.view()
    let start = CapsuleViewState(
        state: .expandedText,
        phase: .playing,
        expandedTextMode: .followAlong,
        isVisible: true,
        elapsedMilliseconds: 0,
        totalMilliseconds: 600_000,
        text: text,
        spokenWordRange: ranges[0],
        enabledControls: [.playPause, .stop, .expandCollapse, .seek]
    )
    view.update(start)
    #expect(view.editor.string == text)
    #expect(!view.editor.isEditable)
    #expect(view.requiredSize(for: start).width == 360)

    let sampleCount = min(300, ranges.count)
    var durations: [Double] = []
    durations.reserveCapacity(sampleCount)
    for index in 1...sampleCount {
        let state = CapsuleViewState(
            state: .expandedText,
            phase: .playing,
            expandedTextMode: .followAlong,
            isVisible: true,
            elapsedMilliseconds: UInt64(index) * 500,
            totalMilliseconds: 600_000,
            text: text,
            spokenWordRange: ranges[index - 1],
            enabledControls: [.playPause, .stop, .expandCollapse, .seek]
        )
        let begin = DispatchTime.now().uptimeNanoseconds
        view.update(state)
        let end = DispatchTime.now().uptimeNanoseconds
        durations.append(Double(end - begin) / 1_000_000_000)
    }
    durations.sort()
    let median = durations[durations.count / 2]
    let p95 = durations[Int(Double(durations.count - 1) * 0.95)]
    #expect(median < 0.004, "median word step \(median * 1_000) ms")
    #expect(p95 < 0.004, "p95 word step \(p95 * 1_000) ms")
}
