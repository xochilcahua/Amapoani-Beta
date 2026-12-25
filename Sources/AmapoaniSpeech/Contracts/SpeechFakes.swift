import Foundation

public actor FakeSpeechSynthesizer: SpeechSynthesizer {
    public var chunkCount: Int
    public var samplesPerChunk: Int
    public var sampleRate: Int
    public var firstChunkDelayNanoseconds: UInt64
    public var chunkDelayNanoseconds: UInt64
    public var amplitude: Float
    public var frequency: Double
    public var emitWords: Bool
    public var preparationError: SpeechError?
    public var synthesisError: SpeechError?
    public var requestValidator: (@Sendable (SynthesisRequest) -> SpeechError?)?
    public private(set) var prepareCount = 0
    public private(set) var requested: [SynthesisRequest] = []
    public private(set) var producedChunks = 0
    public private(set) var cancelCount = 0

    public init(
        chunkCount: Int = 1,
        samplesPerChunk: Int = 2400,
        sampleRate: Int = SynthesisRequest.sampleRate,
        firstChunkDelayNanoseconds: UInt64 = 0,
        chunkDelayNanoseconds: UInt64 = 0,
        amplitude: Float = 0.25,
        frequency: Double = 440,
        emitWords: Bool = true,
        preparationError: SpeechError? = nil,
        synthesisError: SpeechError? = nil
    ) {
        self.chunkCount = chunkCount
        self.samplesPerChunk = samplesPerChunk
        self.sampleRate = sampleRate
        self.firstChunkDelayNanoseconds = firstChunkDelayNanoseconds
        self.chunkDelayNanoseconds = chunkDelayNanoseconds
        self.amplitude = amplitude
        self.frequency = frequency
        self.emitWords = emitWords
        self.preparationError = preparationError
        self.synthesisError = synthesisError
    }

    public func prepare() async throws {
        prepareCount += 1
        if let preparationError { throw preparationError }
    }

    public func reset() {
        prepareCount = 0
        requested = []
        producedChunks = 0
        cancelCount = 0
    }

    public func setRequestValidator(_ validator: (@Sendable (SynthesisRequest) -> SpeechError?)?) {
        requestValidator = validator
    }

    public nonisolated func synthesize(_ request: SynthesisRequest) -> AsyncThrowingStream<SpeechAudioChunk, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingOldest(1)) { continuation in
            let channel = SpeechWorkerSynthesisChannel(continuation: continuation, limitSeconds: 9)
            let task = Task {
                await channel.start()
                await self.run(request, channel: channel)
            }
            continuation.onTermination = { _ in
                task.cancel()
                Task {
                    await channel.cancel()
                }
            }
        }
    }

    private func run(
        _ request: SynthesisRequest,
        channel: SpeechWorkerSynthesisChannel
    ) async {
        requested.append(request)
        if let error = requestValidator?(request) ?? synthesisError {
            await channel.fail(error)
            return
        }
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            await channel.finish()
            return
        }
        let words = emitWords ? Self.words(in: request.text) : []
        let chunkCount = max(1, self.chunkCount)
        let totalSamples = max(1, samplesPerChunk) * chunkCount
        let secondsPerSample = 1.0 / Double(max(1, sampleRate))
        let wordsPerChunk = words.isEmpty ? 0 : max(1, Int(ceil(Double(words.count) / Double(chunkCount))))
        do {
            for chunkIndex in 0..<chunkCount {
                try Task.checkCancellation()
                let delay =
                    chunkIndex == 0 ? firstChunkDelayNanoseconds : chunkDelayNanoseconds
                if delay > 0 {
                    try await Task.sleep(nanoseconds: delay)
                }
                try Task.checkCancellation()
                let offset = samplesPerChunk * chunkIndex
                let samples = (0..<samplesPerChunk).map { index -> Float in
                    if amplitude == 0 { return 0 }
                    let phase = 2 * Double.pi * frequency * Double(offset + index) * secondsPerSample
                    return amplitude * Float(sin(phase))
                }
                let start = Double(offset) * secondsPerSample
                let end = Double(offset + samplesPerChunk) * secondsPerSample
                let chunkWords: [SpeechWord]
                if wordsPerChunk > 0 {
                    let lower = chunkIndex * wordsPerChunk
                    let upper = min(words.count, lower + wordsPerChunk)
                    if lower < upper {
                        let slice = Array(words[lower..<upper])
                        let step = (end - start) / Double(slice.count)
                        chunkWords = slice.enumerated().map { index, word in
                            SpeechWord(
                                text: word.text,
                                range: word.range,
                                startTime: start + Double(index) * step,
                                endTime: start + Double(index + 1) * step)
                        }
                    } else {
                        chunkWords = []
                    }
                } else {
                    chunkWords = []
                }
                producedChunks += 1
                let accepted = await channel.enqueue(
                    SpeechAudioChunk(
                        samples: samples,
                        sampleRate: sampleRate,
                        startTime: start,
                        words: chunkWords))
                guard accepted else {
                    cancelCount += 1
                    await channel.cancel()
                    return
                }
            }
            _ = totalSamples
            await channel.finish()
        } catch is CancellationError {
            cancelCount += 1
            await channel.cancel()
        } catch {
            let speech = error as? SpeechError ?? SpeechError.engineFailure(error.localizedDescription)
            await channel.fail(speech)
        }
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
                        startTime: Double(result.count),
                        endTime: Double(result.count + 1)))
            }
        }
        return result
    }
}

public actor FakeSpeechTranscriber: SpeechTranscriber {
    public var result: TranscriptionResult
    public var delayNanoseconds: UInt64
    public var preparationError: SpeechError?
    public var transcriptionError: SpeechError?
    public var requestValidator: (@Sendable (TranscriptionRequest) -> SpeechError?)?
    public private(set) var prepareCount = 0
    public private(set) var requested: [TranscriptionRequest] = []

    public init(
        result: TranscriptionResult = FakeSpeechTranscriber.defaultResult,
        delayNanoseconds: UInt64 = 0,
        preparationError: SpeechError? = nil,
        transcriptionError: SpeechError? = nil
    ) {
        self.result = result
        self.delayNanoseconds = delayNanoseconds
        self.preparationError = preparationError
        self.transcriptionError = transcriptionError
    }

    public static let defaultResult = TranscriptionResult(
        text: "Fake transcription.",
        words: [
            SpeechWord(text: "Fake", range: UTF16Range(location: 0, length: 4), startTime: 0, endTime: 0.2),
            SpeechWord(text: "transcription", range: UTF16Range(location: 5, length: 13), startTime: 0.2, endTime: 0.7),
            SpeechWord(text: ".", range: UTF16Range(location: 18, length: 1), startTime: 0.7, endTime: 0.75),
        ])

    public func prepare() async throws {
        prepareCount += 1
        if let preparationError { throw preparationError }
    }

    public func reset() {
        prepareCount = 0
        requested = []
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        if request.sampleRate != TranscriptionRequest.sampleRate {
            throw SpeechError.invalidSampleRate(
                expected: TranscriptionRequest.sampleRate, actual: request.sampleRate)
        }
        if let error = requestValidator?(request) ?? transcriptionError {
            throw error
        }
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        requested.append(request)
        return result
    }
}
