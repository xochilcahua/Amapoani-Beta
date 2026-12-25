import Foundation
import Testing
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop
import AmapoaniFeatures

typealias TextRange = AmapoaniCore.TextRange

@MainActor
final class ReadingSettingsBox {
    var value: ReadingSettings

    init(_ value: ReadingSettings = ReadingSettings()) {
        self.value = value
    }
}

@MainActor
final class ReadingEventLog {
    var events: [ReadingCoordinatorEvent] = []
    var lastRange: TextRange?

    func record(_ event: ReadingCoordinatorEvent) {
        events.append(event)
        if case .progress(_, let progress) = event, let range = progress.spokenWordRange {
            lastRange = range
        }
    }

    var playingIDs: [SpeechTaskID] {
        events.compactMap { event in
            if case .playing(let id) = event { return id }
            return nil
        }
    }

    var finishedIDs: [SpeechTaskID] {
        events.compactMap { event in
            if case .finished(let id) = event { return id }
            return nil
        }
    }

    var failures: [(taskID: SpeechTaskID, message: String)] {
        events.compactMap { event in
            if case .failed(let id, let message) = event { return (id, message) }
            return nil
        }
    }

    func progress(for taskID: SpeechTaskID) -> [ReadingProgress] {
        events.compactMap { event in
            if case .progress(let id, let progress) = event, id == taskID { return progress }
            return nil
        }
    }

    func events(for taskID: SpeechTaskID) -> [ReadingCoordinatorEvent] {
        events.filter { event in
            switch event {
            case .playing(let id), .finished(let id), .failed(let id, _): return id == taskID
            case .progress(let id, _): return id == taskID
            }
        }
    }
}

@MainActor
final class ReadingHarness {
    let store: InteractionStore
    let clock: ManualReadingClock
    let synthesizer: FakeReadingSynthesizer
    let playback: FakeReadingPlayback
    let settings: ReadingSettingsBox
    let log: ReadingEventLog
    let coordinator: ReadingCoordinator
    let preparer: ReadingRequestPreparer

    init(
        synthesizer: FakeReadingSynthesizer = FakeReadingSynthesizer(),
        playback: FakeReadingPlayback = FakeReadingPlayback(),
        settings: ReadingSettings = ReadingSettings(),
        clock: ManualReadingClock = ManualReadingClock()
    ) {
        self.store = InteractionStore()
        self.clock = clock
        self.synthesizer = synthesizer
        self.playback = playback
        let settingsBox = ReadingSettingsBox(settings)
        self.settings = settingsBox
        let log = ReadingEventLog()
        self.log = log
        let store = self.store
        self.preparer = ReadingRequestPreparer(settings: { settingsBox.value })
        self.coordinator = ReadingCoordinator(
            synthesizer: synthesizer,
            playback: playback,
            clock: clock,
            settings: { settingsBox.value }
        )
        coordinator.onEvent = { event in
            log.record(event)
            switch event {
            case .playing(let taskID):
                _ = store.apply(.readingPlaying(taskID: taskID))
            case .progress(let taskID, let progress):
                _ = store.apply(.readingProgress(taskID: taskID, progress: progress))
            case .finished(let taskID):
                _ = store.apply(.readingFinished(taskID: taskID))
            case .failed(let taskID, let message):
                _ = store.apply(.readingFailed(taskID: taskID, message: message))
            }
        }
    }

    @discardableResult
    func send(_ event: InteractionEvent) async -> [InteractionEffect] {
        var effects = store.apply(event)
        var index = 0
        while index < effects.count {
            let effect = effects[index]
            switch effect {
            case .startReading(let start):
                coordinator.start(start)
            case .pauseReading(let taskID):
                coordinator.pause(taskID: taskID)
            case .resumeReading(let taskID):
                coordinator.resume(taskID: taskID)
            case .stopReading(let taskID):
                coordinator.stop(taskID: taskID)
            case .seekReading(let taskID, let milliseconds):
                coordinator.seek(taskID: taskID, toMilliseconds: milliseconds)
            case .setReadingSpeed(let taskID, let percent):
                coordinator.setSpeed(taskID: taskID, percent: percent)
            case .requestDraftReading:
                let preparation = preparer.prepareRequest(
                    text: store.state.draft,
                    source: .draft
                )
                if case .ready(let readingRequest) = preparation {
                    let more = store.apply(.startReading(readingRequest))
                    effects.append(contentsOf: more)
                }
            default:
                break
            }
            index += 1
        }
        return effects
    }

    func prepare(
        text: String,
        source: ReadingSource = .draft,
        language: CoreSpeechLanguage = .automatic,
        voice: ReadingVoice? = nil,
        speedPercent: Int? = nil,
        maxDurationMilliseconds: UInt64? = nil
    ) -> ReadingPreparation {
        preparer.prepareRequest(
            text: text,
            source: source,
            language: language,
            voice: voice,
            speedPercent: speedPercent,
            maxDurationMilliseconds: maxDurationMilliseconds
        )
    }

    func begin(
        source: ReadingSource = .draft,
        draft: String,
        language: CoreSpeechLanguage = .automatic,
        voice: ReadingVoice? = nil,
        speedPercent: Int? = nil,
        maxDurationMilliseconds: UInt64? = nil,
        expanded: Bool = false
    ) async throws -> SpeechTaskID {
        if expanded && !store.state.isExpanded {
            _ = store.apply(.expand)
        }
        if source != .selection || !draft.isEmpty {
            _ = store.apply(.changeDraft(
                text: draft,
                selection: TextRange(location: draft.utf16.count, length: 0)))
        }
        let preparation = prepare(
            text: draft,
            source: source,
            language: language,
            voice: voice,
            speedPercent: speedPercent,
            maxDurationMilliseconds: maxDurationMilliseconds
        )
        guard case .ready(let request) = preparation else {
            throw ReadingHarnessError.notReady(preparation)
        }
        let effects = await send(.startReading(request))
        let start = try #require(effects.compactMap { effect -> ReadingStart? in
            if case .startReading(let value) = effect { return value }
            return nil
        }.first)
        return start.taskID
    }

    func advance(playbackSeconds: Double, clockMilliseconds: UInt64) {
        playback.advance(seconds: playbackSeconds)
        clock.advance(milliseconds: clockMilliseconds)
    }

    func finishAll() async {
        for _ in 0..<4 {
            await Task.yield()
        }
    }
}

enum ReadingHarnessError: Error, CustomStringConvertible {
    case notReady(ReadingPreparation)

    var description: String {
        switch self {
        case .notReady(let preparation):
            return "reading not ready: \(preparation)"
        }
    }
}

@MainActor
func waitUntil(
    timeoutMilliseconds: Int = 1_000,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = DispatchTime.now().uptimeNanoseconds
        + UInt64(max(0, timeoutMilliseconds)) * 1_000_000
    while DispatchTime.now().uptimeNanoseconds < deadline {
        if condition() { return true }
        await Task.yield()
        try? await Task.sleep(nanoseconds: 500_000)
    }
    return condition()
}

@MainActor
func waitUntilAsync(
    timeoutMilliseconds: Int = 1_000,
    _ condition: @MainActor () async -> Bool
) async -> Bool {
    let deadline = DispatchTime.now().uptimeNanoseconds
        + UInt64(max(0, timeoutMilliseconds)) * 1_000_000
    while DispatchTime.now().uptimeNanoseconds < deadline {
        if await condition() { return true }
        await Task.yield()
        try? await Task.sleep(nanoseconds: 500_000)
    }
    return await condition()
}

@MainActor
func settleTasks() async {
    for _ in 0..<6 {
        await Task.yield()
    }
}

@MainActor
func drive(
    _ harness: ReadingHarness,
    milliseconds: UInt64,
    stepMilliseconds: UInt64 = 20,
    speed: Double? = nil
) async {
    var remaining = milliseconds
    while remaining > 0 {
        let delta = min(stepMilliseconds, remaining)
        let rate = speed ?? Double(harness.playback.speed)
        harness.playback.advance(seconds: Double(delta) / 1_000 * rate)
        harness.clock.advance(milliseconds: delta)
        await Task.yield()
        await Task.yield()
        remaining -= delta
    }
}

func expectedWordRanges(in text: String) -> [TextRange] {
    let ns = text as NSString
    var result: [TextRange] = []
    var index = 0
    let length = ns.length
    while index < length {
        while index < length {
            let unit = ns.character(at: index)
            if let scalar = UnicodeScalar(unit), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                index += 1
            } else {
                break
            }
        }
        let start = index
        while index < length {
            let unit = ns.character(at: index)
            if let scalar = UnicodeScalar(unit), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                break
            }
            index += 1
        }
        if index > start {
            result.append(TextRange(location: start, length: index - start))
        }
    }
    return result
}

func lastWordIndex(at time: Double, in words: [SpeechWord]) -> Int {
    guard !words.isEmpty else { return -1 }
    var low = 0
    var high = words.count - 1
    var result = -1
    while low <= high {
        let middle = (low + high) / 2
        if words[middle].startTime <= time + 0.000_001 {
            result = middle
            low = middle + 1
        } else {
            high = middle - 1
        }
    }
    return result
}
