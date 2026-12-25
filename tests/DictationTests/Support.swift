import Foundation
import Testing
import Synchronization
import AmapoaniCore
import AmapoaniFeatures
import AmapoaniSpeech

@MainActor
final class EventLog {
    struct TimedEvent {
        let event: DictationCoordinatorEvent
        let time: ContinuousClock.Instant
    }

    private(set) var events: [DictationCoordinatorEvent] = []
    private(set) var timed: [TimedEvent] = []

    func record(_ event: DictationCoordinatorEvent) {
        events.append(event)
        timed.append(TimedEvent(event: event, time: .now))
    }

    func clear() {
        events.removeAll()
        timed.removeAll()
    }

    var segments: [(taskID: SpeechTaskID, text: String)] {
        events.compactMap { event in
            if case .segment(let taskID, let text) = event { return (taskID, text) }
            return nil
        }
    }

    var previews: [(taskID: SpeechTaskID, text: String)] {
        events.compactMap { event in
            if case .preview(let taskID, let text) = event { return (taskID, text) }
            return nil
        }
    }

    var failures: [(taskID: SpeechTaskID, message: String, recordingKept: Bool)] {
        events.compactMap { event in
            if case .failed(let taskID, let message, let recordingKept) = event {
                return (taskID, message, recordingKept)
            }
            return nil
        }
    }

    var finishes: [(taskID: SpeechTaskID, remainingText: String)] {
        events.compactMap { event in
            if case .dictationFinished(let taskID, let remainingText) = event {
                return (taskID, remainingText)
            }
            return nil
        }
    }

    var deliveries: [(taskID: SpeechTaskID, outcome: DeliveryOutcome)] {
        events.compactMap { event in
            if case .deliveryCompleted(let taskID, let outcome) = event { return (taskID, outcome) }
            return nil
        }
    }

    var destinations: [(taskID: SpeechTaskID, destination: DictationDestination)] {
        events.compactMap { event in
            if case .destinationResolved(let taskID, let destination) = event {
                return (taskID, destination)
            }
            return nil
        }
    }

    var elapsed: [(taskID: SpeechTaskID, milliseconds: UInt64)] {
        events.compactMap { event in
            if case .elapsed(let taskID, let milliseconds) = event {
                return (taskID, milliseconds)
            }
            return nil
        }
    }

    func count(where predicate: (DictationCoordinatorEvent) -> Bool) -> Int {
        events.filter(predicate).count
    }
}

@MainActor
final class StoreHarness {
    let store: InteractionStore
    let coordinator: DictationCoordinator
    let log = EventLog()

    init(store: InteractionStore = InteractionStore(), coordinator: DictationCoordinator) {
        self.store = store
        self.coordinator = coordinator
        coordinator.onEvent = { [weak self] event in
            self?.handle(event)
        }
    }

    func handle(_ event: DictationCoordinatorEvent) {
        log.record(event)
        let interaction: InteractionEvent
        switch event {
        case .microphoneAnswered, .recordingStarted:
            return
        case .destinationResolved(let taskID, let destination):
            interaction = .destinationResolved(taskID: taskID, destination: destination)
        case .elapsed(let taskID, let milliseconds):
            interaction = .dictationElapsed(taskID: taskID, milliseconds: milliseconds)
        case .preview(let taskID, let text):
            interaction = .dictationPreview(taskID: taskID, text: text)
        case .segment(let taskID, let text):
            interaction = .dictationSegment(taskID: taskID, text: text)
        case .dictationFinished(let taskID, let remainingText):
            interaction = .dictationFinished(taskID: taskID, remainingText: remainingText)
        case .failed(let taskID, let message, let recordingKept):
            interaction = .dictationFailed(taskID: taskID, message: message, recordingKept: recordingKept)
        case .deliveryCompleted(let taskID, let outcome):
            interaction = .deliveryCompleted(taskID: taskID, outcome: outcome)
        }
        let effects = store.apply(interaction)
        apply(effects)
    }

    func apply(_ effects: [InteractionEffect]) {
        for effect in effects {
            switch effect {
            case .startDictation(let start):
                coordinator.start(start)
            case .pauseDictation(let taskID):
                coordinator.pause(taskID: taskID)
            case .resumeDictation(let taskID):
                coordinator.resume(taskID: taskID)
            case .finishDictation(let taskID):
                coordinator.finish(taskID: taskID)
            case .cancelDictation(let taskID):
                coordinator.cancel(taskID: taskID)
            case .retryDictation(let taskID):
                coordinator.retry(taskID: taskID)
            case .discardDictation(let taskID):
                coordinator.discard(taskID: taskID)
            case .deliverDictation(let taskID, let text):
                coordinator.deliver(taskID: taskID, text: text)
            default:
                break
            }
        }
    }

    @discardableResult
    func start(
        expanded: Bool,
        destination: DictationDestination = .none
    ) -> SpeechTaskID {
        let effects = store.apply(.startDictation(expanded: expanded, destination: destination))
        apply(effects)
        return store.state.activeTaskID ?? SpeechTaskID(0)
    }

    func send(_ event: InteractionEvent) {
        let effects = store.apply(event)
        apply(effects)
    }

    func edit(_ text: String, selection: AmapoaniCore.TextRange? = nil) {
        let range = selection ?? AmapoaniCore.TextRange(location: text.utf16.count, length: 0)
        send(.changeDraft(text: text, selection: range))
    }

    func finish() {
        send(.finishDictation)
    }

    func cancel() {
        send(.cancelDictation)
    }

    func togglePause() {
        send(.toggleDictationPause)
    }

    func retry() {
        guard let taskID = store.state.activeTaskID else { return }
        send(.retryDictation(taskID: taskID))
    }

    func discard() {
        guard let taskID = store.state.activeTaskID else { return }
        send(.discardDictation(taskID: taskID))
    }
}

@MainActor
final class TestRig {
    let capture: FakeDictationCapture
    let transcriber: ScriptedSpeechTranscriber
    let deliverer: FakeDestinationDeliverer
    let clock: ManualDictationClock
    let store: InteractionStore
    let coordinator: DictationCoordinator
    let harness: StoreHarness
    let log: EventLog

    init(
        permission: Bool = true,
        permissionDelayNanoseconds: UInt64 = 0,
        permissionProbe: (@MainActor (FakeDestinationDeliverer) async -> Void)? = nil,
        language: AmapoaniCore.SpeechLanguage = .english,
        result: TranscriptionResult = TranscriptionResult(text: "Hello world", words: []),
        captureDelayNanoseconds: UInt64 = 0,
        checkDelayNanoseconds: UInt64 = 0,
        deliverDelayNanoseconds: UInt64 = 0,
        deliveryTimeoutSeconds: Double = 15
    ) {
        capture = FakeDictationCapture()
        transcriber = ScriptedSpeechTranscriber(defaultResult: result)
        let fakeDeliverer = FakeDestinationDeliverer(
            captureDelayNanoseconds: captureDelayNanoseconds,
            checkDelayNanoseconds: checkDelayNanoseconds,
            deliverDelayNanoseconds: deliverDelayNanoseconds)
        deliverer = fakeDeliverer
        clock = ManualDictationClock()
        store = InteractionStore()
        coordinator = DictationCoordinator(
            transcriber: transcriber,
            capture: capture,
            deliverer: fakeDeliverer,
            clock: clock,
            language: { language },
            microphonePermission: {
                if let permissionProbe {
                    await permissionProbe(fakeDeliverer)
                }
                if permissionDelayNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: permissionDelayNanoseconds)
                }
                return permission
            },
            deliveryTimeoutSeconds: deliveryTimeoutSeconds)
        harness = StoreHarness(store: store, coordinator: coordinator)
        log = harness.log
    }

    func startAndWait(
        expanded: Bool,
        destination: DictationDestination = .none,
        timeout: TimeInterval = 1
    ) async throws -> SpeechTaskID {
        let taskID = harness.start(expanded: expanded, destination: destination)
        let ready = await waitFor(timeout: timeout) {
            self.capture.resumeCount > 0 && self.capture.isRecording
        }
        try #require(ready, "Recording did not start; events: \(log.events)")
        return taskID
    }

    func emitTone(
        seconds: Double,
        amplitude: Float = 0.4,
        frequency: Double = 440,
        sampleRate: Double = 16_000
    ) {
        let count = max(0, Int(sampleRate * seconds))
        let samples = makeTone(
            count: count, sampleRate: sampleRate, frequency: frequency, amplitude: amplitude)
        capture.emit(samples)
    }

    func emitSilence(seconds: Double, sampleRate: Double = 16_000) {
        let count = max(0, Int(sampleRate * seconds))
        capture.emit([Float](repeating: 0, count: count))
    }

    func advance(_ milliseconds: UInt64 = 50) async {
        clock.advance(milliseconds: milliseconds)
        await Task.yield()
        try? await Task.sleep(nanoseconds: 1_000_000)
    }

    func advanceUntil(
        timeout: TimeInterval = 2,
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            clock.advance(milliseconds: 50)
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return condition()
    }

    func advanceUntilRequests(
        atLeast count: Int,
        timeout: TimeInterval = 2
    ) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while ContinuousClock.now < deadline {
            if await transcriber.requestCount() >= count { return true }
            clock.advance(milliseconds: 50)
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return await transcriber.requestCount() >= count
    }

    func waitForRequests(atLeast count: Int, timeout: TimeInterval = 2) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while ContinuousClock.now < deadline {
            if await transcriber.requestCount() >= count { return true }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return await transcriber.requestCount() >= count
    }

    func waitForDeliverCalls(atLeast count: Int, timeout: TimeInterval = 2) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while ContinuousClock.now < deadline {
            if await deliverer.deliverCount >= count { return true }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return await deliverer.deliverCount >= count
    }
}

func makeTone(    count: Int,
    sampleRate: Double = 16_000,
    frequency: Double = 440,
    amplitude: Float = 0.4
) -> [Float] {
    guard count > 0 else { return [] }
    return (0..<count).map { index in
        let phase = 2 * Double.pi * frequency * Double(index) / sampleRate
        return amplitude * Float(sin(phase))
    }
}

@MainActor
func waitFor(
    timeout: TimeInterval = 1,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
    while ContinuousClock.now < deadline {
        if condition() { return true }
        await Task.yield()
        try? await Task.sleep(nanoseconds: 1_000_000)
    }
    return condition()
}

@MainActor
func settle() async {
    for _ in 0..<4 {
        await Task.yield()
    }
}

struct PreviewDifference: Hashable {
    let preview: String?
    let final: String?
}

func previewDifferences(_ preview: [String], _ final: [String]) -> [PreviewDifference] {
    let n = preview.count
    let m = final.count
    if n == 0 { return [] }
    var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
    for j in 0...m { dp[0][j] = j }
    for i in 1...n {
        dp[i][0] = i
        if m >= 1 {
            for j in 1...m {
                let cost = preview[i - 1] == final[j - 1] ? 0 : 1
                dp[i][j] = min(dp[i - 1][j] + 1, dp[i][j - 1] + 1, dp[i - 1][j - 1] + cost)
            }
        }
    }
    var bestEnd = 0
    if m >= 1 {
        for j in 1...m where dp[n][j] < dp[n][bestEnd] {
            bestEnd = j
        }
    }
    var differences: [PreviewDifference] = []
    var i = n
    var j = bestEnd
    while i > 0 || j > 0 {
        if i > 0, j > 0, preview[i - 1] == final[j - 1], dp[i][j] == dp[i - 1][j - 1] {
            i -= 1
            j -= 1
        } else if i > 0, j > 0, dp[i][j] == dp[i - 1][j - 1] + 1 {
            differences.append(PreviewDifference(preview: preview[i - 1], final: final[j - 1]))
            i -= 1
            j -= 1
        } else if i > 0, dp[i][j] == dp[i - 1][j] + 1 {
            differences.append(PreviewDifference(preview: preview[i - 1], final: nil))
            i -= 1
        } else {
            differences.append(PreviewDifference(preview: nil, final: final[j - 1]))
            j -= 1
        }
    }
    return differences.reversed()
}

func previewDifferenceCount(_ preview: [String], _ final: [String]) -> Int {
    previewDifferences(preview, final).count
}
