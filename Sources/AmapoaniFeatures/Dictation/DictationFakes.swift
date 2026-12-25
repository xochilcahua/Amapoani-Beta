import Foundation
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop

@MainActor
public final class ManualDictationClock: DictationClock {
    public private(set) var nowMilliseconds: UInt64
    private var nextWaiterID: UInt64 = 0
    private var waiters: [UInt64: (deadline: UInt64, continuation: CheckedContinuation<Void, Never>)] = [:]

    public init(nowMilliseconds: UInt64 = 0) {
        self.nowMilliseconds = nowMilliseconds
    }

    public func sleep(milliseconds: UInt64) async {
        if Task.isCancelled { return }
        let deadline = nowMilliseconds &+ milliseconds
        if deadline <= nowMilliseconds { return }
        nextWaiterID &+= 1
        let id = nextWaiterID
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if Task.isCancelled {
                    continuation.resume()
                    return
                }
                waiters[id] = (deadline, continuation)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancel(id)
            }
        }
    }

    public func advance(milliseconds: UInt64) {
        nowMilliseconds &+= milliseconds
        let due = waiters.filter { $0.value.deadline <= nowMilliseconds }.map(\.key).sorted()
        for id in due {
            guard let waiter = waiters.removeValue(forKey: id) else { continue }
            waiter.continuation.resume()
        }
    }

    public var waiterCount: Int {
        waiters.count
    }

    private func cancel(_ id: UInt64) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.continuation.resume()
    }
}

@MainActor
public final class FakeDictationCapture: DictationCapturing {
    public private(set) var samplesStorage: [Float] = []
    public private(set) var droppedFrames: Int = 0
    public var onFramesLost: ((Int) -> Void)?
    public var onTimeLimitReached: (() -> Void)?
    public var onStateChange: ((AudioCaptureState) -> Void)?
    public var resumeError: Error?
    public var onResume: (() -> Void)?
    public private(set) var resumeCount = 0
    public private(set) var pauseCount = 0
    public private(set) var resetCount = 0
    public private(set) var state: AudioCaptureState = .idle
    public private(set) var isRecording = false

    public init() {}

    public var frameCount: Int {
        samplesStorage.count
    }

    public func resume() throws {
        resumeCount += 1
        onResume?()
        if let resumeError { throw resumeError }
        state = .recording
        isRecording = true
        onStateChange?(.recording)
    }

    public func pause() {
        pauseCount += 1
        guard state == .recording else { return }
        state = .paused
        isRecording = false
        onStateChange?(.paused)
    }

    public func reset() {
        resetCount += 1
        samplesStorage.removeAll(keepingCapacity: false)
        droppedFrames = 0
        state = .idle
        isRecording = false
        onStateChange?(.idle)
    }

    public func samples(in range: Range<Int>?) -> [Float] {
        guard !samplesStorage.isEmpty else { return [] }
        let lower = max(0, range?.lowerBound ?? 0)
        let upper = min(samplesStorage.count, max(lower, range?.upperBound ?? samplesStorage.count))
        guard lower < upper else { return [] }
        return Array(samplesStorage[lower..<upper])
    }

    public func emit(_ samples: [Float]) {
        guard isRecording else { return }
        samplesStorage.append(contentsOf: samples)
    }

    public func forceEmit(_ samples: [Float]) {
        samplesStorage.append(contentsOf: samples)
    }

    public func simulateFramesLost(_ count: Int) {
        droppedFrames += count
        onFramesLost?(count)
    }

    public func simulateTimeLimit() {
        if state == .recording {
            state = .paused
            isRecording = false
        }
        onTimeLimitReached?()
    }

    public func simulateInputUnavailable() {
        state = .inputUnavailable
        isRecording = false
        onStateChange?(.inputUnavailable)
    }
}

public actor FakeDestinationDeliverer: Delivering {
    public var captureResult: DestinationCapture
    public var checkResult: DestinationCheck
    public var deliveryResult: DeliveryResult
    public var captureDelayNanoseconds: UInt64
    public var checkDelayNanoseconds: UInt64
    public var deliverDelayNanoseconds: UInt64
    public var holdCapture: Bool
    private var captureWaiters: [CheckedContinuation<Void, Never>] = []
    public private(set) var captureCount = 0
    public private(set) var checkCount = 0
    public private(set) var deliverCount = 0
    public private(set) var checkedDestinations: [Destination] = []
    public private(set) var deliveredTexts: [String] = []
    public private(set) var deliveredDestinations: [Destination] = []

    public init(
        captureResult: DestinationCapture = .none,
        checkResult: DestinationCheck = .verified,
        deliveryResult: DeliveryResult = .delivered,
        captureDelayNanoseconds: UInt64 = 0,
        checkDelayNanoseconds: UInt64 = 0,
        deliverDelayNanoseconds: UInt64 = 0,
        holdCapture: Bool = false
    ) {
        self.captureResult = captureResult
        self.checkResult = checkResult
        self.deliveryResult = deliveryResult
        self.captureDelayNanoseconds = captureDelayNanoseconds
        self.checkDelayNanoseconds = checkDelayNanoseconds
        self.deliverDelayNanoseconds = deliverDelayNanoseconds
        self.holdCapture = holdCapture
    }

    public static func makeDestination(named name: String) -> Destination {
        let application = DesktopApplication(
            processIdentifier: 4_242,
            bundleIdentifier: "com.example.dictation",
            localizedName: name,
            bundleURL: nil,
            launchDate: Date(timeIntervalSince1970: 0),
            isTerminated: false)
        return Destination(
            application: application,
            window: AccessibilityElement(101),
            field: AccessibilityElement(102),
            contents: "",
            range: TextRange(location: 0, length: 0),
            insertion: .accessibility)
    }

    public static func verifiedCapture(named name: String) -> DestinationCapture {
        .destination(makeDestination(named: name))
    }

    public func configure(
        capture: DestinationCapture? = nil,
        check: DestinationCheck? = nil,
        delivery: DeliveryResult? = nil
    ) {
        if let capture { captureResult = capture }
        if let check { checkResult = check }
        if let delivery { deliveryResult = delivery }
    }

    public func setCaptureDelay(nanoseconds: UInt64) {
        captureDelayNanoseconds = nanoseconds
    }

    public func setCheckDelay(nanoseconds: UInt64) {
        checkDelayNanoseconds = nanoseconds
    }

    public func setDeliverDelay(nanoseconds: UInt64) {
        deliverDelayNanoseconds = nanoseconds
    }

    public func setHoldCapture(_ hold: Bool) {
        holdCapture = hold
    }

    public func releaseCapture() {
        let waiters = captureWaiters
        captureWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    public func resetCounters() {
        captureCount = 0
        checkCount = 0
        deliverCount = 0
        checkedDestinations = []
        deliveredTexts = []
        deliveredDestinations = []
    }

    public func captureDestination() async -> DestinationCapture {
        captureCount += 1
        if holdCapture {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                captureWaiters.append(continuation)
            }
        }
        if captureDelayNanoseconds > 0 {
            do {
                try await Task.sleep(nanoseconds: captureDelayNanoseconds)
            } catch {
                return .unavailable
            }
        }
        if Task.isCancelled { return .unavailable }
        return captureResult
    }

    public func checkDestination(_ destination: Destination) async -> DestinationCheck {
        checkCount += 1
        checkedDestinations.append(destination)
        if checkDelayNanoseconds > 0 {
            do {
                try await Task.sleep(nanoseconds: checkDelayNanoseconds)
            } catch {
                return .unavailable
            }
        }
        if Task.isCancelled { return .unavailable }
        return checkResult
    }

    public func deliver(_ text: String, to destination: Destination) async -> DeliveryResult {
        await deliver(text, to: destination, committed: {})
    }

    public func deliver(
        _ text: String,
        to destination: Destination,
        committed: @escaping @Sendable () -> Void
    ) async -> DeliveryResult {
        deliverCount += 1
        committed()
        if deliverDelayNanoseconds > 0 {
            do {
                try await Task.sleep(nanoseconds: deliverDelayNanoseconds)
            } catch {
                return .failed(.cancelled)
            }
        }
        if Task.isCancelled { return .failed(.cancelled) }
        deliveredTexts.append(text)
        deliveredDestinations.append(destination)
        return deliveryResult
    }
}

public actor ScriptedSpeechTranscriber: SpeechTranscriber {
    public var defaultResult: TranscriptionResult
    public var error: SpeechError?
    public var prepareError: SpeechError?
    public var delayNanoseconds: UInt64
    public var handler: (@Sendable (TranscriptionRequest) async throws -> TranscriptionResult)?
    public private(set) var prepareCount = 0
    public private(set) var requests: [TranscriptionRequest] = []
    public private(set) var cancellationCount = 0

    public init(
        defaultResult: TranscriptionResult = .empty,
        error: SpeechError? = nil,
        prepareError: SpeechError? = nil,
        delayNanoseconds: UInt64 = 0
    ) {
        self.defaultResult = defaultResult
        self.error = error
        self.prepareError = prepareError
        self.delayNanoseconds = delayNanoseconds
    }

    public func prepare() async throws {
        prepareCount += 1
        if let prepareError { throw prepareError }
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        requests.append(request)
        if let error { throw error }
        if delayNanoseconds > 0 {
            do {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            } catch {
                cancellationCount += 1
                throw CancellationError()
            }
        }
        if let handler {
            do {
                return try await handler(request)
            } catch is CancellationError {
                cancellationCount += 1
                throw CancellationError()
            }
        }
        return defaultResult
    }

    public func setHandler(_ newHandler: (@Sendable (TranscriptionRequest) async throws -> TranscriptionResult)?) {
        handler = newHandler
    }

    public func setError(_ newError: SpeechError?) {
        error = newError
    }

    public func setDefaultResult(_ result: TranscriptionResult) {
        defaultResult = result
    }

    public func setDelay(nanoseconds: UInt64) {
        delayNanoseconds = nanoseconds
    }

    public func setPrepareError(_ newError: SpeechError?) {
        prepareError = newError
    }

    public func reset() {
        requests = []
        cancellationCount = 0
        prepareCount = 0
    }

    public func requestCount() -> Int {
        requests.count
    }

    public func request(at index: Int) -> TranscriptionRequest? {
        guard requests.indices.contains(index) else { return nil }
        return requests[index]
    }
}
