import AVFoundation
import Foundation
import AmapoaniSpeech

func nowMs() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
}

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
            task_info(
                mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
        }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return Double(info.phys_footprint) / 1_000_000
}

func peakRSSMB() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_maxrss) / 1_000_000
}

func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    if sorted.count % 2 == 1 {
        return sorted[sorted.count / 2]
    }
    return (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
}

func writeJSON(_ object: Any, to path: String) throws {
    let data = try JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: URL(fileURLWithPath: path))
}

func printJSON(_ object: Any) throws {
    let data = try JSONSerialization.data(
        withJSONObject: object, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

struct TextsFile: Decodable {
    let listen: [String: [String]]
}

func loadTexts(_ path: String) throws -> [String: (lang: String, text: String)] {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let file = try JSONDecoder().decode(TextsFile.self, from: data)
    var result: [String: (lang: String, text: String)] = [:]
    for (key, value) in file.listen where value.count >= 2 {
        result[key] = (value[0], value[1])
    }
    return result
}

func read16kMono(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let capacity = AVAudioFrameCount(file.length)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)!
    try file.read(into: buffer)
    guard let channel = buffer.floatChannelData?[0] else { return [] }
    let frames = Int(buffer.frameLength)
    if format.channelCount == 1 && abs(format.sampleRate - 16_000) < 1 {
        return Array(UnsafeBufferPointer(start: channel, count: frames))
    }
    let inputFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)!
    let mono = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(frames))!
    mono.frameLength = AVAudioFrameCount(frames)
    mono.floatChannelData![0].update(from: channel, count: frames)
    let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    let converter = AVAudioConverter(from: inputFormat, to: outputFormat)!
    let outCapacity = AVAudioFrameCount(Double(frames) * 16_000 / format.sampleRate) + 2048
    let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCapacity)!
    var conversionError: NSError?
    var supplied = false
    converter.convert(to: output, error: &conversionError) { _, status in
        if supplied {
            status.pointee = .endOfStream
            return nil
        }
        supplied = true
        status.pointee = .haveData
        return mono
    }
    if let conversionError { throw conversionError }
    return Array(
        UnsafeBufferPointer(
            start: output.floatChannelData![0], count: Int(output.frameLength)))
}

func resampleTo16k(_ samples: [Float]) -> [Float] {
    let inputFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
    let converter = AVAudioConverter(from: inputFormat, to: outputFormat)!
    let input = AVAudioPCMBuffer(
        pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(samples.count))!
    input.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { source in
        input.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
    }
    let capacity = AVAudioFrameCount(samples.count * 2 / 3 + 2048)
    let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity)!
    var conversionError: NSError?
    var supplied = false
    converter.convert(to: output, error: &conversionError) { _, status in
        if supplied {
            status.pointee = .endOfStream
            return nil
        }
        supplied = true
        status.pointee = .haveData
        return input
    }
    return Array(
        UnsafeBufferPointer(
            start: output.floatChannelData![0], count: Int(output.frameLength)))
}

func runKokoro(models: String, textsPath: String, folded: Bool, runs: Int) async throws {
    let texts = try loadTexts(textsPath)
    let directory = URL(fileURLWithPath: models, isDirectory: true)
    let engine = KokoroSpeechSynthesizer(
        assetsDirectory: directory, foldedGenerator: folded)
    let loadStart = nowMs()
    try await engine.prepare()
    let loadMs = nowMs() - loadStart
    let warmupChunks = try await collect(engine.synthesize(SynthesisRequest(text: "Ready.")))
    _ = warmupChunks
    var passages: [String: Any] = [:]
    for key in texts.keys.sorted() {
        guard let entry = texts[key] else { continue }
        if entry.lang == "de" {
            var refused = false
            do {
                _ = try await collect(engine.synthesize(SynthesisRequest(text: entry.text)))
            } catch let error as SpeechError {
                if case .unsupportedLanguage = error {
                    refused = true
                }
            }
            passages[key] = ["lang": entry.lang, "unsupported": refused]
            continue
        }
        var firstTimes: [Double] = []
        var totalTimes: [Double] = []
        var totalSamples = 0
        var wordCount = 0
        var invalidWords = 0
        for _ in 0..<runs {
            let start = nowMs()
            var first = 0.0
            let stream = engine.synthesize(SynthesisRequest(text: entry.text))
            var firstPassage = true
            var audioOffset = 0.0
            var previousUpper = 0
            var previousEnd = 0.0
            let text = entry.text
            for try await chunk in stream {
                if first == 0 {
                    first = nowMs() - start
                }
                if firstPassage {
                    audioOffset = 0.0
                    previousUpper = 0
                    previousEnd = 0.0
                    firstPassage = false
                }
                if chunk.sampleRate != 24_000 || chunk.samples.isEmpty {
                    invalidWords += 1
                }
                totalSamples += chunk.samples.count
                for word in chunk.words {
                    wordCount += 1
                    let validRange = word.range.isValid(in: text)
                    let validSubstring = validRange && word.range.substring(in: text) == word.text
                    let validOrder = word.range.location >= previousUpper
                    let validTime =
                        word.startTime >= previousEnd - 0.0001
                        && word.endTime >= word.startTime
                    if !(validRange && validSubstring && validOrder && validTime) {
                        invalidWords += 1
                    }
                    previousUpper = word.range.upperBound
                    previousEnd = word.endTime
                }
                audioOffset += chunk.duration
            }
            let total = nowMs() - start
            firstTimes.append(first)
            totalTimes.append(total)
        }
        passages[key] = [
            "lang": entry.lang,
            "first_ms": median(firstTimes),
            "first_runs_ms": firstTimes,
            "total_ms": median(totalTimes),
            "total_runs_ms": totalTimes,
            "audio_s": Double(totalSamples) / Double(max(1, runs)) / 24_000.0,
            "words": wordCount / max(1, runs),
            "invalid_words": invalidWords,
        ]
    }
    let voices = KokoroSpeechSynthesizer.defaultAssetVoices
    let disk = KokoroSpeechSynthesizer.assetDiskSizeBytes(
        in: directory, languages: [.english, .spanish], voices: voices,
        foldedGenerator: folded)
    let required = KokoroSpeechSynthesizer.requiredAssetPaths(
        languages: [.english, .spanish], voices: voices, foldedGenerator: folded)
    let output: [String: Any] = [
        "config": folded ? "folded" : "base",
        "load_ms": loadMs,
        "peak_rss_mb": peakRSSMB(),
        "footprint_mb": footprintMB(),
        "disk_mb": Double(disk) / 1_000_000.0,
        "required_files": required,
        "required_count": required.count,
        "runs": runs,
        "passages": passages,
    ]
    try printJSON(output)
}

func collect(_ stream: AsyncThrowingStream<SpeechAudioChunk, Error>) async throws -> [SpeechAudioChunk] {
    var chunks: [SpeechAudioChunk] = []
    for try await chunk in stream {
        chunks.append(chunk)
    }
    return chunks
}

func runParakeet(models: String, folder: String, clipsPath: String, outPath: String?) async throws {
    let directory = URL(fileURLWithPath: models, isDirectory: true)
    let engine = ParakeetSpeechTranscriber(assetsDirectory: directory)
    let loadStart = nowMs()
    try await engine.prepare()
    let loadMs = nowMs() - loadStart
    let list = try String(contentsOfFile: clipsPath, encoding: .utf8)
        .split(separator: "\n")
        .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    let base = URL(fileURLWithPath: folder, isDirectory: true)
    var items: [[String: Any]] = []
    var warmupDone = false
    for row in list where row.count >= 3 {
        let lang = row[0]
        let rawPath = row[1]
        let ref = row[2]
        let url: URL
        if rawPath.hasPrefix("/") {
            url = URL(fileURLWithPath: rawPath)
        } else {
            url = base.appendingPathComponent(rawPath)
        }
        let samples = try read16kMono(url)
        if !warmupDone {
            _ = try await engine.transcribe(TranscriptionRequest(samples: samples))
            _ = try await engine.transcribe(TranscriptionRequest(samples: samples))
            warmupDone = true
        }
        let start = nowMs()
        let result = try await engine.transcribe(TranscriptionRequest(samples: samples))
        let elapsed = nowMs() - start
        items.append([
            "lang": lang,
            "wav": url.path,
            "ref": ref,
            "hyp": result.text,
            "ms": elapsed,
            "audio_s": Double(samples.count) / 16_000.0,
            "words": result.words.count,
        ])
    }
    let times = items.compactMap { $0["ms"] as? Double }.sorted()
    let medianMs = median(times)
    let p95Index = times.isEmpty ? 0 : min(times.count - 1, Int(0.95 * Double(times.count)))
    let p95Ms = times.isEmpty ? 0 : times[p95Index]
    let output: [String: Any] = [
        "load_ms": loadMs,
        "first_request_ms": 0,
        "peak_rss_mb": peakRSSMB(),
        "footprint_mb": footprintMB(),
        "disk_mb": Double(ParakeetSpeechTranscriber.assetDiskSizeBytes(in: directory)) / 1_000_000.0,
        "median_ms": medianMs,
        "p95_ms": p95Ms,
        "count": items.count,
        "items": items,
    ]
    if let outPath {
        try writeJSON(output, to: outPath)
    }
    var summary = output
    summary.removeValue(forKey: "items")
    try printJSON(summary)
}

func normalizedKey(_ text: String) -> String {
    let folded = text.folding(
        options: [.diacriticInsensitive, .caseInsensitive],
        locale: Locale(identifier: "en_US_POSIX"))
    return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
}

func runAccuracy(kokoro: String, parakeet: String, textsPath: String) async throws {
    let texts = try loadTexts(textsPath)
    let synth = KokoroSpeechSynthesizer(
        assetsDirectory: URL(fileURLWithPath: kokoro, isDirectory: true))
    let transcriber = ParakeetSpeechTranscriber(
        assetsDirectory: URL(fileURLWithPath: parakeet, isDirectory: true))
    try await synth.prepare()
    try await transcriber.prepare()
    var startErrors: [Double] = []
    var endErrors: [Double] = []
    var matched = 0
    var ttsTotal = 0
    var asrTotal = 0
    for key in texts.keys.sorted() {
        guard let entry = texts[key], entry.lang != "de" else { continue }
        let chunks = try await collect(synth.synthesize(SynthesisRequest(text: entry.text)))
        let ttsWords = chunks.flatMap(\.words)
        let samples24 = chunks.flatMap(\.samples)
        let samples16 = resampleTo16k(samples24)
        let asr = try await transcriber.transcribe(TranscriptionRequest(samples: samples16))
        ttsTotal += ttsWords.count
        asrTotal += asr.words.count
        var j = 0
        for word in ttsWords {
            let keyWord = normalizedKey(word.text)
            guard !keyWord.isEmpty else { continue }
            var cursor = j
            var found: SpeechWord?
            while cursor < asr.words.count {
                if normalizedKey(asr.words[cursor].text) == keyWord {
                    found = asr.words[cursor]
                    j = cursor + 1
                    break
                }
                cursor += 1
            }
            if let found {
                matched += 1
                startErrors.append(abs(word.startTime - found.startTime) * 1000)
                endErrors.append(abs(word.endTime - found.endTime) * 1000)
            }
        }
    }
    let output: [String: Any] = [
        "matched_words": matched,
        "tts_words": ttsTotal,
        "asr_words": asrTotal,
        "start_mae_ms": startErrors.isEmpty ? 0 : startErrors.reduce(0, +) / Double(startErrors.count),
        "start_median_ms": median(startErrors),
        "end_mae_ms": endErrors.isEmpty ? 0 : endErrors.reduce(0, +) / Double(endErrors.count),
        "end_median_ms": median(endErrors),
    ]
    try printJSON(output)
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("usage: bench kokoro|parakeet|accuracy ...\n", stderr)
    exit(2)
}
switch args[1] {
case "kokoro":
    guard args.count >= 5 else { exit(2) }
    let folded = args[4] == "1" || args[4].lowercased() == "true"
    let runs = args.count >= 6 ? (Int(args[5]) ?? 9) : 9
    try await runKokoro(models: args[2], textsPath: args[3], folded: folded, runs: runs)
case "parakeet":
    guard args.count >= 5 else { exit(2) }
    let out = args.count >= 6 ? args[5] : nil
    try await runParakeet(models: args[2], folder: args[3], clipsPath: args[4], outPath: out)
case "accuracy":
    guard args.count >= 5 else { exit(2) }
    try await runAccuracy(kokoro: args[2], parakeet: args[3], textsPath: args[4])
default:
    fputs("unknown command\n", stderr)
    exit(2)
}
