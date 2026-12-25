import AVFoundation
import Foundation
import Testing
import AmapoaniCore
@testable import AmapoaniFeatures
import AmapoaniSpeech


private struct NoiseCase {
    let name: String
    let samples: [Float]
}

private func noiseRandom(_ seed: inout UInt64) -> Double {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return (Double((seed >> 33) & 0x7fffffff) + 1) / Double(0x7fffffff)
}

private func gaussian(_ count: Int, seed: UInt64) -> [Float] {
    var state = seed
    var values = [Float](repeating: 0, count: count)
    for index in stride(from: 0, to: count, by: 2) {
        let first = noiseRandom(&state)
        let second = noiseRandom(&state)
        let magnitude = (-2 * log(first)).squareRoot()
        values[index] = Float(magnitude * cos(2 * Double.pi * second))
        if index + 1 < count {
            values[index + 1] = Float(magnitude * sin(2 * Double.pi * second))
        }
    }
    return values
}

private func scaledToRMS(_ values: [Float], decibels: Double) -> [Float] {
    var sum = 0.0
    for value in values { sum += Double(value) * Double(value) }
    let current = (sum / Double(max(values.count, 1))).squareRoot()
    guard current > 0 else { return values }
    let target = pow(10.0, decibels / 20.0)
    return values.map { Float(Double($0) * target / current) }
}

private func lowPassed(_ values: [Float]) -> [Float] {
    var output = [Float](repeating: 0, count: values.count)
    var state: Float = 0
    for index in values.indices {
        state += 0.05 * (values[index] - state)
        output[index] = state
    }
    return output
}

private func integrated(_ values: [Float]) -> [Float] {
    var total: Float = 0
    return values.map { value in
        total += value
        return total / 10
    }
}

private func profiles(frameCount: Int) -> [(String, [Float])] {
    let white = gaussian(frameCount, seed: 0xABCDEF)
    let second = gaussian(frameCount, seed: 0x123456)
    var hum = [Float](repeating: 0, count: frameCount)
    for index in 0..<frameCount {
        hum[index] = Float(sin(2 * Double.pi * 60 * Double(index) / 16_000))
    }
    var clicks = [Float](repeating: 0, count: frameCount)
    for index in stride(from: 0, to: frameCount, by: 8_000) {
        for offset in 0..<min(64, frameCount - index) {
            clicks[index + offset] = offset % 2 == 0 ? 0.8 : -0.8
        }
    }
    var sweep = [Float](repeating: 0, count: frameCount)
    for index in 0..<frameCount {
        let frequency = 200 + 1_000 * Double(index) / Double(max(frameCount, 1))
        sweep[index] = Float(sin(2 * Double.pi * frequency * Double(index) / 16_000))
    }
    return [
        ("white-80", scaledToRMS(white, decibels: -80)),
        ("white-70", scaledToRMS(white, decibels: -70)),
        ("white-60", scaledToRMS(white, decibels: -60)),
        ("white-50", scaledToRMS(white, decibels: -50)),
        ("white-40", scaledToRMS(second, decibels: -40)),
        ("pink-40", scaledToRMS(lowPassed(second), decibels: -40)),
        ("hum-40", scaledToRMS(hum, decibels: -40)),
        ("fan-35", scaledToRMS(lowPassed(white), decibels: -35)),
        ("clicks-40", scaledToRMS(clicks, decibels: -40)),
        ("brown-45", scaledToRMS(integrated(gaussian(frameCount, seed: 0x777)), decibels: -45)),
        ("white-30", scaledToRMS(second, decibels: -30)),
        ("sweep-50", scaledToRMS(sweep, decibels: -50)),
    ]
}

@MainActor
@Test(
    "Noise-only recordings invent text in at most ten of 144 cases with the gain on",
    .enabled(
        if: ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"] != nil,
        "AMAPOANI_SPEECH_MODELS is not set")
)
func noiseOnlyInventsTextInAtMostTenOfOneHundredFortyFourCases() async throws {
    let models = URL(
        fileURLWithPath: try #require(ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"]),
        isDirectory: true)
    let engine = ParakeetSpeechTranscriber(assetsDirectory: models)
    try await engine.prepare()
    let durations: [Double] = [0.3, 0.5, 0.8, 1, 2, 3, 5, 8, 10, 15, 20, 30]
    var cases: [NoiseCase] = []
    for duration in durations {
        let frameCount = Int(duration * 16_000)
        for (name, samples) in profiles(frameCount: frameCount) {
            cases.append(NoiseCase(name: "\(name)-\(duration)s", samples: samples))
        }
    }
    #expect(cases.count == 144)
    var rawTexts: [String] = []
    var gainedTexts: [String] = []
    var gainedOnly: [String] = []
    for noiseCase in cases {
        let prepared = QuietAudioGain.prepare(noiseCase.samples)
        let raw = try await engine.transcribe(
            TranscriptionRequest(samples: noiseCase.samples, sampleRate: 16_000))
        let gained = try await engine.transcribe(
            TranscriptionRequest(samples: prepared, sampleRate: 16_000))
        let rawText = raw.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let gainedText = gained.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawText.isEmpty { rawTexts.append("\(noiseCase.name): \(rawText)") }
        if !gainedText.isEmpty {
            gainedTexts.append("\(noiseCase.name): \(gainedText)")
            if rawText.isEmpty { gainedOnly.append("\(noiseCase.name): \(gainedText)") }
        }
    }
    print("METRIC NOISE cases=\(cases.count) raw_with_text=\(rawTexts.count) gained_with_text=\(gainedTexts.count) gained_only=\(gainedOnly.count)")
    for item in rawTexts { print("METRIC NOISE raw \(item)") }
    for item in gainedTexts { print("METRIC NOISE gained \(item)") }
    #expect(gainedTexts.count <= 10, "\(gainedTexts)")
}
