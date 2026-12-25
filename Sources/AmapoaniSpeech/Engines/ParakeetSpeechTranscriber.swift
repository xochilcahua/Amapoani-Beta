import Foundation
import FluidAudio

public actor ParakeetSpeechTranscriber: SpeechTranscriber {
    static let requiredAssetNames = [
        "Preprocessor.mlmodelc",
        "Encoder.mlmodelc",
        "Decoder.mlmodelc",
        "JointDecisionv3.mlmodelc",
        "parakeet_vocab.json",
    ]

    private let assetsDirectory: URL
    private var manager: AsrManager?
    private var preparationTask: Task<Void, Error>?
    private var isPrepared = false

    public init(assetsDirectory: URL) {
        self.assetsDirectory = assetsDirectory
    }

    public static var requiredAssetPaths: [String] {
        requiredAssetNames
    }

    public static func assetDiskSizeBytes(in directory: URL) -> Int64 {
        var total: Int64 = 0
        for name in requiredAssetNames {
            total += KokoroAssets.directorySize(directory.appendingPathComponent(name))
        }
        return total
    }

    public static func missingAssets(in directory: URL) -> [String] {
        var missing: [String] = []
        let fm = FileManager.default
        for name in requiredAssetNames {
            let url = directory.appendingPathComponent(name)
            if name.hasSuffix(".mlmodelc") {
                if !isCompleteBundle(url) {
                    missing.append(name)
                }
            } else {
                var isDirectory: ObjCBool = false
                let exists = fm.fileExists(atPath: url.path, isDirectory: &isDirectory)
                let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
                if !exists || isDirectory.boolValue || size == 0 {
                    missing.append(name)
                }
            }
        }
        return missing.sorted()
    }

    private static func isCompleteBundle(_ url: URL) -> Bool {
        for item in ["coremldata.bin", "model.mil", "weights/weight.bin"] {
            if !FileManager.default.fileExists(atPath: url.appendingPathComponent(item).path) {
                return false
            }
        }
        return true
    }

    public func prepare() async throws {
        if isPrepared { return }
        if let task = preparationTask {
            return try await waitForPreparation(task)
        }
        try Task.checkCancellation()
        let task = Task { try await self.loadModels() }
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

    private func loadModels() async throws {
        try Task.checkCancellation()
        FluidAudioRuntime.enableOffline()
        let missing = Self.missingAssets(in: assetsDirectory)
        if !missing.isEmpty {
            throw SpeechError.missingAssets(missing)
        }
        do {
            let models = try AsrModels.loadLocal(from: assetsDirectory, version: .ultra)
            try Task.checkCancellation()
            manager = AsrManager(models: models)
            isPrepared = true
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as SpeechError {
            throw error
        } catch {
            throw SpeechError.engineFailure(error.localizedDescription)
        }
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        guard request.sampleRate == TranscriptionRequest.sampleRate else {
            throw SpeechError.invalidSampleRate(
                expected: TranscriptionRequest.sampleRate, actual: request.sampleRate)
        }
        guard request.samples.count >= 4_800 else {
            return .empty
        }
        let hasSignal = request.samples.contains { abs($0) > 1e-6 }
        guard hasSignal else {
            return .empty
        }
        if !isPrepared {
            try await prepare()
        }
        guard let manager else {
            throw SpeechError.engineFailure("Parakeet manager was not loaded")
        }
        let language: Language? = request.language.map { language in
            switch language {
            case .english: return .english
            case .spanish: return .spanish
            case .german: return .german
            }
        }
        do {
            var state = TdtDecoderState.make()
            let result = try await manager.transcribe(
                request.samples, decoderState: &state, language: language)
            return Self.result(from: result, samples: request.samples)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SpeechError.engineFailure(error.localizedDescription)
        }
    }

    static func result(from asr: ASRResult, samples: [Float]) -> TranscriptionResult {
        let text = asr.text
        guard !text.isEmpty else {
            return .empty
        }
        let duration = Double(samples.count) / Double(TranscriptionRequest.sampleRate)
        let timings = buildWordTimings(from: asr.tokenTimings ?? [])
        if !timings.isEmpty {
            let mapped = mapWords(timings, into: text, duration: duration)
            if mapped.count == timings.count {
                return TranscriptionResult(text: text, words: mapped)
            }
        }
        let fallback = fallbackWords(in: text, timings: timings, duration: duration)
        return TranscriptionResult(text: text, words: fallback)
    }

    private static func mapWords(
        _ timings: [WordTiming],
        into text: String,
        duration: Double
    ) -> [SpeechWord] {
        let ns = text as NSString
        var cursor = 0
        var result: [SpeechWord] = []
        for timing in timings {
            let word = timing.word
            guard !word.isEmpty, cursor <= ns.length else { continue }
            var searchRange = NSRange(location: cursor, length: ns.length - cursor)
            var found = ns.range(of: word, options: [], range: searchRange)
            if found.location == NSNotFound {
                found = ns.range(
                    of: word, options: [.caseInsensitive], range: searchRange)
            }
            if found.location == NSNotFound {
                continue
            }
            let range = UTF16Range(found)
            let start = clamped(timing.startTime, duration: duration)
            let end = max(start, clamped(timing.endTime, duration: duration))
            result.append(SpeechWord(text: word, range: range, startTime: start, endTime: end))
            cursor = found.location + found.length
            searchRange = NSRange(location: cursor, length: max(0, ns.length - cursor))
        }
        return result
    }

    private static func fallbackWords(
        in text: String,
        timings: [WordTiming],
        duration: Double
    ) -> [SpeechWord] {
        let ns = text as NSString
        var tokens: [(String, UTF16Range)] = []
        var index = 0
        let length = ns.length
        while index < length {
            while index < length, isWhitespace(ns.character(at: index)) {
                index += 1
            }
            let start = index
            while index < length, !isWhitespace(ns.character(at: index)) {
                index += 1
            }
            if index > start {
                let range = NSRange(location: start, length: index - start)
                tokens.append((ns.substring(with: range), UTF16Range(range)))
            }
        }
        guard !tokens.isEmpty else { return [] }
        let step = duration / Double(tokens.count)
        return tokens.enumerated().map { index, token in
            let start: Double
            let end: Double
            if index < timings.count {
                start = clamped(timings[index].startTime, duration: duration)
                end = max(start, clamped(timings[index].endTime, duration: duration))
            } else {
                start = Double(index) * step
                end = start + step
            }
            return SpeechWord(text: token.0, range: token.1, startTime: start, endTime: end)
        }
    }

    private static func clamped(_ value: Double, duration: Double) -> Double {
        guard value.isFinite else { return 0 }
        if duration <= 0 { return max(0, value) }
        return min(max(value, 0), duration)
    }

    private static func isWhitespace(_ unit: unichar) -> Bool {
        guard let scalar = UnicodeScalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}
