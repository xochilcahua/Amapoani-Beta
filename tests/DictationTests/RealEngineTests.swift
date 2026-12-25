import AVFoundation
import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniDesktop

private struct RealSpeechClip {
    let language: String
    let url: URL
    let text: String
    let duration: Double
}

private enum RealSpeechEnvironment {
    static var modelDirectory: URL? {
        guard let value = ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"], !value.isEmpty else {
            return nil
        }
        let root = URL(fileURLWithPath: value, isDirectory: true)
        let fm = FileManager.default
        for candidate in [
            root,
            root.appendingPathComponent("parakeet-ultra", isDirectory: true),
            root.appendingPathComponent("models/parakeet-ultra", isDirectory: true),
        ] {
            if fm.fileExists(atPath: candidate.appendingPathComponent("Encoder.mlmodelc").path) {
                return candidate
            }
        }
        return nil
    }

    static var bakeoffRoot: URL? {
        if let value = ProcessInfo.processInfo.environment["AMAPOANI_BAKEOFF"], !value.isEmpty {
            return URL(fileURLWithPath: value, isDirectory: true)
        }
        let fallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("work/bakeoff", isDirectory: true)
        if FileManager.default.fileExists(atPath: fallback.appendingPathComponent("fleurs/list.tsv").path) {
            return fallback
        }
        return nil
    }

    static var clips: [RealSpeechClip] {
        guard let root = bakeoffRoot else { return [] }
        let list = root.appendingPathComponent("fleurs/list.tsv")
        guard let content = try? String(contentsOf: list, encoding: .utf8) else { return [] }
        var result: [RealSpeechClip] = []
        for line in content.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 3, fields[0] == "en" || fields[0] == "es" else { continue }
            let url = fields[1].hasPrefix("/")
                ? URL(fileURLWithPath: fields[1])
                : root.appendingPathComponent(fields[1])
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            guard let file = try? AVAudioFile(forReading: url) else { continue }
            let format = file.processingFormat
            let duration = Double(file.length) / format.sampleRate
            result.append(RealSpeechClip(language: fields[0], url: url, text: fields[2], duration: duration))
        }
        return result
    }

    static var available: Bool {
        modelDirectory != nil && !clips.isEmpty
    }

    static func shortest(_ language: String, count: Int) -> [RealSpeechClip] {
        clips.filter { $0.language == language }
            .sorted { $0.duration < $1.duration }
            .prefix(count)
            .map { $0 }
    }
}

private func readClip16k(_ clip: RealSpeechClip) throws -> [Float] {
    let file = try AVAudioFile(forReading: clip.url)
    let format = file.processingFormat
    let capacity = AVAudioFrameCount(file.length)
    guard capacity > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
        return []
    }
    try file.read(into: buffer)
    let frames = Int(buffer.frameLength)
    guard frames > 0, let channels = buffer.floatChannelData else { return [] }
    let channelCount = Int(format.channelCount)
    var mono: [Float]
    if channelCount <= 1 {
        mono = Array(UnsafeBufferPointer(start: channels[0], count: frames))
    } else {
        mono = [Float](repeating: 0, count: frames)
        for channel in 0..<channelCount {
            for index in 0..<frames {
                mono[index] += channels[channel][index]
            }
        }
        let scale = 1 / Float(channelCount)
        for index in 0..<frames {
            mono[index] *= scale
        }
    }
    if abs(format.sampleRate - 16_000) < 0.5 {
        return mono
    }
    let inputFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)!
    let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    let converter = AVAudioConverter(from: inputFormat, to: outputFormat)!
    let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(frames))!
    inputBuffer.frameLength = AVAudioFrameCount(frames)
    mono.withUnsafeBufferPointer { source in
        inputBuffer.floatChannelData![0].update(from: source.baseAddress!, count: frames)
    }
    let outputCapacity = AVAudioFrameCount(Double(frames) * 16_000 / Double(format.sampleRate)) + 2_048
    let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity)!
    var error: NSError?
    var supplied = false
    converter.convert(to: output, error: &error) { _, status in
        if supplied {
            status.pointee = .endOfStream
            return nil
        }
        supplied = true
        status.pointee = .haveData
        return inputBuffer
    }
    if let error { throw error }
    return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
}

private func normalizedWords(_ text: String) -> [String] {
    let lowered = text.lowercased()
    var words: [String] = []
    var current = ""
    for scalar in lowered.unicodeScalars {
        if CharacterSet.alphanumerics.contains(scalar) {
            current.unicodeScalars.append(scalar)
        } else if !current.isEmpty {
            words.append(current)
            current = ""
        }
    }
    if !current.isEmpty { words.append(current) }
    return words
}

private struct WordEditCounts {
    var substitutions = 0
    var insertions = 0
    var deletions = 0

    var indels: Int { insertions + deletions }
    var edits: Int { substitutions + insertions + deletions }
}

private func wordAlignmentCounts(_ first: [String], _ second: [String]) -> WordEditCounts {
    let n = first.count
    let m = second.count
    if n == 0 && m == 0 { return WordEditCounts() }
    var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
    for i in 0...n { dp[i][0] = i }
    for j in 0...m { dp[0][j] = j }
    if n > 0 && m > 0 {
        for i in 1...n {
            for j in 1...m {
                let cost = first[i - 1] == second[j - 1] ? 0 : 1
                dp[i][j] = min(dp[i - 1][j] + 1, dp[i][j - 1] + 1, dp[i - 1][j - 1] + cost)
            }
        }
    }
    var counts = WordEditCounts()
    var i = n
    var j = m
    while i > 0 || j > 0 {
        if i > 0, j > 0, first[i - 1] == second[j - 1], dp[i][j] == dp[i - 1][j - 1] {
            i -= 1
            j -= 1
        } else if i > 0, j > 0, dp[i][j] == dp[i - 1][j - 1] + 1 {
            counts.substitutions += 1
            i -= 1
            j -= 1
        } else if i > 0, dp[i][j] == dp[i - 1][j] + 1 {
            counts.insertions += 1
            i -= 1
        } else {
            counts.deletions += 1
            j -= 1
        }
    }
    return counts
}

private func wordDifferenceFraction(_ first: String, _ second: String) -> Double {
    let a = normalizedWords(first)
    let b = normalizedWords(second)
    let denominator = max(b.count, 1)
    if a.isEmpty && b.isEmpty { return 0 }
    let counts = wordAlignmentCounts(a, b)
    return Double(counts.edits) / Double(denominator)
}

private func joinDisplayed(_ first: String, _ second: String) -> String {
    let a = first.trimmingCharacters(in: .whitespacesAndNewlines)
    let b = second.trimmingCharacters(in: .whitespacesAndNewlines)
    if a.isEmpty { return b }
    if b.isEmpty { return a }
    return a + " " + b
}

private struct DisplayedPreview {
    static func text(draft: String, previewText: String, previewLocation: Int?) -> String {
        guard !previewText.isEmpty else { return draft }
        let ns = draft as NSString
        let location = min(max(0, previewLocation ?? ns.length), ns.length)
        let prefix = ns.substring(to: location)
        let suffix = ns.substring(from: location)
        if suffix.isEmpty {
            if prefix.isEmpty { return previewText }
            if let last = prefix.last, let first = previewText.first,
               !last.isWhitespace, !first.isWhitespace {
                return prefix + " " + previewText
            }
            return prefix + previewText
        }
        return prefix + previewText + suffix
    }
}

@MainActor
private final class RealRig {
    let device: FakeAudioInputDevice
    let capture: AudioCapture
    let transcriber: ParakeetSpeechTranscriber
    let deliverer: FakeDestinationDeliverer
    let coordinator: DictationCoordinator
    let store: InteractionStore
    let harness: StoreHarness
    let log: EventLog
    let clock: any DictationClock

    init(
        modelDirectory: URL,
        language: AmapoaniCore.SpeechLanguage,
        clock: any DictationClock = SystemDictationClock(),
        captureResult: DestinationCapture = .none,
        checkResult: DestinationCheck = .verified,
        deliveryResult: DeliveryResult = .delivered
    ) {
        self.clock = clock
        let format = AudioFormat(sampleRate: 16_000, channels: 1)
        device = FakeAudioInputDevice(format: format)
        capture = AudioCapture(device: device, timeLimitMinutes: 10)
        transcriber = ParakeetSpeechTranscriber(assetsDirectory: modelDirectory)
        deliverer = FakeDestinationDeliverer(
            captureResult: captureResult,
            checkResult: checkResult,
            deliveryResult: deliveryResult)
        coordinator = DictationCoordinator(
            transcriber: transcriber,
            capture: capture,
            deliverer: deliverer,
            clock: clock,
            language: { language },
            microphonePermission: { true })
        store = InteractionStore()
        harness = StoreHarness(store: store, coordinator: coordinator)
        log = harness.log
    }

    func start(expanded: Bool, destination: DictationDestination = .none) async throws -> SpeechTaskID {
        if !store.state.draft.isEmpty {
            store.apply(.clearDraft)
        }
        if store.state.isExpanded != expanded {
            if expanded {
                store.apply(.expand)
            } else {
                store.apply(.collapse)
            }
        }
        let taskID = harness.start(expanded: expanded, destination: destination)
        let ready = await waitFor(timeout: 3) {
            self.capture.state == .recording && self.capture.frameCount == 0
        }
        try #require(ready, "Recording did not start; events: \(log.events)")
        return taskID
    }

    func feed(_ samples: [Float], chunkSize: Int = 4_096) async {
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + chunkSize)
            device.emit(Array(samples[offset..<end]))
            offset = end
            await Task.yield()
        }
        _ = await waitFor(timeout: 5) {
            self.capture.frameCount >= samples.count - 64
        }
        try? await Task.sleep(nanoseconds: 30_000_000)
    }

    func feedRealtime(_ samples: [Float], chunkSize: Int = 1_600) async {
        let start = ContinuousClock.now
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + chunkSize)
            device.emit(Array(samples[offset..<end]))
            offset = end
            let targetSeconds = Double(offset) / 16_000.0
            let elapsed = ContinuousClock.now - start
            let target = Duration.seconds(targetSeconds)
            if target > elapsed {
                try? await Task.sleep(for: target - elapsed)
            }
        }
        _ = await waitFor(timeout: 3) {
            self.capture.frameCount >= samples.count - 64
        }
    }

    func finishAndWait(eventStart: Int, timeout: TimeInterval = 3) async -> Bool {
        harness.finish()
        return await waitFor(timeout: timeout) {
            let activityDone = self.store.state.activity == .none
            let finished = self.log.events[eventStart...].contains { event in
                switch event {
                case .dictationFinished, .failed:
                    return true
                default:
                    return false
                }
            }
            return activityDone && finished
        }
    }

    func waitIdle() async {
        _ = await waitFor(timeout: 3) {
            self.store.state.activity == .none && self.capture.state == .idle
        }
        await settle()
    }

    func waitForQuiescentEvents(
        since eventStart: Int,
        minimum: Int = 1,
        quietMilliseconds: UInt64 = 350,
        timeout: TimeInterval = 3
    ) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        var lastCount = -1
        var quietStart = ContinuousClock.now
        while ContinuousClock.now < deadline {
            let count = log.events.count - eventStart
            if count >= minimum {
                if count != lastCount {
                    lastCount = count
                    quietStart = ContinuousClock.now
                } else if quietStart.duration(to: .now) >= .milliseconds(quietMilliseconds) {
                    return true
                }
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return log.events.count - eventStart >= minimum
    }
}

private struct LiveMeasurement {
    var clips = 0
    var clipsWithPreview = 0
    var settledPreviews = 0
    var emptyPreviews = 0
    var emptyPreviewsWithContent = 0
    var comparedWords = 0
    var differingWords = 0
    var differences: [PreviewDifference: Int] = [:]
}

@MainActor
private func measureLiveText(
    language: String,
    coreLanguage: AmapoaniCore.SpeechLanguage,
    model: URL
) async throws -> LiveMeasurement {
    let clock = ManualDictationClock()
    let rig = RealRig(modelDirectory: model, language: coreLanguage, clock: clock)
    try await rig.transcriber.prepare()
    let clips = RealSpeechEnvironment.clips.filter { $0.language == language }
    var measurement = LiveMeasurement()
    measurement.clips = clips.count
    var emptyExamples = 0
    for clip in clips {
        let samples = try readClip16k(clip)
        let reference = try await rig.transcriber.transcribe(
            TranscriptionRequest(
                samples: samples,
                sampleRate: 16_000,
                language: coreLanguage == .spanish ? .spanish : .english))
        let referenceWords = reference.words.flatMap { word -> [(token: String, start: Double, end: Double)] in
            normalizedWords(word.text).map { ($0, word.startTime, word.endTime) }
        }
        var settled: [(range: Range<Int>, text: String)] = []
        rig.coordinator.onDiagnostic = { diagnostic in
            if case .previewSettled(let range, let text) = diagnostic {
                settled.append((range, text))
            }
        }
        let eventStart = rig.log.events.count
        _ = try await rig.start(expanded: true, destination: .none)
        var offset = 0
        let step = 4_800
        while offset < samples.count {
            let end = min(samples.count, offset + step)
            rig.device.emit(Array(samples[offset..<end]))
            offset = end
            clock.advance(milliseconds: 50)
            for _ in 0..<3 {
                await Task.yield()
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while rig.coordinator.isLiveWorkInFlight, ContinuousClock.now < deadline {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
            _ = await waitFor(timeout: 2) { rig.capture.frameCount >= offset }
        }
        _ = await rig.finishAndWait(eventStart: eventStart, timeout: 4)
        rig.coordinator.onDiagnostic = nil
        await rig.waitIdle()
        var clipHadPreview = false
        for preview in settled {
            measurement.settledPreviews += 1
            let lower = Double(preview.range.lowerBound) / 16_000
            let upper = Double(preview.range.upperBound) / 16_000
            let words = normalizedWords(preview.text)
            if words.isEmpty {
                measurement.emptyPreviews += 1
                let earlyWords = referenceWords.filter { word in
                    word.end > lower && word.end <= upper - 0.5
                }
                if !earlyWords.isEmpty {
                    measurement.emptyPreviewsWithContent += 1
                    if emptyExamples < 5 {
                        emptyExamples += 1
                        let audio = samples[preview.range]
                        var sum: Float = 0
                        for sample in audio { sum += sample * sample }
                        let rms = audio.isEmpty ? 0 : (sum / Float(audio.count)).squareRoot()
                        let again = try? await rig.transcriber.transcribe(
                            TranscriptionRequest(
                                samples: Array(audio),
                                sampleRate: 16_000,
                                language: coreLanguage == .spanish ? .spanish : .english))
                        print(
                            "METRIC language=\(language) empty_example lower=\(String(format: "%.2f", lower)) upper=\(String(format: "%.2f", upper)) rms=\(String(format: "%.5f", rms)) words=\(earlyWords.map(\.token)) again=\((again?.text ?? "nil").debugDescription)")
                    }
                }
                continue
            }
            clipHadPreview = true
            let finalWords = referenceWords
                .filter { ($0.start + $0.end) / 2 >= lower && ($0.start + $0.end) / 2 < upper }
                .map(\.token)
            let compared = Array(words.dropLast())
            guard !compared.isEmpty else { continue }
            let differences = previewDifferences(compared, finalWords)
            measurement.comparedWords += compared.count
            measurement.differingWords += differences.count
            for difference in differences {
                measurement.differences[difference, default: 0] += 1
            }
        }
        if clipHadPreview { measurement.clipsWithPreview += 1 }
    }
    return measurement
}

@MainActor
private func reportLiveText(
    _ measurement: LiveMeasurement,
    language: String
) -> Double {
    let clipShare = measurement.clips == 0 ? 0 : Double(measurement.clipsWithPreview) / Double(measurement.clips)
    let wordShare = measurement.comparedWords == 0 ? 0 : Double(measurement.differingWords) / Double(measurement.comparedWords)
    print(
        "METRIC language=\(language) clips=\(measurement.clips) clips_with_preview=\(measurement.clipsWithPreview) clip_share=\(String(format: "%.3f", clipShare)) settled_previews=\(measurement.settledPreviews) empty_previews=\(measurement.emptyPreviews) empty_with_content=\(measurement.emptyPreviewsWithContent) compared_words=\(measurement.comparedWords) differing_words=\(measurement.differingWords) word_share=\(String(format: "%.4f", wordShare))")
    let top = measurement.differences.sorted { first, second in
        first.value == second.value ? first.key.preview ?? "" < second.key.preview ?? "" : first.value > second.value
    }.prefix(10)
    for (difference, count) in top {
        print(
            "METRIC language=\(language) difference=\(difference.preview ?? "-")->\(difference.final ?? "-") count=\(count)")
    }
    return wordShare
}

@MainActor
@Test(
    "Real engine live English text stays within ten percent of the final text of its range",
    .enabled(if: RealSpeechEnvironment.available, "AMAPOANI_SPEECH_MODELS and bake-off clips are required")
)
func realEngineLiveTextEnglish() async throws {
    let model = try #require(RealSpeechEnvironment.modelDirectory)
    let measurement = try await measureLiveText(language: "en", coreLanguage: .english, model: model)
    let share = reportLiveText(measurement, language: "en")
    #expect(share <= 0.10, "English word share \(share) is over 10 percent")
}

@MainActor
@Test(
    "Real engine live Spanish text stays within ten percent of the final text of its range",
    .enabled(if: RealSpeechEnvironment.available, "AMAPOANI_SPEECH_MODELS and bake-off clips are required")
)
func realEngineLiveTextSpanish() async throws {
    let model = try #require(RealSpeechEnvironment.modelDirectory)
    let measurement = try await measureLiveText(language: "es", coreLanguage: .spanish, model: model)
    let share = reportLiveText(measurement, language: "es")
    #expect(share <= 0.10, "Spanish word share \(share) is over 10 percent")
}

@MainActor
@Test(
    "Real engine shows words within one and a quarter seconds of speech in English and Spanish",
    .enabled(if: RealSpeechEnvironment.available, "AMAPOANI_SPEECH_MODELS and bake-off clips are required")
)
func realEngineWordLatency() async throws {
    let model = try #require(RealSpeechEnvironment.modelDirectory)
    var allLatencies: [Double] = []
    var worst = 0.0
    var failures: [String] = []
    for (language, coreLanguage) in [("en", AmapoaniCore.SpeechLanguage.english), ("es", AmapoaniCore.SpeechLanguage.spanish)] {
        let rig = RealRig(modelDirectory: model, language: coreLanguage)
        try await rig.transcriber.prepare()
        let clips = RealSpeechEnvironment.shortest(language, count: 2)
        for clip in clips {
            let speech = try readClip16k(clip)
            let whole = try await rig.transcriber.transcribe(
                TranscriptionRequest(samples: speech, sampleRate: 16_000, language: .english == coreLanguage ? .english : .spanish))
            let timedWords = whole.words.flatMap { word -> [(token: String, end: Double)] in
                normalizedWords(word.text).map { ($0, word.endTime) }
            }
            let trailing = [Float](repeating: 0, count: 8_000)
            let eventStart = rig.log.events.count
            _ = try await rig.start(expanded: true, destination: .none)
            let clipStart = ContinuousClock.now
            await rig.feedRealtime(speech + trailing)
            try? await Task.sleep(nanoseconds: 200_000_000)
            let timedEvents = rig.log.timed[eventStart...]
            var committed = ""
            var preview = ""
            var snapshots: [(time: Double, tokens: [String], kind: String)] = []
            for timed in timedEvents {
                let kind: String
                switch timed.event {
                case .segment(_, let text):
                    committed = joinDisplayed(committed, text)
                    kind = "segment"
                case .preview(_, let text):
                    preview = text
                    kind = "preview"
                case .failed, .dictationFinished:
                    continue
                default:
                    continue
                }
                let elapsed = clipStart.duration(to: timed.time)
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                let displayed = joinDisplayed(committed, preview)
                snapshots.append((seconds, normalizedWords(displayed), kind))
            }
            _ = await rig.finishAndWait(eventStart: eventStart)
            for (index, word) in timedWords.enumerated() {
                var found: Double?
                for snapshot in snapshots {
                    if snapshot.tokens.count > index, snapshot.tokens[index] == word.token {
                        found = snapshot.time
                        break
                    }
                }
                guard let found else {
                    failures.append("\(language):\(clip.url.lastPathComponent) missing live word \(word.token) at \(index)")
                    continue
                }
                let latency = max(0, found - word.end)
                allLatencies.append(latency)
                worst = max(worst, latency)
                if latency > 1.25 {
                    let kind = snapshots.first { $0.tokens.count > index && $0.tokens[index] == word.token }?.kind ?? "-"
                    print(
                        "METRIC late_word language=\(language) clip=\(clip.url.lastPathComponent) index=\(index) token=\(word.token) end=\(String(format: "%.3f", word.end)) found=\(String(format: "%.3f", found)) latency=\(String(format: "%.3f", latency)) kind=\(kind)")
                    failures.append(
                        "\(language):\(clip.url.lastPathComponent) word \(word.token) latency \(String(format: "%.3f", latency)) s")
                }
            }
            await rig.waitIdle()
        }
    }
    let sorted = allLatencies.sorted()
    let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
    print(
        "METRIC word_latency_samples=\(sorted.count) word_latency_median_s=\(String(format: "%.3f", median)) word_latency_p95_s=\(String(format: "%.3f", p95)) word_latency_worst_s=\(String(format: "%.3f", worst))")
    #expect(!sorted.isEmpty)
    #expect(failures.isEmpty, "\(failures.prefix(5))")
}

@MainActor
@Test(
    "Real engine stop to delivered text stays under 500 ms for a 10 second recording",
    .enabled(if: RealSpeechEnvironment.available, "AMAPOANI_SPEECH_MODELS and bake-off clips are required")
)
func realEngineStopToDeliveredTextLatency() async throws {
    let model = try #require(RealSpeechEnvironment.modelDirectory)
    let clips = RealSpeechEnvironment.clips.filter { $0.language == "en" && $0.duration >= 10 }
    let clip = try #require(clips.first)
    let full = try readClip16k(clip)
    let samples = Array(full.prefix(160_000))
    let rig = RealRig(
        modelDirectory: model,
        language: .english,
        captureResult: FakeDestinationDeliverer.verifiedCapture(named: "Notes"),
        checkResult: .verified,
        deliveryResult: .delivered)
    try await rig.transcriber.prepare()
    var latencies: [Double] = []
    for _ in 0..<9 {
        let eventStart = rig.log.events.count
        _ = try await rig.start(expanded: false, destination: .verified(label: "Notes"))
        await rig.feed(samples)
        let deliverBefore = rig.log.deliveries.count
        let stop = ContinuousClock.now
        rig.harness.finish()
        let delivered = await waitFor(timeout: 3) {
            rig.log.deliveries.count > deliverBefore && rig.store.state.activity == .none
        }
        let elapsed = stop.duration(to: ContinuousClock.now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        if !delivered {
            Issue.record("Delivery did not complete in time")
            break
        }
        latencies.append(seconds)
        await rig.waitIdle()
        _ = eventStart
    }
    let sorted = latencies.sorted()
    let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    print(
        "METRIC stop_to_delivered_runs=\(sorted.map { String(format: "%.3f", $0) }.joined(separator: ",")) stop_to_delivered_median_s=\(String(format: "%.3f", median))")
    #expect(latencies.count == 9)
    #expect(median <= 0.5)
}

@MainActor
@Test(
    "Real engine segmented transcription matches the whole recording without lost or doubled words",
    .enabled(if: RealSpeechEnvironment.available, "AMAPOANI_SPEECH_MODELS and bake-off clips are required")
)
func realEngineSegmentationMatchesWholeRecording() async throws {
    let model = try #require(RealSpeechEnvironment.modelDirectory)
    let silence = [Float](repeating: 0, count: 9_600)
    var failures: [String] = []
    var measured = 0
    var totalSubstitutions = 0
    var totalIndels = 0
    for (language, coreLanguage) in [("en", AmapoaniCore.SpeechLanguage.english), ("es", AmapoaniCore.SpeechLanguage.spanish)] {
        let rig = RealRig(modelDirectory: model, language: coreLanguage)
        try await rig.transcriber.prepare()
        let selected = RealSpeechEnvironment.shortest(language, count: 4)
        let clipSamples = try selected.map { try readClip16k($0) }
        let pauseRecording = clipSamples[0] + silence + clipSamples[1]
        var continuousRecording: [Float] = []
        for samples in clipSamples {
            continuousRecording.append(contentsOf: samples)
        }
        let cases: [(String, [Float])] = [
            ("\(language)-pause", pauseRecording),
            ("\(language)-continuous", continuousRecording),
        ]
        for (name, samples) in cases {
            let speechLanguage: AmapoaniSpeech.SpeechLanguage = coreLanguage == .spanish ? .spanish : .english
            let whole = try await rig.transcriber.transcribe(
                TranscriptionRequest(samples: samples, sampleRate: 16_000, language: speechLanguage))
            let eventStart = rig.log.events.count
            var cuts: [Range<Int>] = []
            rig.coordinator.onDiagnostic = { diagnostic in
                if case .segmentCut(let range) = diagnostic {
                    cuts.append(range)
                }
            }
            _ = try await rig.start(expanded: false, destination: .none)
            await rig.feed(samples)
            let cut = await waitFor(timeout: 3) {
                rig.log.events[eventStart...].contains { event in
                    if case .segment = event { return true }
                    return false
                }
            }
            if !cut {
                failures.append("\(name): no segment was cut during a \(String(format: "%.1f", Double(samples.count) / 16_000)) s recording")
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
            let finished = await rig.finishAndWait(eventStart: eventStart, timeout: 4)
            if !finished {
                failures.append("\(name): did not finish")
                continue
            }
            var parts: [String] = []
            for event in rig.log.events[eventStart...] {
                switch event {
                case .segment(_, let text):
                    parts.append(text)
                case .dictationFinished(_, let remaining):
                    if !remaining.isEmpty { parts.append(remaining) }
                default:
                    break
                }
            }
            rig.coordinator.onDiagnostic = nil
            for (index, range) in cuts.enumerated() {
                let seconds = Double(range.upperBound) / 16_000
                let inside = whole.words.first { $0.startTime < seconds && seconds < $0.endTime }
                var levels: [String] = []
                var frame = range.upperBound - 3_200
                while frame < range.upperBound + 3_200 {
                    let lower = max(0, frame)
                    let upper = min(samples.count, frame + 320)
                    if lower < upper {
                        var sum: Float = 0
                        for position in lower..<upper { sum += samples[position] * samples[position] }
                        levels.append(String(format: "%.5f", (sum / Float(upper - lower)).squareRoot()))
                    }
                    frame += 320
                }
                let before = index < parts.count
                    ? normalizedWords(parts[index]).suffix(4).joined(separator: " ")
                    : "-"
                let after = index + 1 < parts.count
                    ? normalizedWords(parts[index + 1]).prefix(4).joined(separator: " ")
                    : "-"
                print(
                    "METRIC segmentation_cut name=\(name) cut=\(index) at=\(String(format: "%.3f", seconds)) inside_word=\(inside.map(\.text) ?? "-") before=[\(before)] after=[\(after)] levels=\(levels.joined(separator: ","))")
            }
            let combined = parts.joined(separator: " ")
            let wholeTokens = normalizedWords(whole.text)
            let combinedTokens = normalizedWords(combined)
            let counts = wordAlignmentCounts(wholeTokens, combinedTokens)
            measured += 1
            totalSubstitutions += counts.substitutions
            totalIndels += counts.indels
            if counts.indels != 0 || wholeTokens.count != combinedTokens.count {
                failures.append(
                    "\(name): lost=\(counts.insertions) doubled=\(counts.deletions) substitutions=\(counts.substitutions) parts=\(parts.count) whole=\(wholeTokens.count) combined=\(combinedTokens.count)")
            }
            await rig.waitIdle()
        }
    }
    print(
        "METRIC segmentation_recordings_measured=\(measured) segmentation_indels=\(totalIndels) segmentation_substitutions=\(totalSubstitutions)")
    #expect(measured == 4)
    #expect(failures.isEmpty, "\(failures.prefix(5))")
}
