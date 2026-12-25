import Foundation
import Dispatch
import Testing
import AmapoaniCore

@Test @MainActor func draftOperationsStayUnderOneMillisecondInRelease() {
#if !DEBUG
    let base = String(repeating: "a", count: 200_000)
    let edited = String(repeating: "a", count: 199_999) + "b"
    let idle = reduce(
        InteractionState(),
        .changeDraft(text: base, selection: TextRange(location: base.utf16.count, length: 0))
    ).state
    let keystroke = InteractionEvent.changeDraft(
        text: edited,
        selection: TextRange(location: edited.utf16.count, length: 0)
    )
    let reading = reduce(
        InteractionState(),
        .startReading(ReadingRequest(source: .draft, text: base))
    ).state
    let taskID = reading.activeTaskID!
    let progress = InteractionEvent.readingProgress(
        taskID: taskID,
        progress: ReadingProgress(
            elapsedMilliseconds: 1_200,
            totalMilliseconds: 5_000,
            spokenWordRange: TextRange(location: 0, length: 100)
        )
    )
    let viewInput = reduce(idle, .expand).state
    let clustered = String(repeating: "e\u{0301}", count: 100_000)

    func median(_ body: () -> Void) -> Double {
        var samples: [Double] = []
        samples.reserveCapacity(9)
        for _ in 0..<9 {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        samples.sort()
        return samples[4]
    }

    let keystrokeMS = median { _ = reduce(idle, keystroke) }
    let progressMS = median { _ = reduce(reading, progress) }
    let viewStateMS = median { _ = viewInput.viewState }
    let clampMS = median { _ = TextEditing.clampedOffset(100_001, in: clustered) }

    print("T1-1 perf ms keystroke=\(keystrokeMS) progress=\(progressMS) viewState=\(viewStateMS) clamp=\(clampMS)")
    #expect(keystrokeMS < 1.0, "keystroke \(keystrokeMS) ms")
    #expect(progressMS < 1.0, "progress \(progressMS) ms")
    #expect(viewStateMS < 1.0, "viewState \(viewStateMS) ms")
    #expect(clampMS < 1.0, "clamp \(clampMS) ms")
#endif
}
