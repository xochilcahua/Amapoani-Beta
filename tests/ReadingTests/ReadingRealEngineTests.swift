import Darwin
import Foundation
import Testing
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop
import AmapoaniFeatures

@MainActor
private final class TimingOutputDevice: AudioOutputDevice {
    var onConfigurationChange: (() -> Void)?
    var isRunning = false
    var position: Int64 = 0
    var firstScheduleNanoseconds: UInt64?
    var scheduleCount = 0

    func configure(sampleRate: Int) throws {
        guard sampleRate >= 8_000, sampleRate <= 96_000 else {
            throw AudioError.unsupportedSampleRate(sampleRate)
        }
        position = 0
        isRunning = false
    }

    func schedule(_ slice: PlaybackSlice, completion: @escaping AudioPlaybackCompletion) {
        scheduleCount += 1
        if firstScheduleNanoseconds == nil {
            firstScheduleNanoseconds = DispatchTime.now().uptimeNanoseconds
        }
    }

    func play() throws {
        isRunning = true
    }

    func pause() {
        isRunning = false
    }

    func stop() {
        isRunning = false
        position = 0
    }

    func reset(toFrame frame: Int64) {
        position = max(0, frame)
        isRunning = false
    }

    func setSpeed(_ rate: Float) {}
}

private actor RecordingReadingSynthesizer: SpeechSynthesizer {
    private let inner: any SpeechSynthesizer
    private let source: NSString
    private var cursor = 0
    private var timeline = 0.0
    private(set) var words: [SpeechWord] = []
    private(set) var phraseSampleCounts: [Int] = []
    private(set) var phraseDurations: [Double] = []
    private(set) var phraseTrailingQuietSamples: [Int] = []
    private(set) var requestCount = 0

    init(inner: any SpeechSynthesizer, source: String) {
        self.inner = inner
        self.source = source as NSString
    }

    func prepare() async throws {
        try await inner.prepare()
    }

    nonisolated func synthesize(
        _ request: SynthesisRequest
    ) -> AsyncThrowingStream<SpeechAudioChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.forward(request, continuation: continuation)
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func forward(
        _ request: SynthesisRequest,
        continuation: AsyncThrowingStream<SpeechAudioChunk, Error>.Continuation
    ) async {
        requestCount += 1
        let searchRange = NSRange(location: cursor, length: source.length - cursor)
        let found = source.range(of: request.text, options: [], range: searchRange)
        let location = found.location == NSNotFound ? 0 : found.location
        if found.location != NSNotFound {
            cursor = found.location + found.length
        }
        let audioStart = timeline
        var phraseSamples = 0
        var phraseDuration = 0.0
        var trailingQuiet = 0
        do {
            for try await chunk in inner.synthesize(request) {
                for word in chunk.words {
                    words.append(
                        SpeechWord(
                            text: word.text,
                            range: UTF16Range(
                                location: word.range.location + location,
                                length: word.range.length),
                            startTime: audioStart + word.startTime,
                            endTime: audioStart + word.endTime))
                }
                for sample in chunk.samples {
                    if abs(sample) < 0.012 {
                        trailingQuiet += 1
                    } else {
                        trailingQuiet = 0
                    }
                }
                phraseSamples += chunk.samples.count
                phraseDuration += chunk.duration
                continuation.yield(chunk)
                try Task.checkCancellation()
            }
            timeline += phraseDuration
            phraseSampleCounts.append(phraseSamples)
            phraseDurations.append(phraseDuration)
            phraseTrailingQuietSamples.append(trailingQuiet)
            continuation.finish()
        } catch is CancellationError {
            continuation.finish(throwing: CancellationError())
        } catch {
            continuation.finish(throwing: error)
        }
    }
}

@MainActor
private final class RealEventRecorder {
    struct ProgressEvent {
        let elapsedMilliseconds: UInt64
        let range: TextRange?
        let positionMilliseconds: Double
        let afterSeek: Bool
        let wallNanoseconds: UInt64
    }

    var events: [ProgressEvent] = []
    var playing = false
    var finished = false
    var failure: String?
    var seenRanges: Set<TextRange> = []
    var shownRange: TextRange?
    var pendingSeekMark = false

    func record(_ event: ReadingCoordinatorEvent, playback: AudioPlayback) {
        switch event {
        case .playing:
            playing = true
        case .progress(_, let progress):
            let range = progress.spokenWordRange
            events.append(ProgressEvent(
                elapsedMilliseconds: progress.elapsedMilliseconds,
                range: range,
                positionMilliseconds: playback.position * 1_000,
                afterSeek: pendingSeekMark,
                wallNanoseconds: DispatchTime.now().uptimeNanoseconds))
            if let range { seenRanges.insert(range) }
            shownRange = range ?? shownRange
            pendingSeekMark = false
        case .finished:
            finished = true
        case .failed(_, let message):
            failure = message
        }
    }
}

@MainActor
private final class RealTimeSamples {
    var items: [(position: Double, shown: TextRange?)] = []
    var didSeek = false
    var done = false
}

@Suite("Real reading engine", .serialized)
struct ReadingRealEngineTests {
    static var kokoroDirectory: URL? {
        guard let root = ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"],
              !root.isEmpty else {
            return nil
        }
        let base = URL(fileURLWithPath: root, isDirectory: true)
        let candidates = [
            base,
            base.appendingPathComponent("Models", isDirectory: true),
            base.appendingPathComponent("home/.cache/fluidaudio/Models", isDirectory: true),
        ]
        for candidate in candidates {
            let marker = candidate
                .appendingPathComponent("kokoro-82m-coreml", isDirectory: true)
                .appendingPathComponent("ANE-v3", isDirectory: true)
            if FileManager.default.fileExists(atPath: marker.path) {
                return candidate
            }
        }
        return nil
    }

    static var kokoroAvailable: Bool {
        kokoroDirectory != nil
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        if sorted.count % 2 == 1 {
            return sorted[sorted.count / 2]
        }
        return (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    static func loadAverage() -> String {
        var averages = [Double](repeating: 0, count: 3)
        if getloadavg(&averages, 3) > 0 {
            return averages.map { String(format: "%.2f", $0) }.joined(separator: " ")
        }
        return "unknown"
    }

    @MainActor
    static func measureFirstSchedule(
        engine: KokoroSpeechSynthesizer,
        taskID: SpeechTaskID,
        text: String = "The ferry was already pulling away when Clara reached the pier."
    ) async throws -> Double {
        let device = TimingOutputDevice()
        let playback = AudioPlayback(device: device)
        let coordinator = ReadingCoordinator(
            synthesizer: engine,
            playback: playback,
            clock: SystemReadingClock(),
            settings: { ReadingSettings() }
        )
        let start = DispatchTime.now().uptimeNanoseconds
        coordinator.start(ReadingStart(
            taskID: taskID,
            request: ReadingRequest(
                source: .draft,
                text: text)))
        defer { coordinator.stop(taskID: taskID) }
        let deadline = DispatchTime.now().uptimeNanoseconds + 5_000_000_000
        while device.firstScheduleNanoseconds == nil
            && DispatchTime.now().uptimeNanoseconds < deadline
        {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 200_000)
        }
        let scheduled = try #require(device.firstScheduleNanoseconds)
        coordinator.stop(taskID: taskID)
        await Task.yield()
        return Double(scheduled - start) / 1_000_000
    }

    @MainActor
    @Test(
        "A 100,000-character passage starts sounding within 400 ms",
        .enabled(if: ReadingRealEngineTests.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func realLongPassageFirstSound() async throws {
        let directory = try #require(Self.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        let unit =
            "The ferry was already pulling away when Clara reached the pier. She stood there for a moment, laughing at herself. "
        var text = ""
        while text.utf16.count < 100_000 {
            text += unit
        }
        #expect(text.utf16.count >= 100_000)
        var times: [Double] = []
        for index in 0..<3 {
            times.append(try await Self.measureFirstSchedule(
                engine: engine,
                taskID: SpeechTaskID(rawValue: UInt64(980 + index)),
                text: text))
        }
        let median = Self.median(times)
        #expect(median <= 400, "100,000-character first sound \(median) ms")
        print("METRIC real_long_first_ms_median=\(String(format: "%.2f", median)) values=\(times.map { String(format: "%.1f", $0) }.joined(separator: ",")) loadavg=\(Self.loadAverage())")
    }

    @MainActor
    @Test(
        "Real-time reading with the system clock keeps the shown word within 100 ms",
        .enabled(if: ReadingRealEngineTests.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func realTimeHighlightDelay() async throws {
        let directory = try #require(Self.kokoroDirectory)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        let unit =
            "The ferry was already pulling away when Clara reached the pier. She stood there for a moment, laughing at herself, and then sat down on her suitcase to wait for the next one. "
        let text = String(repeating: unit, count: 6)
        var results: [(median: Double, p95: Double, max: Double)] = []
        for runIndex in 0..<3 {
            let recording = RecordingReadingSynthesizer(inner: engine, source: text)
            let device = FakeAudioOutputDevice()
            let playback = AudioPlayback(device: device)
            let coordinator = ReadingCoordinator(
                synthesizer: recording,
                playback: playback,
                clock: SystemReadingClock(),
                settings: { ReadingSettings() }
            )
            let recorder = RealEventRecorder()
            coordinator.onEvent = { event in
                recorder.record(event, playback: playback)
            }
            let samples = RealTimeSamples()
            let taskID = SpeechTaskID(rawValue: UInt64(990 + runIndex))
            coordinator.start(ReadingStart(
                taskID: taskID,
                request: ReadingRequest(source: .draft, text: text)))
            let driveTask = Task.detached {
                var elapsed = 0.0
                while elapsed < 120 {
                    try? await Task.sleep(nanoseconds: 10_000_000)
                    elapsed += 0.01
                    let keepGoing = await MainActor.run { () -> Bool in
                        if recorder.finished || (playback.isFinishedAppending && playback.position >= playback.duration) {
                            return false
                        }
                        let frames = Int64((0.01 * 24_000 * Double(playback.speed)).rounded())
                        device.advance(frames: frames)
                        samples.items.append((playback.position, recorder.shownRange))
                        if !samples.didSeek && playback.position >= 20 {
                            samples.didSeek = true
                            coordinator.seek(
                                taskID: taskID,
                                toMilliseconds: UInt64(playback.position * 1_000) - 3_000)
                        }
                        return true
                    }
                    if !keepGoing { break }
                }
            }
            await driveTask.value
            coordinator.stop(taskID: taskID)
            samples.done = true
            #expect(recorder.failure == nil, "failure \(recorder.failure ?? "")")
            #expect(recorder.finished)
            #expect(samples.didSeek)

            let recordedWords = await recording.words
            var ordered = recordedWords
            ordered.sort { $0.startTime < $1.startTime }
            var indexByRange: [TextRange: Int] = [:]
            for (index, word) in ordered.enumerated() {
                let range = TextRange(location: word.range.location, length: word.range.length)
                if indexByRange[range] == nil { indexByRange[range] = index }
            }
            var delays: [Double] = []
            var worst = ""
            var worstDelay = 0.0
            for sample in samples.items {
                let expected = lastWordIndex(at: sample.position, in: ordered)
                guard expected >= 0 else {
                    delays.append(0)
                    continue
                }
                var delay = 0.0
                if let shown = sample.shown, let shownIndex = indexByRange[shown], shownIndex < expected {
                    delay = max(0, (sample.position - ordered[expected].startTime) * 1_000)
                    if delay > worstDelay {
                        worstDelay = delay
                        worst =
                            "expected \(ordered[expected].text.debugDescription)"
                            + "@\(String(format: "%.2f", ordered[expected].startTime))"
                            + " shown \(ordered[shownIndex].text.debugDescription)"
                            + " at \(String(format: "%.2f", sample.position))"
                    }
                }
                delays.append(delay)
            }
            let sorted = delays.sorted()
            let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
            let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
            let maximum = sorted.last ?? 0
            #expect(maximum <= 100, "largest word delay \(maximum) \(worst)")
            results.append((median, p95, maximum))
            print("METRIC realtime_run=\(runIndex) samples=\(delays.count) median_ms=\(String(format: "%.2f", median)) p95_ms=\(String(format: "%.2f", p95)) max_ms=\(String(format: "%.2f", maximum)) loadavg=\(Self.loadAverage())")
        }
        #expect(results.count == 3)
    }

    @MainActor
    @Test(
        "Real engine first scheduled audio meets loaded and unloaded limits",
        .enabled(if: ReadingRealEngineTests.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func realFirstScheduleTiming() async throws {
        let directory = try #require(Self.kokoroDirectory)
        let loadedEngine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await loadedEngine.prepare()
        _ = try await Self.measureFirstSchedule(
            engine: loadedEngine, taskID: SpeechTaskID(rawValue: 900))
        var loaded: [Double] = []
        for index in 0..<9 {
            loaded.append(try await Self.measureFirstSchedule(
                engine: loadedEngine, taskID: SpeechTaskID(rawValue: UInt64(901 + index))))
        }
        let loadedMedian = Self.median(loaded)
        #expect(loadedMedian <= 400, "loaded median \(loadedMedian) ms")

        var unloaded: [Double] = []
        for index in 0..<9 {
            let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
            unloaded.append(try await Self.measureFirstSchedule(
                engine: engine, taskID: SpeechTaskID(rawValue: UInt64(920 + index))))
        }
        let unloadedMedian = Self.median(unloaded)
        #expect(unloadedMedian <= 2_500, "unloaded median \(unloadedMedian) ms")

        print("METRIC real_first_loaded_ms_median=\(String(format: "%.2f", loadedMedian)) runs=9 values=\(loaded.map { String(format: "%.1f", $0) }.joined(separator: ","))")
        print("METRIC real_first_unloaded_ms_median=\(String(format: "%.2f", unloadedMedian)) runs=9 values=\(unloaded.map { String(format: "%.1f", $0) }.joined(separator: ","))")
        print("METRIC real_first_loadavg=\(Self.loadAverage())")
    }

    @MainActor
    @Test(
        "Real engine highlights a five-minute passage within 100 ms across seeks and speed changes",
        .enabled(if: ReadingRealEngineTests.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func realFiveMinuteHighlight() async throws {
        let directory = try #require(Self.kokoroDirectory)
        let unit =
            "The ferry was already pulling away when Clara reached the pier. She stood there for a moment, laughing at herself, and then sat down on her suitcase to wait for the next one. "
        let passage = String(repeating: unit, count: 28)
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        let recording = RecordingReadingSynthesizer(inner: engine, source: passage)
        let device = FakeAudioOutputDevice()
        let playback = AudioPlayback(device: device)
        let clock = ManualReadingClock()
        let coordinator = ReadingCoordinator(
            synthesizer: recording,
            playback: playback,
            clock: clock,
            settings: { ReadingSettings() }
        )
        let recorder = RealEventRecorder()
        coordinator.onEvent = { event in
            recorder.record(event, playback: playback)
        }
        let taskID = SpeechTaskID(rawValue: 950)
        coordinator.start(ReadingStart(
            taskID: taskID,
            request: ReadingRequest(source: .draft, text: passage)))
        defer { coordinator.stop(taskID: taskID) }

        var didSeekOne = false
        var didSeekTwo = false
        var didSpeedOne = false
        var didSpeedTwo = false
        var didSpeedThree = false
        var wallMilliseconds: UInt64 = 0
        var iterations = 0
        var driverFailure: String?
        var maxPlaybackDuration = 0.0
        var minAhead = Double.infinity
        var minAheadDetail = ""
        let minimumAheadSeconds = 30.0
        var lastProgressPosition = playback.position
        var lastProgressDuration = playback.duration
        var lastProgressNanoseconds = DispatchTime.now().uptimeNanoseconds
        var samples: [(position: Double, shown: TextRange?)] = []
        while !recorder.finished && recorder.failure == nil && driverFailure == nil
            && wallMilliseconds < 1_800_000 && iterations < 2_000_000
        {
            iterations += 1
            maxPlaybackDuration = max(maxPlaybackDuration, playback.duration)
            if !recorder.playing {
                await Task.yield()
                try? await Task.sleep(nanoseconds: 500_000)
                continue
            }
            let position = playback.position
            let positionMilliseconds = position * 1_000
            if !didSeekOne && positionMilliseconds >= 45_000 {
                didSeekOne = true
                recorder.pendingSeekMark = true
                coordinator.seek(
                    taskID: taskID,
                    toMilliseconds: UInt64(max(0, positionMilliseconds - 3_000)))
                recorder.pendingSeekMark = false
                await Task.yield()
                continue
            }
            if !didSpeedOne && positionMilliseconds >= 80_000 {
                didSpeedOne = true
                coordinator.setSpeed(taskID: taskID, percent: 175)
            }
            if !didSeekTwo && positionMilliseconds >= 120_000 {
                didSeekTwo = true
                recorder.pendingSeekMark = true
                coordinator.seek(
                    taskID: taskID,
                    toMilliseconds: UInt64(max(0, positionMilliseconds - 5_000)))
                recorder.pendingSeekMark = false
                await Task.yield()
                continue
            }
            if !didSpeedTwo && positionMilliseconds >= 170_000 {
                didSpeedTwo = true
                coordinator.setSpeed(taskID: taskID, percent: 75)
            }
            if !didSpeedThree && positionMilliseconds >= 230_000 {
                didSpeedThree = true
                coordinator.setSpeed(taskID: taskID, percent: 125)
            }
            let rate = max(0.5, min(2, Double(playback.speed)))
            let stepWall = 10
            let stepAudio = Double(stepWall) / 1_000 * rate
            let ahead = playback.duration - playback.position
            if !playback.isFinishedAppending && ahead < minAhead {
                minAhead = ahead
                minAheadDetail = "pos \(playback.position) dur \(playback.duration) rate \(rate) finished \(playback.isFinishedAppending)"
            }
            if ahead <= 0 && playback.isFinishedAppending {
                break
            }
            if ahead < minimumAheadSeconds && !playback.isFinishedAppending {
                await Task.yield()
                try? await Task.sleep(nanoseconds: 200_000)
                if playback.position != lastProgressPosition
                    || playback.duration != lastProgressDuration
                {
                    lastProgressPosition = playback.position
                    lastProgressDuration = playback.duration
                    lastProgressNanoseconds = DispatchTime.now().uptimeNanoseconds
                } else if DispatchTime.now().uptimeNanoseconds &- lastProgressNanoseconds
                    > 60_000_000_000
                {
                    driverFailure = "no audio progress for 60 s at "
                        + "\(Int(playback.position * 1_000)) of \(Int(playback.duration * 1_000)) ms"
                }
                continue
            }
            let step = min(stepAudio, max(0, ahead))
            let before = playback.position
            let frames = Int64((step * 24_000).rounded())
            device.advance(frames: frames)
            let advanced = playback.position - before
            if advanced > 0 {
                let clockStep = UInt64(max(1, (advanced / rate * 1_000).rounded()))
                clock.advance(milliseconds: clockStep)
                wallMilliseconds += clockStep
                lastProgressPosition = playback.position
                lastProgressDuration = playback.duration
                lastProgressNanoseconds = DispatchTime.now().uptimeNanoseconds
            }
            for _ in 0..<10 {
                await Task.yield()
            }
            samples.append((playback.position, recorder.shownRange))
        }
        #expect(driverFailure == nil, "\(driverFailure ?? "")")
        #expect(recorder.failure == nil, "failure \(recorder.failure ?? "")")
        #expect(recorder.finished)
        #expect(maxPlaybackDuration >= 300)

        let recordedWords = await recording.words
        let audioDuration = maxPlaybackDuration
        var wordByRange: [TextRange: SpeechWord] = [:]
        for word in recordedWords {
            let range = TextRange(location: word.range.location, length: word.range.length)
            if wordByRange[range] == nil {
                wordByRange[range] = word
            }
        }
        var orderedWords = recordedWords
        orderedWords.sort { $0.startTime < $1.startTime }
        var nextStartByRange: [TextRange: Double] = [:]
        for (index, word) in orderedWords.enumerated() {
            let range = TextRange(location: word.range.location, length: word.range.length)
            let nextStart = index + 1 < orderedWords.count
                ? orderedWords[index + 1].startTime
                : audioDuration
            nextStartByRange[range] = max(word.startTime, nextStart)
        }
        var positionErrorMax = 0.0
        var intervalErrorMax = 0.0
        var startErrorMax = 0.0
        var missingWordRanges = 0
        var worstInterval = ""
        var worstStart = ""
        var worstStartRange: TextRange?
        var previous: RealEventRecorder.ProgressEvent?
        for event in recorder.events {
            positionErrorMax = max(
                positionErrorMax,
                abs(Double(event.elapsedMilliseconds) - event.positionMilliseconds))
            if let range = event.range {
                if let word = wordByRange[range] {
                    let start = word.startTime * 1_000
                    let end = (nextStartByRange[range] ?? word.endTime) * 1_000
                    let elapsed = Double(event.elapsedMilliseconds)
                    let intervalError: Double
                    if elapsed < start {
                        intervalError = start - elapsed
                    } else if elapsed > end {
                        intervalError = elapsed - end
                    } else {
                        intervalError = 0
                    }
                    if intervalError > intervalErrorMax {
                        intervalErrorMax = intervalError
                        worstInterval = "word \(word.text.debugDescription) start \(start) end \(end) elapsed \(elapsed) afterSeek \(event.afterSeek)"
                    }
                    if let previous,
                       previous.range != range,
                       !event.afterSeek,
                       event.elapsedMilliseconds >= previous.elapsedMilliseconds,
                       event.elapsedMilliseconds - previous.elapsedMilliseconds < 500
                    {
                        let startError = abs(elapsed - start)
                        if startError > startErrorMax {
                            startErrorMax = startError
                            worstStart = "word \(word.text.debugDescription) start \(start) elapsed \(elapsed)"
                            worstStartRange = range
                        }
                    }
                } else {
                    missingWordRanges += 1
                }
            }
            previous = event
        }
        let recordedRanges = Set(recordedWords.map {
            TextRange(location: $0.range.location, length: $0.range.length)
        })
        var indexByRange: [TextRange: Int] = [:]
        for (index, word) in orderedWords.enumerated() {
            let range = TextRange(location: word.range.location, length: word.range.length)
            if indexByRange[range] == nil { indexByRange[range] = index }
        }
        var delayMax = 0.0
        var worstDelay = ""
        var delaySamples = 0
        var compared = 0
        for sample in samples {
            guard sample.position > 0, !orderedWords.isEmpty else { continue }
            delaySamples += 1
            let expected = lastWordIndex(at: sample.position, in: orderedWords)
            guard expected >= 0, let shown = sample.shown,
                  let shownIndex = indexByRange[shown], shownIndex < expected else { continue }
            compared += 1
            let delay = (sample.position - orderedWords[expected].startTime) * 1_000
            if delay > delayMax {
                delayMax = delay
                worstDelay =
                    "expected \(orderedWords[expected].text.debugDescription)"
                    + "@\(String(format: "%.2f", orderedWords[expected].startTime))"
                    + " shown \(orderedWords[shownIndex].text.debugDescription)"
                    + "@\(String(format: "%.2f", orderedWords[shownIndex].startTime))"
                    + " at \(String(format: "%.2f", sample.position))"
            }
        }
        #expect(delayMax <= 100, "largest word delay \(delayMax) \(worstDelay)")
        let uncoveredRanges = recordedRanges.subtracting(recorder.seenRanges)
        let uncoveredDetails = uncoveredRanges.compactMap { range -> String? in
            let matching = recordedWords.filter {
                $0.range.location == range.location && $0.range.length == range.length
            }
            guard let word = matching.first else { return nil }
            let elapsed = recorder.events.map { Double($0.elapsedMilliseconds) }
            let before = elapsed.last { $0 <= word.startTime * 1_000 } ?? -1
            let after = elapsed.first { $0 >= word.startTime * 1_000 } ?? -1
            return "\(word.text.debugDescription)@\(String(format: "%.2f", word.startTime))"
                + "[prev \(before) next \(after)]"
        }.joined(separator: ", ")
        let uncovered = uncoveredRanges.count

        #expect(positionErrorMax <= 100, "position error \(positionErrorMax)")
        #expect(intervalErrorMax <= 100, "interval error \(intervalErrorMax) \(worstInterval)")
        #expect(uncovered == 0, "uncovered words \(uncovered): \(uncoveredDetails)")
        #expect(missingWordRanges == 0, "missing word ranges \(missingWordRanges)")
        print("METRIC real_highlight_worst_interval=\(worstInterval)")
        print("METRIC real_highlight_worst_start=\(worstStart)")
        var maxWallGap = 0.0
        var maxWallGapDetail = ""
        for (first, second) in zip(recorder.events, recorder.events.dropFirst()) {
            let gap = Double(second.wallNanoseconds &- first.wallNanoseconds) / 1_000_000
            if gap > maxWallGap {
                maxWallGap = gap
                maxWallGapDetail = "\(first.elapsedMilliseconds)→\(second.elapsedMilliseconds) in \(Int(gap)) ms"
            }
        }
        print("METRIC real_highlight_min_ahead_s=\(String(format: "%.1f", minAhead)) \(minAheadDetail)")
        print("METRIC real_highlight_max_wall_gap=\(maxWallGapDetail)")
        if let worstStartRange,
           let index = recorder.events.firstIndex(where: { $0.range == worstStartRange }) {
            let lower = max(0, index - 4)
            let upper = min(recorder.events.count - 1, index + 3)
            let around = recorder.events[lower...upper].map {
                "\($0.elapsedMilliseconds):\($0.range.map { "\($0.location)+\($0.length)" } ?? "nil")"
            }.joined(separator: " ")
            print("METRIC real_highlight_around=\(around)")
            let matches = recordedWords.filter {
                $0.range.location == worstStartRange.location
                    && $0.range.length == worstStartRange.length
            }
            let matchDetails = matches.map { word -> String in
                let start = String(format: "%.2f", word.startTime)
                let end = String(format: "%.2f", word.endTime)
                return "\(word.text.debugDescription)@\(start)-\(end)"
            }.joined(separator: " | ")
            print("METRIC real_highlight_worst_matches=\(matchDetails)")
        }
        print("METRIC real_highlight_uncovered=\(uncoveredDetails)")

        print("METRIC real_highlight_audio_s=\(String(format: "%.1f", audioDuration)) events=\(recorder.events.count)")
        print("METRIC real_highlight_words_total=\(recordedRanges.count) covered=\(recordedRanges.count - uncovered)")
        print("METRIC real_highlight_position_error_max_ms=\(String(format: "%.2f", positionErrorMax))")
        print("METRIC real_highlight_interval_error_max_ms=\(String(format: "%.2f", intervalErrorMax))")
        print("METRIC real_highlight_delay_max_ms=\(String(format: "%.2f", delayMax)) samples=\(delaySamples) compared=\(compared) \(worstDelay)")
        print("METRIC real_highlight_start_error_max_ms=\(String(format: "%.2f", startErrorMax))")
        print("METRIC real_highlight_seeks=2 speed_changes=3 missing_ranges=\(missingWordRanges) loadavg=\(Self.loadAverage())")
    }

    @MainActor
    @Test(
        "Real engine phrase joins have no clicks or unintended gaps",
        .enabled(if: ReadingRealEngineTests.kokoroAvailable, "AMAPOANI_SPEECH_MODELS does not point to Kokoro assets")
    )
    func realPhraseJoins() async throws {
        let directory = try #require(Self.kokoroDirectory)
        let text =
            "The first sentence is here. The second sentence follows it closely.\n\nThe third paragraph finishes the test."
        let engine = KokoroSpeechSynthesizer(assetsDirectory: directory)
        try await engine.prepare()
        var measured: [(style: ReadingPauseStyle, jump: Double, pauseMs: Double, residualMs: Double, phrases: Int)] = []
        for style in [ReadingPauseStyle.natural, .compressed] {
            let recording = RecordingReadingSynthesizer(inner: engine, source: text)
            let playback = FakeReadingPlayback()
            let clock = ManualReadingClock()
            let coordinator = ReadingCoordinator(
                synthesizer: recording,
                playback: playback,
                clock: clock,
                settings: { ReadingSettings(pauses: style) }
            )
            let taskID = SpeechTaskID(rawValue: style == .natural ? 960 : 961)
            coordinator.start(ReadingStart(
                taskID: taskID,
                request: ReadingRequest(source: .draft, text: text)))
            defer { coordinator.stop(taskID: taskID) }
            #expect(await waitUntil(timeoutMilliseconds: 10_000) { playback.isFinishedAppending })
            let chunks = playback.appendedChunks
            let phraseSampleCounts = await recording.phraseSampleCounts
            let phraseDurations = await recording.phraseDurations
            let trailingQuiet = await recording.phraseTrailingQuietSamples
            let totalAppendedSamples = chunks.reduce(0) { $0 + $1.samples.count }
            let phraseSamples = phraseSampleCounts.reduce(0, +)
            let pauseSamples = totalAppendedSamples - phraseSamples
            let pauseSeconds = Double(pauseSamples) / 24_000
            var allSamples: [Float] = []
            allSamples.reserveCapacity(totalAppendedSamples)
            for chunk in chunks {
                allSamples.append(contentsOf: chunk.samples)
            }
            #expect(phraseSampleCounts.count == 3)
            let minTail = 24_000 * (style == .natural ? 430 : 180) / 1_000
            let floorTail = 24_000 * (style == .natural ? 280 : 100) / 1_000
            var expectedTail = minTail
            if trailingQuiet.count > 1 {
                expectedTail -= min(trailingQuiet[1], expectedTail)
            }
            expectedTail = max(expectedTail, floorTail)
            #expect(pauseSamples == expectedTail, "\(style) pause samples \(pauseSamples) expected \(expectedTail)")
            let firstBoundary = phraseSampleCounts[0]
            let secondBoundary = phraseSampleCounts[0] + phraseSampleCounts[1]
            let thirdBoundary = secondBoundary + pauseSamples
            var maxJump = 0.0
            for boundary in [firstBoundary, secondBoundary, thirdBoundary] where boundary > 0 && boundary < allSamples.count {
                maxJump = max(maxJump, abs(Double(allSamples[boundary - 1] - allSamples[boundary])))
            }
            let engineAudio = phraseDurations.reduce(0, +)
            let totalAudio = chunks.reduce(0) { $0 + $1.duration }
            let residual = abs(totalAudio - engineAudio - pauseSeconds)
            #expect(maxJump <= 0.05, "\(style) jump \(maxJump)")
            #expect(residual <= 0.002, "\(style) residual gap \(residual)")
            measured.append((style, maxJump, pauseSeconds * 1_000, residual * 1_000, phraseSampleCounts.count))
        }
        for item in measured {
            print("METRIC real_joins_style=\(item.style == .natural ? "natural" : "compressed") phrases=\(item.phrases) max_jump=\(String(format: "%.4f", item.jump)) pause_ms=\(String(format: "%.1f", item.pauseMs)) unintended_gap_ms=\(String(format: "%.3f", item.residualMs))")
        }
        print("METRIC real_joins_loadavg=\(Self.loadAverage())")
    }
}
