import Foundation
import FluidAudio

enum FluidAudioRuntime {
    static let offline: Void = {
        ModelHub.offlineMode = true
    }()

    static func enableOffline() {
        _ = offline
    }
}

public actor KokoroSpeechSynthesizer: SpeechSynthesizer {
    public static let defaultAssetVoices: Set<String> = [
        KokoroVoiceCatalog.defaultEnglishVoice,
        "ef_dora",
        KokoroVoiceCatalog.defaultSpanishVoice,
    ]
    private let assetsDirectory: URL
    private let foldedGenerator: Bool
    private var englishManager: KokoroAneManager?
    private var spanishManager: KokoroAneManager?
    private var vocab: [Unicode.Scalar: Int]?
    private var loadedVoices: Set<String> = []
    private var preparationTask: Task<Void, Error>?
    private var isPrepared = false
    private let streamError: Error?
    private var activeProducers = 0

    public init(assetsDirectory: URL, foldedGenerator: Bool = false) {
        self.assetsDirectory = assetsDirectory
        self.foldedGenerator = foldedGenerator
        self.streamError = nil
    }

    init(assetsDirectory: URL, foldedGenerator: Bool, streamError: Error?) {
        self.assetsDirectory = assetsDirectory
        self.foldedGenerator = foldedGenerator
        self.streamError = streamError
    }

    func activeProducerCount() -> Int {
        activeProducers
    }

    public static func missingAssets(
        in directory: URL,
        languages: Set<SpeechLanguage> = [.english, .spanish],
        voices: Set<String> = KokoroSpeechSynthesizer.defaultAssetVoices,
        foldedGenerator: Bool = false
    ) -> [String] {
        KokoroAssets.missingFiles(
            in: directory,
            languages: languages,
            voices: voices,
            foldedGenerator: foldedGenerator)
    }

    public static func requiredAssetPaths(
        languages: Set<SpeechLanguage> = [.english, .spanish],
        voices: Set<String> = KokoroSpeechSynthesizer.defaultAssetVoices,
        foldedGenerator: Bool = false
    ) -> [String] {
        KokoroAssets.requiredEntries(
            languages: languages, voices: voices, foldedGenerator: foldedGenerator)
    }

    public static func assetDiskSizeBytes(
        in directory: URL,
        languages: Set<SpeechLanguage> = [.english, .spanish],
        voices: Set<String> = KokoroSpeechSynthesizer.defaultAssetVoices,
        foldedGenerator: Bool = false
    ) -> Int64 {
        KokoroAssets.diskSizeBytes(
            in: directory,
            languages: languages,
            voices: voices,
            foldedGenerator: foldedGenerator)
    }

    public func prepare() async throws {
        if isPrepared { return }
        if let task = preparationTask {
            return try await waitForPreparation(task)
        }
        try Task.checkCancellation()
        let task = Task { try await self.loadEverything() }
        preparationTask = task
        defer {
            if preparationTask == task {
                preparationTask = nil
            }
        }
        try await waitForPreparation(task)
    }

    private func waitForPreparation(_ task: Task<Void, Error>) async throws {
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func loadEverything() async throws {
        try Task.checkCancellation()
        FluidAudioRuntime.enableOffline()
        let defaultVoices = Self.defaultAssetVoices
        let missing = KokoroAssets.missingFiles(
            in: assetsDirectory,
            languages: [.english, .spanish],
            voices: defaultVoices,
            foldedGenerator: foldedGenerator)
        if !missing.isEmpty {
            throw SpeechError.missingAssets(missing)
        }
        do {
            let vocabURL = assetsDirectory.appendingPathComponent(
                "\(KokoroAssets.languageRootRelative)/vocab.json")
            let loadedVocab = try KokoroTokenTimeline.loadVocab(from: vocabURL)
            let english = KokoroAneManager(
                variant: .english,
                defaultVoice: KokoroVoiceCatalog.defaultEnglishVoice,
                directory: assetsDirectory,
                version: .v3,
                foldedGenerator: foldedGenerator)
            let spanish = KokoroAneManager(
                variant: .spanish,
                defaultVoice: KokoroVoiceCatalog.defaultSpanishVoice,
                directory: assetsDirectory,
                version: .v3,
                foldedGenerator: foldedGenerator)
            try await english.initialize(
                preloadVoices: [KokoroVoiceCatalog.defaultEnglishVoice], prewarm: [.stages, .baseAlbert])
            try Task.checkCancellation()
            try await spanish.initialize(
                preloadVoices: [KokoroVoiceCatalog.defaultSpanishVoice], prewarm: [.stages, .baseAlbert])
            try Task.checkCancellation()
            englishManager = english
            spanishManager = spanish
            vocab = loadedVocab
            loadedVoices = [
                KokoroVoiceCatalog.defaultEnglishVoice,
                "ef_dora",
                KokoroVoiceCatalog.defaultSpanishVoice,
            ]
            isPrepared = true
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as SpeechError {
            throw error
        } catch {
            let missing = KokoroAssets.missingFiles(
                in: assetsDirectory,
                languages: [.english, .spanish],
                voices: defaultVoices,
                foldedGenerator: foldedGenerator)
            if !missing.isEmpty {
                throw SpeechError.missingAssets(missing)
            }
            throw SpeechError.engineFailure(error.localizedDescription)
        }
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
        activeProducers += 1
        defer { activeProducers -= 1 }
        do {
            try await produce(request, channel: channel)
            await channel.finish()
        } catch is CancellationError {
            await channel.cancel()
        } catch {
            let speech = error as? SpeechError ?? SpeechError.engineFailure(error.localizedDescription)
            await channel.fail(speech)
        }
    }

    private func produce(
        _ request: SynthesisRequest,
        channel: SpeechWorkerSynthesisChannel
    ) async throws {
        try validateVoices(request.voices)
        let paragraphs = try SpeechTextPlanner.paragraphs(
            in: request.text, forcedLanguage: request.language)
        guard !paragraphs.isEmpty else { return }
        let sentences = paragraphs.flatMap { SpeechTextPlanner.sentences(in: $0) }
        let segments: [(sentence: PlannedSentence, clause: PlannedSentence, continuation: Bool)] =
            sentences.flatMap { sentence in
                SpeechTextPlanner.clauses(in: sentence).enumerated().map { index, clause in
                    (sentence, clause, index > 0)
                }
            }
        guard !segments.isEmpty else { return }
        let languages = Set(segments.map(\.clause.language))
        let voices = Set(
            segments.map { segment in
                let language = segment.clause.language
                return request.voices[language] ?? KokoroVoiceCatalog.defaultVoice(for: language)
                    ?? KokoroVoiceCatalog.defaultEnglishVoice
            })
        let missing = KokoroAssets.missingFiles(
            in: assetsDirectory,
            languages: languages,
            voices: voices,
            foldedGenerator: foldedGenerator)
        if !missing.isEmpty {
            throw SpeechError.missingAssets(missing)
        }
        if !isPrepared {
            try await prepare()
        }
        guard let loadedVocab = vocab else {
            throw SpeechError.engineFailure("Kokoro vocabulary was not loaded")
        }
        for voice in voices where !loadedVoices.contains(voice) {
            guard KokoroVoiceCatalog.isKnown(voice) else {
                throw SpeechError.unknownVoice(voice)
            }
            let matchingLanguage = languages.first { KokoroVoiceCatalog.isCompatible(voice: voice, with: $0) }
            if let language = matchingLanguage, let manager = manager(for: language) {
                do {
                    try await manager.initialize(preloadVoices: [voice])
                    loadedVoices.insert(voice)
                } catch {
                    throw SpeechError.engineFailure(error.localizedDescription)
                }
            }
        }
        var audioOffset = 0.0
        for segment in segments {
            try Task.checkCancellation()
            let sentence = segment.clause
            let voice =
                request.voices[sentence.language]
                ?? KokoroVoiceCatalog.defaultVoice(for: sentence.language)
                ?? KokoroVoiceCatalog.defaultEnglishVoice
            guard let manager = manager(for: sentence.language) else {
                throw SpeechError.engineFailure("No Kokoro manager for \(sentence.language.rawValue)")
            }
            let stream = manager.synthesizeStreaming(
                text: sentence.text, voice: voice, speed: request.speed)
            var normalizedTimes: [(start: Double, end: Double)?] = []
            var normalizedCount = 0
            var alignedGroups: [AlignedSourceWord] = []
            var emittedGroups = Set<Int>()
            var nextNormalized = 0
            let sentenceAudioStart = audioOffset
            var mappingInitialized = false
            do {
            for try await result in stream {
                try Task.checkCancellation()
                if !mappingInitialized {
                    let normalizedText = result.normalizedText ?? sentence.text
                    normalizedCount = SourceTextAligner.normalizedTokens(in: normalizedText).count
                    normalizedTimes = Array(repeating: nil, count: normalizedCount)
                    alignedGroups = SourceTextAligner.align(
                        source: sentence.text,
                        baseOffset: sentence.range.location,
                        normalized: normalizedText)
                    mappingInitialized = true
                }
                let timings = KokoroTokenTimeline.wordTimings(
                    phonemes: result.phonemes,
                    inputIDs: result.inputIds,
                    durations: result.predictedDurations,
                    vocab: loadedVocab)
                let totalFrames = result.predictedDurations.reduce(0) { $0 + Int($1) }
                let frameSeconds: Double
                if totalFrames > 0, result.sampleRate > 0 {
                    frameSeconds =
                        Double(result.samples.count) / Double(totalFrames) / Double(result.sampleRate)
                } else {
                    frameSeconds = 0
                }
                var samples = result.samples
                var frameShift = 0
                if segment.continuation, totalFrames > 0, result.sampleRate > 0,
                    samples.count % totalFrames == 0
                {
                    let samplesPerFrame = samples.count / totalFrames
                    let dropped = Self.leadingSilentFrames(
                        samples: samples,
                        samplesPerFrame: samplesPerFrame,
                        maxFrames: min(Int(result.predictedDurations.first ?? 0), totalFrames),
                        sampleRate: result.sampleRate)
                    if dropped > 0, dropped < totalFrames {
                        samples = Array(samples.dropFirst(dropped * samplesPerFrame))
                        frameShift = dropped
                    }
                }
                for timing in timings {
                    guard nextNormalized < normalizedTimes.count else { break }
                    let startFrame = max(0, timing.startFrame - frameShift)
                    let endFrame = max(startFrame, timing.endFrame - frameShift)
                    let start = audioOffset + Double(startFrame) * frameSeconds
                    let end = max(start, audioOffset + Double(endFrame) * frameSeconds)
                    normalizedTimes[nextNormalized] = (start, end)
                    nextNormalized += 1
                }
                var chunkWords: [SpeechWord] = []
                for (index, group) in alignedGroups.enumerated() where !emittedGroups.contains(index) {
                    guard group.normalizedRange.upperBound <= nextNormalized else { continue }
                    let lower = normalizedTimes[group.normalizedRange.lowerBound]
                    let upper = normalizedTimes[group.normalizedRange.upperBound - 1]
                    guard let lower, let upper else { continue }
                    chunkWords.append(
                        SpeechWord(
                            text: group.text,
                            range: group.range,
                            startTime: lower.start,
                            endTime: max(lower.start, upper.end)))
                    emittedGroups.insert(index)
                }
                let duration = result.sampleRate > 0 ? Double(samples.count) / Double(result.sampleRate) : 0
                let chunk = SpeechAudioChunk(
                    samples: samples,
                    sampleRate: result.sampleRate,
                    startTime: audioOffset,
                    words: chunkWords)
                guard await channel.enqueue(chunk) else {
                    throw CancellationError()
                }
                audioOffset += duration
                if let streamError {
                    throw streamError
                }
                try Task.checkCancellation()
            }
            } catch {
                throw Self.wrapFluidError(error)
            }
            if mappingInitialized, nextNormalized < normalizedCount {
                let remaining = normalizedCount - nextNormalized
                let span = max(audioOffset - sentenceAudioStart, 0)
                let step = remaining > 0 ? span / Double(remaining) : 0
                for index in nextNormalized..<normalizedCount {
                    let start = sentenceAudioStart + Double(index - nextNormalized) * step
                    normalizedTimes[index] = (start, start + step)
                }
                nextNormalized = normalizedCount
            }
        }
    }

    static func wrapFluidError(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let speech = error as? SpeechError { return speech }
        return SpeechError.engineFailure(error.localizedDescription)
    }

    private static func leadingSilentFrames(
        samples: [Float],
        samplesPerFrame: Int,
        maxFrames: Int,
        sampleRate: Int
    ) -> Int {
        guard samplesPerFrame > 0, maxFrames > 0, samples.count >= samplesPerFrame * maxFrames else {
            return 0
        }
        let threshold: Float = 1e-3
        func silent(_ frame: Int) -> Bool {
            let start = frame * samplesPerFrame
            var energy: Float = 0
            for index in start..<(start + samplesPerFrame) {
                energy += samples[index] * samples[index]
            }
            return (energy / Float(samplesPerFrame)).squareRoot() < threshold
        }
        var dropped = 0
        while dropped < maxFrames, silent(dropped) {
            dropped += 1
        }
        return dropped
    }

    private func validateVoices(_ voices: [SpeechLanguage: String]) throws {
        for language in voices.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let voice = voices[language] else { continue }
            guard KokoroVoiceCatalog.isKnown(voice) else {
                throw SpeechError.unknownVoice(voice)
            }
            guard KokoroVoiceCatalog.isCompatible(voice: voice, with: language) else {
                throw SpeechError.voiceLanguageMismatch(voice: voice, language: language)
            }
        }
    }

    private func manager(for language: SpeechLanguage) -> KokoroAneManager? {
        switch language {
        case .english: return englishManager
        case .spanish: return spanishManager
        case .german: return nil
        }
    }
}
