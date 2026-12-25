import Foundation
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop

@MainActor
public final class ManualReadingClock: ReadingClock {
    private struct Waiter {
        let deadline: UInt64
        let continuation: CheckedContinuation<Void, Never>
    }

    public private(set) var nowMilliseconds: UInt64
    private var waiters: [UUID: Waiter] = [:]

    public init(nowMilliseconds: UInt64 = 0) {
        self.nowMilliseconds = nowMilliseconds
    }

    public func sleep(milliseconds: UInt64) async {
        guard milliseconds > 0 else { return }
        if Task.isCancelled { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    let deadline = nowMilliseconds &+ milliseconds
                    waiters[id] = Waiter(deadline: deadline, continuation: continuation)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id) }
        }
    }

    public func advance(milliseconds: UInt64) {
        nowMilliseconds &+= milliseconds
        let ready = waiters.filter { $0.value.deadline <= nowMilliseconds }
        for (id, waiter) in ready {
            waiters.removeValue(forKey: id)
            waiter.continuation.resume()
        }
    }

    public var waiterCount: Int {
        waiters.count
    }

    private func cancel(_ id: UUID) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.continuation.resume()
    }
}

public actor StaticSelectionReader: SelectionReadingProviding {
    public var result: SelectionReading
    public var delayNanoseconds: UInt64
    public private(set) var readCount = 0

    public init(result: SelectionReading = .empty, delayNanoseconds: UInt64 = 0) {
        self.result = result
        self.delayNanoseconds = delayNanoseconds
    }

    public func setResult(_ result: SelectionReading, delayNanoseconds: UInt64 = 0) {
        self.result = result
        self.delayNanoseconds = delayNanoseconds
    }

    public func readSelection() async -> SelectionReading {
        readCount += 1
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return result
    }
}

@MainActor
public final class FakeReadingPlayback: ReadingPlayback {
    public var onEnd: (() -> Void)?
    public var onError: ((AudioError) -> Void)?
    public private(set) var duration: Double = 0
    public private(set) var position: Double = 0
    public var speed: Float = 1
    public private(set) var isFinishedAppending = false
    public private(set) var isPlaying = false
    public var appendError: AudioError?
    public var playError: AudioError?
    public var seekError: AudioError?
    public private(set) var appendedChunks: [SpeechAudioChunk] = []
    public private(set) var stopCount = 0
    public private(set) var playCount = 0
    public private(set) var pauseCount = 0
    public private(set) var finishCount = 0
    public private(set) var seekRequests: [Double] = []
    private var endNotified = false
    private var pendingSeekTarget: Double?
    private var pendingSeekResume = false

    public init() {}

    public func append(_ chunk: SpeechAudioChunk) throws {
        if let appendError { throw appendError }
        if isFinishedAppending { throw AudioError.playbackFinished }
        guard !chunk.samples.isEmpty else { return }
        appendedChunks.append(chunk)
        duration += chunk.duration
        if let target = pendingSeekTarget, duration + 1e-9 >= target {
            pendingSeekTarget = nil
            let resume = pendingSeekResume
            pendingSeekResume = false
            position = min(target, duration)
            endNotified = false
            isPlaying = resume && duration > 0
            checkEnd()
        }
    }

    public func finish() {
        guard !isFinishedAppending else { return }
        finishCount += 1
        isFinishedAppending = true
        if pendingSeekTarget != nil {
            pendingSeekTarget = nil
            pendingSeekResume = false
            position = duration
            endNotified = false
            isPlaying = false
        }
        checkEnd()
    }

    public func play() throws {
        if let playError { throw playError }
        if pendingSeekTarget != nil {
            pendingSeekResume = true
            return
        }
        guard duration > 0 else { return }
        playCount += 1
        isPlaying = true
        if isFinishedAppending && position >= duration {
            checkEnd()
        }
    }

    public func pause() {
        guard isPlaying else { return }
        pauseCount += 1
        isPlaying = false
    }

    public func seek(to time: Double, resume: Bool) throws {
        guard time.isFinite else { throw AudioError.invalidSeek(time) }
        if let seekError { throw seekError }
        seekRequests.append(time)
        guard time > 0 else {
            pendingSeekTarget = nil
            pendingSeekResume = false
            position = 0
            endNotified = false
            isPlaying = false
            return
        }
        if duration <= 0 || time > duration + 1e-9 {
            pendingSeekTarget = time
            pendingSeekResume = resume
            position = duration
            endNotified = false
            isPlaying = false
            if isFinishedAppending {
                pendingSeekTarget = nil
                checkEnd()
            }
            return
        }
        pendingSeekTarget = nil
        pendingSeekResume = false
        let clamped = min(max(0, time), duration)
        position = clamped
        if clamped < duration { endNotified = false }
        isPlaying = resume && duration > 0
    }

    public func stop() {
        stopCount += 1
        duration = 0
        position = 0
        isFinishedAppending = false
        isPlaying = false
        appendedChunks.removeAll()
        endNotified = false
        pendingSeekTarget = nil
        pendingSeekResume = false
    }

    public func advance(seconds: Double) {
        guard isPlaying, seconds > 0 else { return }
        position = min(duration, position + seconds)
        if duration - position < 1e-9 {
            position = duration
        }
        checkEnd()
    }

    public func complete() {
        position = duration
        isPlaying = false
        checkEnd()
    }

    public func fail(_ error: AudioError) {
        isPlaying = false
        onError?(error)
    }

    private func checkEnd() {
        guard isFinishedAppending, duration > 0, !endNotified, position >= duration else { return }
        endNotified = true
        isPlaying = false
        onEnd?()
    }
}

public actor FakeReadingSynthesizer: SpeechSynthesizer {
    public let chunkCount: Int
    public let samplesPerChunk: Int
    public let sampleRate: Int
    public let amplitude: Float
    public let firstChunkDelayNanoseconds: UInt64
    public let chunkDelayNanoseconds: UInt64
    public let preparationDelayNanoseconds: UInt64
    public let preparationError: SpeechError?
    public let synthesisError: SpeechError?
    public let emitWords: Bool
    public let timedWordLimit: Int?
    public let wordChunkLimit: Int?
    public let failureAfterChunks: Int?
    public let failure: SpeechError
    public let fixedChunks: [SpeechAudioChunk]?
    public private(set) var prepareCount = 0
    public private(set) var requested: [SynthesisRequest] = []
    public private(set) var producedChunks = 0
    public private(set) var producedWords: [SpeechWord] = []
    public private(set) var cancelCount = 0

    public init(
        chunkCount: Int = 1,
        samplesPerChunk: Int = 24_000,
        sampleRate: Int = 24_000,
        amplitude: Float = 0.25,
        firstChunkDelayNanoseconds: UInt64 = 0,
        chunkDelayNanoseconds: UInt64 = 0,
        preparationDelayNanoseconds: UInt64 = 0,
        preparationError: SpeechError? = nil,
        synthesisError: SpeechError? = nil,
        emitWords: Bool = true,
        timedWordLimit: Int? = nil,
        wordChunkLimit: Int? = nil,
        failureAfterChunks: Int? = nil,
        failure: SpeechError = .engineFailure("engine failed"),
        fixedChunks: [SpeechAudioChunk]? = nil
    ) {
        self.chunkCount = max(1, chunkCount)
        self.samplesPerChunk = max(1, samplesPerChunk)
        self.sampleRate = sampleRate
        self.amplitude = amplitude
        self.firstChunkDelayNanoseconds = firstChunkDelayNanoseconds
        self.chunkDelayNanoseconds = chunkDelayNanoseconds
        self.preparationDelayNanoseconds = preparationDelayNanoseconds
        self.preparationError = preparationError
        self.synthesisError = synthesisError
        self.emitWords = emitWords
        self.timedWordLimit = timedWordLimit
        self.wordChunkLimit = wordChunkLimit
        self.failureAfterChunks = failureAfterChunks
        self.failure = failure
        self.fixedChunks = fixedChunks
    }

    public func prepare() async throws {
        prepareCount += 1
        if preparationDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: preparationDelayNanoseconds)
        }
        if let preparationError { throw preparationError }
    }

    public nonisolated func synthesize(
        _ request: SynthesisRequest
    ) -> AsyncThrowingStream<SpeechAudioChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.run(request, continuation: continuation)
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func run(
        _ request: SynthesisRequest,
        continuation: AsyncThrowingStream<SpeechAudioChunk, Error>.Continuation
    ) async {
        requested.append(request)
        if let synthesisError {
            continuation.finish(throwing: synthesisError)
            return
        }
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            continuation.finish()
            return
        }
        do {
            if let fixedChunks {
                for (index, chunk) in fixedChunks.enumerated() {
                    try await delayForChunk(index)
                    if let limit = failureAfterChunks, producedChunks >= limit {
                        throw failure
                    }
                    producedChunks += 1
                    producedWords.append(contentsOf: chunk.words)
                    continuation.yield(chunk)
                }
                if let limit = failureAfterChunks, producedChunks >= limit {
                    throw failure
                }
            } else {
                let chunks = makeChunks(for: request)
                for (index, chunk) in chunks.enumerated() {
                    try await delayForChunk(index)
                    if let limit = failureAfterChunks, producedChunks >= limit {
                        throw failure
                    }
                    producedChunks += 1
                    producedWords.append(contentsOf: chunk.words)
                    continuation.yield(chunk)
                }
                if let limit = failureAfterChunks, producedChunks >= limit {
                    throw failure
                }
            }
            continuation.finish()
        } catch is CancellationError {
            cancelCount += 1
            continuation.finish(throwing: CancellationError())
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func delayForChunk(_ index: Int) async throws {
        try Task.checkCancellation()
        let delay = index == 0 ? firstChunkDelayNanoseconds : chunkDelayNanoseconds
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        try Task.checkCancellation()
    }

    private func makeChunks(for request: SynthesisRequest) -> [SpeechAudioChunk] {
        var words = emitWords ? Self.words(in: request.text) : []
        if let timedWordLimit {
            words = Array(words.prefix(max(0, timedWordLimit)))
        }
        let chunkDuration = Double(samplesPerChunk) / Double(max(1, sampleRate))
        let wordChunks = min(chunkCount, max(1, wordChunkLimit ?? chunkCount))
        let wordsPerChunk = words.isEmpty ? 0 : Int(ceil(Double(words.count) / Double(wordChunks)))
        var result: [SpeechAudioChunk] = []
        for index in 0..<chunkCount {
            let chunkStart = Double(index) * chunkDuration
            let chunkEnd = chunkStart + chunkDuration
            let samples = [Float](repeating: amplitude, count: samplesPerChunk)
            var chunkWords: [SpeechWord] = []
            if wordsPerChunk > 0 && index < wordChunks {
                let lower = index * wordsPerChunk
                let upper = min(words.count, lower + wordsPerChunk)
                if lower < upper {
                    let slice = Array(words[lower..<upper])
                    let step = (chunkEnd - chunkStart) / Double(slice.count)
                    chunkWords = slice.enumerated().map { offset, word in
                        SpeechWord(
                            text: word.text,
                            range: word.range,
                            startTime: chunkStart + Double(offset) * step,
                            endTime: chunkStart + Double(offset + 1) * step)
                    }
                }
            }
            result.append(
                SpeechAudioChunk(
                    samples: samples,
                    sampleRate: sampleRate,
                    startTime: chunkStart,
                    words: chunkWords))
        }
        return result
    }

    private static func words(in text: String) -> [SpeechWord] {
        let ns = text as NSString
        var result: [SpeechWord] = []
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
                let range = UTF16Range(location: start, length: index - start)
                result.append(
                    SpeechWord(
                        text: ns.substring(with: range.nsRange),
                        range: range,
                        startTime: 0,
                        endTime: 0))
            }
        }
        return result
    }
}
