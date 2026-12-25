import Foundation
import AmapoaniCore
import AmapoaniSpeech
import AmapoaniDesktop

private let readingAheadLimitSeconds = 60.0
private let progressMaximumIntervalMilliseconds: UInt64 = 240
private let phraseFadeSampleCount = 48

private struct PhraseSampleSmoother {
    private var pending: [Float] = []
    private var started = false

    mutating func process(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return [] }
        var input = samples
        if !started {
            started = true
            let count = min(phraseFadeSampleCount, input.count)
            if count > 0 {
                for index in 0..<count {
                    input[index] *= Float(index) / Float(count)
                }
            }
        }
        pending.append(contentsOf: input)
        guard pending.count > phraseFadeSampleCount else { return [] }
        let emitCount = pending.count - phraseFadeSampleCount
        let emitted = Array(pending[0..<emitCount])
        pending.removeFirst(emitCount)
        return emitted
    }

    mutating func finish() -> [Float] {
        guard !pending.isEmpty else { return [] }
        var tail = pending
        pending.removeAll()
        let count = min(phraseFadeSampleCount, tail.count)
        if count > 0 {
            for offset in 0..<count {
                let index = tail.count - count + offset
                let factor = Float(count - 1 - offset) / Float(max(1, count - 1))
                tail[index] *= factor
            }
        }
        return tail
    }
}

@MainActor
private final class ReadingRun {
    let taskID: SpeechTaskID
    let request: ReadingRequest
    let snapshot: String
    let resumeFromUTF16: Int
    let resumeElapsedMilliseconds: UInt64
    let settings: ReadingSettings
    let token: UInt64
    let capMilliseconds: UInt64
    var phrasePlans: [ReadingPhrasePlan] = []
    var words: [SpeechWord] = []
    var reportedWordIndex = -1
    var hadNewWords = false
    var totalAudioDuration: Double = 0
    var emittedAudioDuration: Double = 0
    var lastSpeechEndTime: Double = 0
    var sampleRate: Int = 24_000
    var playingStarted = false
    var paused = false
    var pendingSeekMilliseconds: UInt64?
    var synthesisFinished = false
    var truncated = false
    var tickerGeneration: UInt64 = 0
    var synthesisTask: Task<Void, Never>?
    var tickerTask: Task<Void, Never>?

    init(
        taskID: SpeechTaskID,
        request: ReadingRequest,
        settings: ReadingSettings,
        token: UInt64,
        capMilliseconds: UInt64
    ) {
        self.taskID = taskID
        self.request = request
        self.snapshot = request.text
        let count = request.text.utf16.count
        if let rawResume = request.resumeFromUTF16, rawResume > 0 {
            self.resumeFromUTF16 = min(max(0, TextEditing.clampedOffset(rawResume, in: request.text)), count)
        } else {
            self.resumeFromUTF16 = 0
        }
        self.resumeElapsedMilliseconds = request.resumeElapsedMilliseconds
        self.settings = settings
        self.token = token
        self.capMilliseconds = capMilliseconds
    }
}

@MainActor
public final class ReadingCoordinator: ReadingCoordinating {
    public var onEvent: ((ReadingCoordinatorEvent) -> Void)?
    private let synthesizer: any SpeechSynthesizer
    private let playback: any ReadingPlayback
    private let clock: any ReadingClock
    private let settings: @MainActor () -> ReadingSettings
    private var active: ReadingRun?
    private var nextToken: UInt64 = 0

    public init(
        synthesizer: any SpeechSynthesizer,
        playback: any ReadingPlayback,
        clock: any ReadingClock = SystemReadingClock(),
        settings: @escaping @MainActor () -> ReadingSettings = { ReadingSettings.load() }
    ) {
        self.synthesizer = synthesizer
        self.playback = playback
        self.clock = clock
        self.settings = settings
    }

    public func start(_ start: ReadingStart) {
        invalidateActive()
        nextToken &+= 1
        let current = settings()
        let cap = start.request.maxDurationMilliseconds
            ?? UInt64(max(0, current.readingMinutes)) * 60_000
        let run = ReadingRun(
            taskID: start.taskID,
            request: start.request,
            settings: current,
            token: nextToken,
            capMilliseconds: cap
        )
        active = run
        let speed = min(max(start.request.speedPercent, 50), 200)
        playback.speed = Float(speed) / 100
        playback.onEnd = { [weak self] in
            self?.handlePlaybackEnd(token: run.token)
        }
        playback.onError = { [weak self] error in
            self?.handlePlaybackError(token: run.token, error: error)
        }
        run.synthesisTask = Task { @MainActor [weak self] in
            await self?.synthesize(run)
        }
    }

    public func pause(taskID: SpeechTaskID) {
        guard let run = active,
              run.taskID == taskID,
              run.playingStarted,
              !run.paused else { return }
        run.paused = true
        playback.pause()
    }

    public func resume(taskID: SpeechTaskID) {
        guard let run = active, run.taskID == taskID, run.paused else { return }
        run.paused = false
        do {
            if run.playingStarted {
                try playback.play()
            }
        } catch {
            fail(run, message(for: error))
            return
        }
        resolvePendingSeek(run)
        if run.pendingSeekMilliseconds == nil {
            run.reportedWordIndex = wordIndex(at: playback.position, in: run.words)
            emitProgress(run)
        }
        restartTicker(run)
    }

    public func stop(taskID: SpeechTaskID) {
        guard let run = active, run.taskID == taskID else { return }
        invalidateActive()
    }

    public func seek(taskID: SpeechTaskID, toMilliseconds: UInt64) {
        guard let run = active, run.taskID == taskID else { return }
        let localMilliseconds = toMilliseconds >= run.resumeElapsedMilliseconds
            ? toMilliseconds - run.resumeElapsedMilliseconds
            : 0
        let targetSeconds = Double(localMilliseconds) / 1_000
        let durationMilliseconds = playback.duration * 1_000
        let targetIsBeyond = Double(localMilliseconds) > durationMilliseconds + 0.5
        do {
            try playback.seek(to: targetSeconds, resume: !run.paused)
        } catch {
            fail(run, message(for: error))
            return
        }
        guard isActive(run) else { return }
        if targetIsBeyond {
            run.pendingSeekMilliseconds = localMilliseconds
        } else {
            run.pendingSeekMilliseconds = nil
            run.reportedWordIndex = wordIndex(at: playback.position, in: run.words)
            emitSeekProgress(run)
        }
        restartTicker(run)
    }

    public func setSpeed(taskID: SpeechTaskID, percent: Int) {
        guard let run = active, run.taskID == taskID else { return }
        let clamped = min(max(percent, 50), 200)
        playback.speed = Float(clamped) / 100
        restartTicker(run)
    }

    private func isActive(_ run: ReadingRun) -> Bool {
        active === run
    }

    private func invalidateActive() {
        if let run = active {
            active = nil
            run.synthesisTask?.cancel()
            run.tickerTask?.cancel()
            run.synthesisTask = nil
            run.tickerTask = nil
        }
        playback.onEnd = nil
        playback.onError = nil
        playback.stop()
    }

    private func emit(_ event: ReadingCoordinatorEvent, for run: ReadingRun) {
        guard isActive(run) else { return }
        onEvent?(event)
    }

    private func fail(_ run: ReadingRun, _ message: String) {
        guard isActive(run) else { return }
        let taskID = run.taskID
        invalidateActive()
        onEvent?(.failed(taskID: taskID, message: message))
    }

    private func message(for error: Error) -> String {
        if let speech = error as? SpeechError {
            switch speech {
            case .unsupportedLanguage(let code):
                return ReadingMessages.languageUnavailable(code)
            case .missingAssets:
                return "Download Kokoro in Amapoani Settings."
            case .unknownVoice:
                return "Choose an installed reading voice in Settings."
            case .voiceLanguageMismatch:
                return "This voice cannot read that language."
            case .invalidSampleRate:
                return speech.localizedDescription
            case .engineFailure(let text):
                return text
            }
        }
        if let audio = error as? AudioError {
            return audio.localizedDescription
        }
        return error.localizedDescription
    }

    private func synthesize(_ run: ReadingRun) async {
        guard isActive(run) else { return }
        guard !run.snapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail(run, ReadingMessages.nothingSelected)
            return
        }
        let forcedLanguage: CoreSpeechLanguage?
        if run.request.source == .preview, let voice = run.request.voice {
            forcedLanguage = voice.language
        } else if run.request.language != .automatic {
            forcedLanguage = run.request.language
        } else {
            forcedLanguage = nil
        }
        let primaryLanguage: CoreSpeechLanguage
        if let forcedLanguage {
            primaryLanguage = forcedLanguage
        } else {
            do {
                primaryLanguage = try ReadingLanguageDetector.primary(in: run.snapshot)
            } catch let failure as ReadingLanguageFailure {
                fail(run, ReadingMessages.languageUnavailable(failure.code))
                return
            } catch {
                fail(run, message(for: error))
                return
            }
        }
        let allPlans = ReadingPhraseSplitter.plans(run.snapshot, language: primaryLanguage)
        guard !allPlans.isEmpty else {
            fail(run, ReadingMessages.nothingAfterFilter)
            return
        }
        var previousLanguage: CoreSpeechLanguage?
        let plans = trimmedPlans(
            allPlans,
            in: run.snapshot,
            fromUTF16: run.resumeFromUTF16,
            forcedLanguage: forcedLanguage,
            primaryLanguage: primaryLanguage,
            previousLanguage: &previousLanguage
        )
        guard !plans.isEmpty else {
            finishWithoutAudio(run)
            return
        }
        run.phrasePlans = plans
        let englishVoice = chosenVoice(for: .english, run: run)
        let spanishVoice = chosenVoice(for: .spanish, run: run)
        let voices: [EngineSpeechLanguage: String] = [
            .english: englishVoice.filename,
            .spanish: spanishVoice.filename,
        ]
        do {
            try await synthesizer.prepare()
        } catch {
            if isActive(run) {
                fail(run, message(for: error))
            }
            return
        }
        guard isActive(run), !Task.isCancelled else { return }
        let capSeconds = Double(run.capMilliseconds) / 1_000
        do {
            for index in plans.indices {
                if !isActive(run) || Task.isCancelled { return }
                if run.truncated || run.totalAudioDuration >= capSeconds - 0.000_001 {
                    run.truncated = run.totalAudioDuration >= capSeconds - 0.000_001
                    break
                }
                if index > 0 {
                    await waitForAhead(run)
                    if !isActive(run) || Task.isCancelled { return }
                }
                guard let phrase = ReadingPhraseSplitter.materialize(plans[index], in: run.snapshot) else {
                    continue
                }
                let language: CoreSpeechLanguage
                if let forcedLanguage {
                    language = forcedLanguage
                } else {
                    language = ReadingLanguageDetector.phrase(
                        phrase.text,
                        previous: previousLanguage,
                        primary: primaryLanguage)
                }
                previousLanguage = language
                let engineLanguage: EngineSpeechLanguage = language == .spanish ? .spanish : .english
                let request = SynthesisRequest(
                    text: phrase.text,
                    voices: voices,
                    language: engineLanguage,
                    speed: 1.0)
                let phraseStart = run.totalAudioDuration
                var smoother = PhraseSampleSmoother()
                var pendingWords: [SpeechWord] = []
                var trailingQuiet = 0
                var phraseRate = run.sampleRate
                var phraseProduced = false
                let stream = synthesizer.synthesize(request)
                var iterator = stream.makeAsyncIterator()
                while let chunk = try await iterator.next() {
                    if !isActive(run) || Task.isCancelled { return }
                    let chunkRate = chunk.sampleRate
                    if chunkRate >= 8_000, chunkRate <= 96_000 {
                        run.sampleRate = chunkRate
                        phraseRate = chunkRate
                    }
                    if phrase.endsParagraph {
                        for sample in chunk.samples {
                            if abs(sample) < 0.012 {
                                trailingQuiet += 1
                            } else {
                                trailingQuiet = 0
                            }
                        }
                    }
                    var normalizedWords: [SpeechWord] = []
                    for word in chunk.words {
                        let globalStart = phraseStart + word.startTime
                        let globalEnd = phraseStart + word.endTime
                        if globalStart >= capSeconds { continue }
                        let clippedEnd = min(globalEnd, capSeconds)
                        guard let mapped = phrase.mapRange(word.range) else { continue }
                        let text = (run.snapshot as NSString).substring(
                            with: NSRange(location: mapped.location, length: mapped.length))
                        let mappedWord = SpeechWord(
                            text: text,
                            range: UTF16Range(location: mapped.location, length: mapped.length),
                            startTime: globalStart,
                            endTime: max(globalStart, clippedEnd))
                        normalizedWords.append(mappedWord)
                        insertWord(mappedWord, into: run)
                    }
                    if run.hadNewWords {
                        run.hadNewWords = false
                        if run.playingStarted && !run.paused {
                            restartTicker(run)
                        }
                    }
                    pendingWords.append(contentsOf: normalizedWords)
                    let remainingSeconds = max(0, capSeconds - run.totalAudioDuration)
                    let remainingSamples = Int((remainingSeconds * Double(chunkRate)).rounded(.down))
                    if remainingSamples <= 0 || chunk.samples.isEmpty {
                        if !chunk.samples.isEmpty {
                            run.truncated = true
                        }
                        break
                    }
                    let take = min(chunk.samples.count, remainingSamples)
                    let accepted = take == chunk.samples.count
                        ? chunk.samples
                        : Array(chunk.samples.prefix(take))
                    if take < chunk.samples.count {
                        run.truncated = true
                    }
                    run.totalAudioDuration += Double(take) / Double(chunkRate)
                    phraseProduced = phraseProduced || take > 0
                    let emitted = smoother.process(accepted)
                    if !emitted.isEmpty {
                        try appendAudio(
                            run,
                            samples: emitted,
                            sampleRate: chunkRate,
                            words: pendingWords)
                        pendingWords.removeAll()
                    }
                    if run.truncated { break }
                    await Task.yield()
                }
                if !isActive(run) || Task.isCancelled { return }
                if phraseProduced {
                    let tail = smoother.finish()
                    if !tail.isEmpty {
                        try appendAudio(
                            run,
                            samples: tail,
                            sampleRate: phraseRate,
                            words: pendingWords)
                        pendingWords.removeAll()
                    }
                }
                if !pendingWords.isEmpty {
                    try appendAudio(
                        run,
                        samples: [0],
                        sampleRate: phraseRate,
                        words: pendingWords)
                    pendingWords.removeAll()
                }
                guard isActive(run) else { return }
                run.lastSpeechEndTime = run.totalAudioDuration
                if run.truncated { break }
                if phrase.endsParagraph && phraseProduced {
                    let compressed = run.settings.pauses == .compressed
                    let minimum = phraseRate * (compressed ? 180 : 430) / 1_000
                    var tailCount = minimum
                    tailCount -= min(trailingQuiet, tailCount)
                    let floorCount = phraseRate * (compressed ? 100 : 280) / 1_000
                    tailCount = max(tailCount, floorCount)
                    let remainingSeconds = max(0, capSeconds - run.totalAudioDuration)
                    let allowed = min(
                        tailCount,
                        Int((remainingSeconds * Double(phraseRate)).rounded(.down)))
                    if allowed > 0 {
                        let samples = [Float](repeating: 0, count: allowed)
                        try appendAudio(
                            run,
                            samples: samples,
                            sampleRate: phraseRate,
                            words: [])
                    }
                    if allowed < tailCount {
                        run.truncated = true
                        break
                    }
                }
            }
            guard isActive(run), !Task.isCancelled else { return }
            run.synthesisFinished = true
            if !run.truncated {
                completeMissingWords(run)
            }
            if !run.playingStarted {
                if run.totalAudioDuration > 0 {
                    try startPlayback(run)
                } else {
                    finishWithoutAudio(run)
                    return
                }
            }
            playback.finish()
        } catch is CancellationError {
            if isActive(run) {
                fail(run, "Reading was cancelled.")
            }
        } catch {
            if isActive(run) {
                fail(run, message(for: error))
            }
        }
    }

    private func trimmedPlans(
        _ allPlans: [ReadingPhrasePlan],
        in source: String,
        fromUTF16 resumeOffset: Int,
        forcedLanguage: CoreSpeechLanguage?,
        primaryLanguage: CoreSpeechLanguage,
        previousLanguage: inout CoreSpeechLanguage?
    ) -> [ReadingPhrasePlan] {
        guard resumeOffset > 0 else { return allPlans }
        let ns = source as NSString
        var result: [ReadingPhrasePlan] = []
        var started = false
        for plan in allPlans {
            let planEnd = plan.range.location + plan.range.length
            if !started {
                if planEnd <= resumeOffset {
                    if forcedLanguage == nil, let phrase = ReadingPhraseSplitter.materialize(plan, in: source) {
                        previousLanguage = ReadingLanguageDetector.phrase(
                            phrase.text,
                            previous: previousLanguage,
                            primary: primaryLanguage
                        )
                    }
                    continue
                }
                if plan.range.location < resumeOffset {
                    var trimmedStart = resumeOffset
                    while trimmedStart < planEnd,
                          let scalar = UnicodeScalar(ns.character(at: trimmedStart)),
                          CharacterSet.whitespacesAndNewlines.contains(scalar) {
                        trimmedStart += 1
                    }
                    if trimmedStart >= planEnd {
                        continue
                    }
                    result.append(ReadingPhrasePlan(
                        range: NSRange(location: trimmedStart, length: planEnd - trimmedStart),
                        endsParagraph: plan.endsParagraph
                    ))
                    started = true
                    continue
                }
                started = true
            }
            result.append(plan)
        }
        return result
    }

    private func chosenVoice(for language: CoreSpeechLanguage, run: ReadingRun) -> ReadingVoice {
        if let voice = run.request.voice, voice.language == language {
            return voice
        }
        return run.settings.voice(for: language)
    }

    private func waitForAhead(_ run: ReadingRun) async {
        while isActive(run), !Task.isCancelled, !run.truncated {
            let ahead = playback.duration - playback.position
            if ahead < readingAheadLimitSeconds { return }
            await clock.sleep(milliseconds: 50)
        }
    }

    private func appendAudio(
        _ run: ReadingRun,
        samples: [Float],
        sampleRate: Int,
        words: [SpeechWord]
    ) throws {
        guard !samples.isEmpty else { return }
        let chunk = SpeechAudioChunk(
            samples: samples,
            sampleRate: sampleRate,
            startTime: run.emittedAudioDuration,
            words: words)
        try playback.append(chunk)
        run.emittedAudioDuration += Double(samples.count) / Double(sampleRate)
        guard isActive(run) else { throw CancellationError() }
        if let target = run.pendingSeekMilliseconds,
           Double(target) / 1_000 <= playback.duration + 0.000_001 {
            restartTicker(run)
        }
        if !run.playingStarted {
            try startPlayback(run)
        }
    }

    private func startPlayback(_ run: ReadingRun) throws {
        try playback.play()
        run.playingStarted = true
        emit(.playing(taskID: run.taskID), for: run)
        guard isActive(run) else { throw CancellationError() }
        startTicker(run)
        emitProgress(run)
    }

    private func startTicker(_ run: ReadingRun) {
        run.tickerTask?.cancel()
        run.tickerGeneration &+= 1
        let generation = run.tickerGeneration
        run.tickerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isActive(run), run.tickerGeneration == generation else { return }
                let delay = run.paused ? UInt64(100) : self.nextProgressDelay(run)
                await self.clock.sleep(milliseconds: delay)
                guard run.tickerGeneration == generation else { return }
                if Task.isCancelled || !self.isActive(run) { return }
                self.resolvePendingSeek(run)
                if run.paused || !run.playingStarted { continue }
                if run.pendingSeekMilliseconds == nil {
                    self.emitProgress(run)
                }
            }
        }
    }

    private func restartTicker(_ run: ReadingRun) {
        guard isActive(run), run.playingStarted else { return }
        run.tickerTask?.cancel()
        startTicker(run)
    }

    private func nextProgressDelay(_ run: ReadingRun) -> UInt64 {
        let position = playback.position
        let speed = Double(max(0.5, min(2, playback.speed)))
        let index = firstWordIndex(startingAfter: position, in: run.words)
        guard index >= 0, index < run.words.count else {
            return progressMaximumIntervalMilliseconds
        }
        let audioDelta = (run.words[index].startTime - position) * 1_000
        let wallDelta = audioDelta / speed
        let rounded = UInt64(max(1, wallDelta.rounded(.up)))
        return min(rounded, progressMaximumIntervalMilliseconds)
    }

    private func firstWordIndex(startingAfter time: Double, in words: [SpeechWord]) -> Int {
        var low = 0
        var high = words.count
        while low < high {
            let middle = (low + high) / 2
            if words[middle].startTime > time + 0.000_5 {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low < words.count ? low : -1
    }

    private func resolvePendingSeek(_ run: ReadingRun) {
        guard let target = run.pendingSeekMilliseconds else { return }
        let targetSeconds = Double(target) / 1_000
        if playback.duration + 0.000_001 >= targetSeconds {
            run.pendingSeekMilliseconds = nil
            run.reportedWordIndex = wordIndex(at: playback.position, in: run.words)
            emitSeekProgress(run)
        } else if run.synthesisFinished || playback.isFinishedAppending {
            run.pendingSeekMilliseconds = nil
        }
    }

    private func emitProgress(_ run: ReadingRun) {
        guard isActive(run), run.playingStarted, !run.paused else { return }
        let duration = max(run.totalAudioDuration, playback.duration)
        let position = min(max(0, playback.position), max(0, duration))
        let elapsed = run.resumeElapsedMilliseconds + UInt64((position * 1_000).rounded())
        let total = run.resumeElapsedMilliseconds + UInt64((duration * 1_000).rounded())
        let index = wordIndex(at: position, in: run.words)
        if index > run.reportedWordIndex {
            var next = run.reportedWordIndex + 1
            while next <= index {
                let word = run.words[next]
                emit(
                    .progress(
                        taskID: run.taskID,
                        progress: ReadingProgress(
                            elapsedMilliseconds: elapsed,
                            totalMilliseconds: total,
                            spokenWordRange: AmapoaniCore.TextRange(
                                location: word.range.location, length: word.range.length))),
                    for: run)
                next += 1
            }
            run.reportedWordIndex = index
            return
        }
        var range: AmapoaniCore.TextRange?
        if index >= 0, index < run.words.count {
            let word = run.words[index]
            if position <= word.endTime + 0.1 {
                range = AmapoaniCore.TextRange(
                    location: word.range.location, length: word.range.length)
            }
        }
        let progress = ReadingProgress(
            elapsedMilliseconds: elapsed,
            totalMilliseconds: total,
            spokenWordRange: range)
        emit(.progress(taskID: run.taskID, progress: progress), for: run)
    }

    private func emitSeekProgress(_ run: ReadingRun) {
        guard isActive(run), run.playingStarted else { return }
        let duration = max(run.totalAudioDuration, playback.duration)
        let position = min(max(0, playback.position), max(0, duration))
        let elapsed = run.resumeElapsedMilliseconds + UInt64((position * 1_000).rounded())
        let total = run.resumeElapsedMilliseconds + UInt64((duration * 1_000).rounded())
        let index = max(0, wordIndex(at: position, in: run.words))
        var range: AmapoaniCore.TextRange?
        if index < run.words.count {
            let word = run.words[index]
            range = AmapoaniCore.TextRange(location: word.range.location, length: word.range.length)
        }
        emit(
            .progress(
                taskID: run.taskID,
                progress: ReadingProgress(
                    elapsedMilliseconds: elapsed,
                    totalMilliseconds: total,
                    spokenWordRange: range)),
            for: run)
    }

    private func insertWord(_ word: SpeechWord, into run: ReadingRun) {
        if let last = run.words.last, last.startTime <= word.startTime {
            run.words.append(word)
            return
        }
        var low = 0
        var high = run.words.count
        while low < high {
            let middle = (low + high) / 2
            if run.words[middle].startTime <= word.startTime {
                low = middle + 1
            } else {
                high = middle
            }
        }
        run.words.insert(word, at: low)
        if low <= run.reportedWordIndex {
            run.reportedWordIndex += 1
        }
        run.hadNewWords = true
    }

    private func wordIndex(at time: Double, in words: [SpeechWord]) -> Int {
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

    private func completeMissingWords(_ run: ReadingRun) {
        let ns = run.snapshot as NSString
        var lastUpper = run.resumeFromUTF16
        var lastEnd = 0.0
        for word in run.words {
            lastUpper = max(lastUpper, word.range.upperBound)
            lastEnd = max(lastEnd, word.endTime)
        }
        var missing: [AmapoaniCore.TextRange] = []
        var index = run.resumeFromUTF16
        let length = ns.length
        while index < length {
            while index < length {
                let unit = ns.character(at: index)
                if let scalar = UnicodeScalar(unit),
                   CharacterSet.whitespacesAndNewlines.contains(scalar)
                {
                    index += 1
                } else {
                    break
                }
            }
            let start = index
            while index < length {
                let unit = ns.character(at: index)
                if let scalar = UnicodeScalar(unit),
                   CharacterSet.whitespacesAndNewlines.contains(scalar)
                {
                    break
                }
                index += 1
            }
            guard index > start else { continue }
            let token = ns.substring(with: NSRange(location: start, length: index - start))
            let hasLetterOrDigit = token.unicodeScalars.contains { scalar in
                CharacterSet.alphanumerics.contains(scalar)
            }
            if hasLetterOrDigit && start >= lastUpper {
                missing.append(AmapoaniCore.TextRange(location: start, length: index - start))
            }
        }
        guard !missing.isEmpty else { return }
        let speechEnd = min(
            max(run.lastSpeechEndTime, 0),
            max(run.totalAudioDuration, 0))
        var startTime = min(max(lastEnd, 0), speechEnd)
        var endTime = speechEnd
        if endTime - startTime <= 0.000_1 {
            endTime = max(run.totalAudioDuration, 0.001)
            startTime = max(0, endTime - 0.05 * Double(missing.count))
        }
        let step = (endTime - startTime) / Double(missing.count)
        for (offset, range) in missing.enumerated() {
            let wordStart = startTime + Double(offset) * step
            let wordEnd = min(endTime, startTime + Double(offset + 1) * step)
            let text = ns.substring(with: NSRange(location: range.location, length: range.length))
            insertWord(
                SpeechWord(
                    text: text,
                    range: UTF16Range(location: range.location, length: range.length),
                    startTime: wordStart,
                    endTime: max(wordStart, wordEnd)),
                into: run)
        }
        if run.hadNewWords {
            run.hadNewWords = false
            if run.playingStarted && !run.paused {
                restartTicker(run)
            }
        }
    }

    private func handlePlaybackEnd(token: UInt64) {
        guard let run = active, run.token == token else { return }
        let duration = max(0, playback.duration)
        if duration > 0, run.playingStarted {
            let total = run.resumeElapsedMilliseconds + UInt64((duration * 1_000).rounded())
            let range: AmapoaniCore.TextRange?
            if let word = run.words.last {
                range = AmapoaniCore.TextRange(
                    location: word.range.location, length: word.range.length)
            } else {
                range = nil
            }
            let progress = ReadingProgress(
                elapsedMilliseconds: total,
                totalMilliseconds: total,
                spokenWordRange: range)
            let taskID = run.taskID
            onEvent?(.progress(taskID: taskID, progress: progress))
            invalidateActive()
            onEvent?(.finished(taskID: taskID))
        } else {
            finishWithoutAudio(run)
        }
    }

    private func handlePlaybackError(token: UInt64, error: AudioError) {
        guard let run = active, run.token == token else { return }
        fail(run, message(for: error))
    }

    private func finishWithoutAudio(_ run: ReadingRun) {
        guard isActive(run) else { return }
        let taskID = run.taskID
        invalidateActive()
        onEvent?(.finished(taskID: taskID))
    }
}
