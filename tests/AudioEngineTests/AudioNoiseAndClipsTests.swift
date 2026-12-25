import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Speech audio gate and real engines")
struct AudioNoiseAndClipsTests {
    @Test("Speech gate refuses only digital silence and recordings under 0.3 seconds")
    func gateRules() {
        let gate = SpeechAudioGate.self
        #expect(!gate.shouldTranscribe(samples: []))
        #expect(!gate.shouldTranscribe(samples: [Float](repeating: 0, count: 4_800)))
        #expect(!gate.shouldTranscribe(samples: [Float](repeating: 0, count: 10_000), sampleRate: 0))
        let short = AudioTestSupport.tone(sampleRate: 16_000, frameCount: 4_799, amplitude: 0.2)
        #expect(!gate.shouldTranscribe(samples: short))
        let exactDuration = AudioTestSupport.tone(sampleRate: 16_000, frameCount: 4_800, amplitude: 0.000001)
        #expect(gate.shouldTranscribe(samples: exactDuration))
        var singleTiny = [Float](repeating: 0, count: 4_800)
        singleTiny[1_234] = 1e-9
        #expect(gate.shouldTranscribe(samples: singleTiny))
        var negativeTiny = [Float](repeating: 0, count: 4_800)
        negativeTiny[10] = -1e-9
        #expect(gate.shouldTranscribe(samples: negativeTiny))
        let quietAfterSilence = [Float](repeating: 0, count: 50 * 16_000)
            + AudioTestSupport.tone(sampleRate: 16_000, frameCount: 16_000, frequency: 440, amplitude: 0.008)
        #expect(gate.shouldTranscribe(samples: quietAfterSilence))
        let noise = AudioTestSupport.whiteNoise(duration: 3, decibels: -60, seed: 1)
        #expect(gate.shouldTranscribe(samples: noise))
        let shortAt48k = AudioTestSupport.tone(
            sampleRate: 48_000, frameCount: 4_800, amplitude: 0.1)
        #expect(!gate.shouldTranscribe(samples: shortAt48k, sampleRate: 48_000))
        let exactAt48k = AudioTestSupport.tone(
            sampleRate: 48_000, frameCount: 14_400, amplitude: 0.1)
        #expect(gate.shouldTranscribe(samples: exactAt48k, sampleRate: 48_000))
    }

    @Test(
        "All 90 bake-off English clips reach the engine and return text",
        .enabled(
            if: AudioTestSupport.parakeetAvailable && AudioTestSupport.clipsAvailable,
            "AMAPOANI_SPEECH_MODELS and AMAPOANI_BAKEOFF must point to Parakeet and clips")
    )
    func allEnglishClipsReachEngine() async throws {
        let clips = try AudioTestSupport.englishClips()
        try #require(clips.count == 90)
        let directory = try #require(AudioTestSupport.parakeetDirectory())
        let transcriber = ParakeetSpeechTranscriber(assetsDirectory: directory)
        try await transcriber.prepare()
        var reached = 0
        var returnedText = 0
        var failures: [String] = []
        var levels: [Double] = []
        for clip in clips {
            let samples = try AudioTestSupport.audio16k(from: clip.url)
            levels.append(AudioTestSupport.rootMeanSquareDecibels(samples))
            guard SpeechAudioGate.shouldTranscribe(samples: samples) else {
                failures.append("gate rejected \(clip.url.lastPathComponent)")
                continue
            }
            reached += 1
            let result = try await transcriber.transcribe(
                TranscriptionRequest(samples: samples, sampleRate: 16_000, language: .english))
            let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || result.words.isEmpty {
                failures.append("empty result for \(clip.url.lastPathComponent)")
            } else {
                returnedText += 1
            }
        }
        levels.sort()
        let minimum = levels.first ?? 0
        let median = levels.isEmpty ? 0 : levels[levels.count / 2]
        print(
            "METRIC clips_total=\(clips.count) clips_reached_engine=\(reached) clips_with_text=\(returnedText) min_rms_dbfs=\(String(format: "%.1f", minimum)) median_rms_dbfs=\(String(format: "%.1f", median))"
        )
        #expect(reached == 90)
        #expect(returnedText == 90)
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test(
        "Silence, white noise and shaped noise insert no text",
        .enabled(if: AudioTestSupport.parakeetAvailable, "AMAPOANI_SPEECH_MODELS does not point to Parakeet")
    )
    func noiseInsertsNoText() async throws {
        let directory = try #require(AudioTestSupport.parakeetDirectory())
        let transcriber = ParakeetSpeechTranscriber(assetsDirectory: directory)
        try await transcriber.prepare()
        let silence = [Float](repeating: 0, count: 32_000)
        #expect(!SpeechAudioGate.shouldTranscribe(samples: silence))
        let silentResult = try await transcriber.transcribe(
            TranscriptionRequest(samples: silence, sampleRate: 16_000))
        #expect(silentResult.text.isEmpty)
        #expect(silentResult.words.isEmpty)
        var cases: [(String, [Float])] = [
            ("white_-60", AudioTestSupport.whiteNoise(duration: 3, decibels: -60, seed: 101)),
            ("white_-45", AudioTestSupport.whiteNoise(duration: 3, decibels: -45, seed: 102)),
            ("white_-30", AudioTestSupport.whiteNoise(duration: 3, decibels: -30, seed: 103)),
        ]
        cases.append(contentsOf: AudioTestSupport.shapedNoiseCases())
        var failures: [String] = []
        for (name, samples) in cases {
            #expect(SpeechAudioGate.shouldTranscribe(samples: samples))
            let result = try await transcriber.transcribe(
                TranscriptionRequest(samples: samples, sampleRate: 16_000))
            let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            print(
                "NOISE name=\(name) duration_s=\(String(format: "%.1f", Double(samples.count) / 16_000)) rms_dbfs=\(String(format: "%.1f", AudioTestSupport.rootMeanSquareDecibels(samples))) peak_dbfs=\(String(format: "%.1f", AudioTestSupport.peakDecibels(samples))) words=\(result.words.count) text=\(trimmed.debugDescription)"
            )
            if !trimmed.isEmpty || !result.words.isEmpty {
                failures.append("\(name): \(trimmed)")
            }
        }
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test(
        "Five real room recordings insert no text",
        .enabled(
            if: AudioTestSupport.parakeetAvailable && AudioTestSupport.roomRecordingsAvailable,
            "AMAPOANI_SPEECH_MODELS and AMAPOANI_ROOM_RECORDINGS are required")
    )
    func roomRecordingsInsertNoText() async throws {
        let folder = try #require(AudioTestSupport.roomRecordingsDirectory())
        let keys: Set<String> = ["caf", "aif", "aiff", "m4a", "mp3", "wav"]
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil
        ).filter { keys.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        try #require(urls.count == 5, "Place exactly five recordings in \(folder.path)")
        let directory = try #require(AudioTestSupport.parakeetDirectory())
        let transcriber = ParakeetSpeechTranscriber(assetsDirectory: directory)
        try await transcriber.prepare()
        var failures: [String] = []
        for url in urls {
            let samples = try AudioTestSupport.audio16k(from: url)
            let duration = Double(samples.count) / 16_000
            let accepted = SpeechAudioGate.shouldTranscribe(samples: samples)
            if !accepted {
                print(
                    "ROOM file=\(url.lastPathComponent) duration_s=\(String(format: "%.1f", duration)) skipped=gate rms_dbfs=\(String(format: "%.1f", AudioTestSupport.rootMeanSquareDecibels(samples)))"
                )
                continue
            }
            let result = try await transcriber.transcribe(
                TranscriptionRequest(samples: samples, sampleRate: 16_000))
            let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            print(
                "ROOM file=\(url.lastPathComponent) duration_s=\(String(format: "%.1f", duration)) rms_dbfs=\(String(format: "%.1f", AudioTestSupport.rootMeanSquareDecibels(samples))) peak_dbfs=\(String(format: "%.1f", AudioTestSupport.peakDecibels(samples))) words=\(result.words.count) text=\(trimmed.debugDescription)"
            )
            if !trimmed.isEmpty || !result.words.isEmpty {
                failures.append("\(url.lastPathComponent): \(trimmed)")
            }
        }
        #expect(failures.isEmpty, "\(failures)")
    }
}

extension AudioTestSupport {
    static func roomRecordingsDirectory() -> URL? {
        guard let value = ProcessInfo.processInfo.environment["AMAPOANI_ROOM_RECORDINGS"],
              !value.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: value, isDirectory: true)
    }

    static var roomRecordingsAvailable: Bool {
        guard let folder = roomRecordingsDirectory() else { return false }
        return FileManager.default.fileExists(atPath: folder.path)
    }
}
