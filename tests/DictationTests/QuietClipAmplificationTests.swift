import AVFoundation
import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniFeatures
import AmapoaniSpeech

private struct AmpClip {
    let language: String
    let url: URL
    let text: String
}

private func ampRead16k(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    let frames = Int(buffer.frameLength)
    let channel = buffer.floatChannelData![0]
    return Array(UnsafeBufferPointer(start: channel, count: frames))
}

private func ampWords(_ text: String) -> [String] {
    text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
}

private func ampDistance(_ first: [String], _ second: [String]) -> Int {
    if first.isEmpty { return second.count }
    if second.isEmpty { return first.count }
    var previous = Array(0...second.count)
    for i in 1...first.count {
        var current = [i] + [Int](repeating: 0, count: second.count)
        for j in 1...second.count {
            let cost = first[i - 1] == second[j - 1] ? 0 : 1
            current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
        }
        previous = current
    }
    return previous[second.count]
}

@MainActor
@Test(
    "Quiet bake-off clips are measured with and without amplification per peak group",
    .enabled(
        if: ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"] != nil,
        "AMAPOANI_SPEECH_MODELS is not set")
)
func quietClipAmplificationMeasurement() async throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("work/bakeoff")
    let models = URL(
        fileURLWithPath: try #require(ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"]),
        isDirectory: true)
    let list = try String(contentsOf: root.appendingPathComponent("fleurs/list.tsv"), encoding: .utf8)
    var clips: [AmpClip] = []
    for line in list.split(separator: "\n") {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3, fields[0] == "en" || fields[0] == "es" else { continue }
        let url = fields[1].hasPrefix("/") ? URL(fileURLWithPath: fields[1]) : root.appendingPathComponent(fields[1])
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        clips.append(AmpClip(language: fields[0], url: url, text: fields[2]))
    }
    let engine = ParakeetSpeechTranscriber(assetsDirectory: models)
    try await engine.prepare()
    var groups: [String: (count: Int, words: Int, rawErrors: Int, amplifiedErrors: Int)] = [:]
    var details: [String] = []
    for clip in clips {
        let samples = try ampRead16k(clip.url)
        let peak = samples.map { abs($0) }.max() ?? 0
        guard peak < 0.25, peak > 0 else { continue }
        let group: String
        if peak < 0.005 { group = "below_0.005" } else if peak < 0.02 { group = "0.005_to_0.02" } else { group = "0.02_to_0.25" }
        let gain = min(0.5 / peak, 1_000)
        let amplified = samples.map { $0 * gain }
        let language: AmapoaniSpeech.SpeechLanguage = clip.language == "es" ? .spanish : .english
        let raw = try await engine.transcribe(TranscriptionRequest(samples: samples, sampleRate: 16_000, language: language))
        let loud = try await engine.transcribe(TranscriptionRequest(samples: amplified, sampleRate: 16_000, language: language))
        let reference = ampWords(clip.text)
        let rawErrors = ampDistance(ampWords(raw.text), reference)
        let loudErrors = ampDistance(ampWords(loud.text), reference)
        var entry = groups[group] ?? (0, 0, 0, 0)
        entry.count += 1
        entry.words += reference.count
        entry.rawErrors += rawErrors
        entry.amplifiedErrors += loudErrors
        groups[group] = entry
        details.append(
            "AMP group=\(group) peak=\(String(format: "%.5f", peak)) gain=\(Int(gain)) raw=\(rawErrors)/\(reference.count) loud=\(loudErrors)/\(reference.count) rawText=\(raw.text.debugDescription) loudText=\(loud.text.debugDescription)")
    }
    for line in details {
        print(line)
    }
    for key in groups.keys.sorted() {
        let entry = groups[key]!
        let raw = Double(entry.rawErrors) / Double(max(entry.words, 1))
        let loud = Double(entry.amplifiedErrors) / Double(max(entry.words, 1))
        print(
            "AMP SUMMARY group=\(key) clips=\(entry.count) referenceWords=\(entry.words) rawErrors=\(entry.rawErrors) amplifiedErrors=\(entry.amplifiedErrors) rawWER=\(String(format: "%.4f", raw)) amplifiedWER=\(String(format: "%.4f", loud))")
    }
}

private func ampPeak(_ samples: [Float]) -> Float {
    samples.reduce(0) { max($0, abs($1)) }
}

@MainActor
@Test(
    "Very quiet bake-off clips are measured with and without the foreign-text repair",
    .enabled(
        if: ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"] != nil,
        "AMAPOANI_SPEECH_MODELS is not set")
)
func foreignRepairAtReducedLevels() async throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("work/bakeoff")
    let models = URL(
        fileURLWithPath: try #require(ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"]),
        isDirectory: true)
    let list = try String(contentsOf: root.appendingPathComponent("fleurs/list.tsv"), encoding: .utf8)
    var groups: [String: [AmpClip]] = [:]
    for line in list.split(separator: "\n") {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3, fields[0] == "en" || fields[0] == "es" else { continue }
        let url = fields[1].hasPrefix("/") ? URL(fileURLWithPath: fields[1]) : root.appendingPathComponent(fields[1])
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        groups[fields[0], default: []].append(AmpClip(language: fields[0], url: url, text: fields[2]))
    }
    let engine = ParakeetSpeechTranscriber(assetsDirectory: models)
    try await engine.prepare()
    for language in ["en", "es"] {
        let clips = groups[language] ?? []
        let speechLanguage: AmapoaniSpeech.SpeechLanguage = language == "es" ? .spanish : .english
        for level in [0.2, 0.1, 0.05] {
            var foreignBefore = 0
            var foreignAfter = 0
            var repaired = 0
            var replacedWorse = 0
            var referenceWords = 0
            var errorsBefore = 0
            var errorsAfter = 0
            var foreignClips: [String] = []
            for clip in clips {
                let samples = try ampRead16k(clip.url)
                let scaled = samples.map { $0 * Float(level) }
                guard !scaled.isEmpty else { continue }
                let reference = ampWords(clip.text)
                let first = try await engine.transcribe(
                    TranscriptionRequest(samples: scaled, sampleRate: 16_000, language: speechLanguage))
                var finalText = first.text
                let isForeign = ForeignLanguageGuard.isForeign(first.text)
                if isForeign {
                    foreignBefore += 1
                    foreignClips.append(clip.url.lastPathComponent)
                    let peak = ampPeak(scaled)
                    if peak > 0, peak < 0.5 {
                        let gain = min(0.5 / peak, 1_000)
                        let second = try await engine.transcribe(
                            TranscriptionRequest(
                                samples: scaled.map { $0 * gain },
                                sampleRate: 16_000,
                                language: speechLanguage))
                        let secondText = second.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !secondText.isEmpty, !ForeignLanguageGuard.isForeign(secondText) {
                            finalText = secondText
                            repaired += 1
                        }
                    }
                }
                if ForeignLanguageGuard.isForeign(finalText) { foreignAfter += 1 }
                let before = ampDistance(ampWords(first.text), reference)
                let after = ampDistance(ampWords(finalText), reference)
                referenceWords += reference.count
                errorsBefore += before
                errorsAfter += after
                if finalText != first.text, after > before { replacedWorse += 1 }
            }
            print(
                "METRIC AMP level=\(level) language=\(language) clips=\(clips.count) foreign_before=\(foreignBefore) foreign_after=\(foreignAfter) repaired=\(repaired) replaced_worse=\(replacedWorse) reference_words=\(referenceWords) errors_before=\(errorsBefore) errors_after=\(errorsAfter) wer_before=\(String(format: "%.4f", Double(errorsBefore) / Double(max(referenceWords, 1)))) wer_after=\(String(format: "%.4f", Double(errorsAfter) / Double(max(referenceWords, 1))))")
            if !foreignClips.isEmpty {
                print("METRIC AMP foreign_clips level=\(level) language=\(language) \(foreignClips)")
            }
        }
    }
}

private struct PeakGroupStats {
    var clips = 0
    var referenceWords = 0
    var rawErrors = 0
    var gainErrors = 0
    var rawNoiseErrors = 0
    var gainNoiseErrors = 0
}

private func gaussianNoise(count: Int, rms: Double, seed: UInt64) -> [Float] {
    var state = seed
    func uniform() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return (Double((state >> 33) & 0x7fffffff) + 1) / Double(0x7fffffff)
    }
    var values = [Float](repeating: 0, count: count)
    for index in stride(from: 0, to: count, by: 2) {
        let first = uniform()
        let second = uniform()
        let magnitude = (-2 * log(first)).squareRoot()
        values[index] = Float(magnitude * cos(2 * Double.pi * second))
        if index + 1 < count {
            values[index + 1] = Float(magnitude * sin(2 * Double.pi * second))
        }
    }
    var sum = 0.0
    for value in values { sum += Double(value) * Double(value) }
    let current = (sum / Double(max(count, 1))).squareRoot()
    let scale = current > 0 ? rms / current : 0
    return values.map { Float(Double($0) * scale) }
}

private func peakGroupName(_ peak: Float) -> String? {
    switch peak {
    case ..<0.0005: return "below_0.0005"
    case ..<0.001: return "0.0005_to_0.001"
    case ..<0.002: return "0.001_to_0.002"
    case ..<0.005: return "0.002_to_0.005"
    case ..<0.01: return "0.005_to_0.01"
    case ..<0.05: return "0.01_to_0.05"
    default: return nil
    }
}

@MainActor
@Test(
    "Scaled clips are grouped by absolute peak with raw and gained transcription, with and without room noise",
    .enabled(
        if: ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"] != nil,
        "AMAPOANI_SPEECH_MODELS is not set")
)
func peakGroupGainMeasurement() async throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("work/bakeoff")
    let models = URL(
        fileURLWithPath: try #require(ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"]),
        isDirectory: true)
    let list = try String(contentsOf: root.appendingPathComponent("fleurs/list.tsv"), encoding: .utf8)
    var groups: [String: [AmpClip]] = [:]
    for line in list.split(separator: "\n") {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3, fields[0] == "en" || fields[0] == "es" else { continue }
        let url = fields[1].hasPrefix("/") ? URL(fileURLWithPath: fields[1]) : root.appendingPathComponent(fields[1])
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        groups[fields[0], default: []].append(AmpClip(language: fields[0], url: url, text: fields[2]))
    }
    let engine = ParakeetSpeechTranscriber(assetsDirectory: models)
    try await engine.prepare()
    let noiseRMS = pow(10.0, -65.0 / 20.0)
    var stats: [String: PeakGroupStats] = [:]
    for language in ["en", "es"] {
        let speechLanguage: AmapoaniSpeech.SpeechLanguage = language == "es" ? .spanish : .english
        for clip in groups[language] ?? [] {
            let samples = try ampRead16k(clip.url)
            guard !samples.isEmpty else { continue }
            let reference = ampWords(clip.text)
            for level in [0.2, 0.1, 0.05] {
                let scaled = samples.map { $0 * Float(level) }
                let peak = ampPeak(scaled)
                guard let group = peakGroupName(peak) else { continue }
                let gain = min(0.5 / peak, 1_000)
                let gained = scaled.map { $0 * gain }
                let noisy = zip(scaled, gaussianNoise(count: scaled.count, rms: noiseRMS, seed: 0x5EED &+ UInt64(scaled.count))).map { $0 + $1 }
                let noisyGained = noisy.map { $0 * gain }
                let raw = try await engine.transcribe(
                    TranscriptionRequest(samples: scaled, sampleRate: 16_000, language: speechLanguage))
                let gainedResult = try await engine.transcribe(
                    TranscriptionRequest(samples: gained, sampleRate: 16_000, language: speechLanguage))
                let rawNoise = try await engine.transcribe(
                    TranscriptionRequest(samples: noisy, sampleRate: 16_000, language: speechLanguage))
                let gainNoise = try await engine.transcribe(
                    TranscriptionRequest(samples: noisyGained, sampleRate: 16_000, language: speechLanguage))
                var entry = stats[group] ?? PeakGroupStats()
                entry.clips += 1
                entry.referenceWords += reference.count
                entry.rawErrors += ampDistance(ampWords(raw.text), reference)
                entry.gainErrors += ampDistance(ampWords(gainedResult.text), reference)
                entry.rawNoiseErrors += ampDistance(ampWords(rawNoise.text), reference)
                entry.gainNoiseErrors += ampDistance(ampWords(gainNoise.text), reference)
                stats[group] = entry
            }
        }
    }
    for name in ["below_0.0005", "0.0005_to_0.001", "0.001_to_0.002", "0.002_to_0.005", "0.005_to_0.01", "0.01_to_0.05"] {
        guard let entry = stats[name] else { continue }
        let words = Double(max(entry.referenceWords, 1))
        print(
            "METRIC PEAK group=\(name) clips=\(entry.clips) reference_words=\(entry.referenceWords) raw_wer=\(String(format: "%.4f", Double(entry.rawErrors) / words)) gain_wer=\(String(format: "%.4f", Double(entry.gainErrors) / words)) raw_noise_wer=\(String(format: "%.4f", Double(entry.rawNoiseErrors) / words)) gain_noise_wer=\(String(format: "%.4f", Double(entry.gainNoiseErrors) / words)) raw_errors=\(entry.rawErrors) gain_errors=\(entry.gainErrors) raw_noise_errors=\(entry.rawNoiseErrors) gain_noise_errors=\(entry.gainNoiseErrors)")
    }
}
