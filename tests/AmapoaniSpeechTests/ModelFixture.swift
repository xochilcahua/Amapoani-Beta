import Foundation
@testable import AmapoaniSpeech

enum ModelFixture {
    static var environmentRoot: URL? {
        guard let value = ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"], !value.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: value, isDirectory: true)
    }

    static var kokoroAvailable: Bool {
        kokoroDirectory != nil
    }

    static var parakeetAvailable: Bool {
        parakeetDirectory != nil
    }

    static var kokoroDirectory: URL? {
        guard let root = environmentRoot else { return nil }
        let fm = FileManager.default
        let candidates = [
            root,
            root.appendingPathComponent("Models", isDirectory: true),
            root.appendingPathComponent("home/.cache/fluidaudio/Models", isDirectory: true),
        ]
        for candidate in candidates {
            if fm.fileExists(
                atPath: candidate.appendingPathComponent("kokoro-82m-coreml/ANE-v3").path)
            {
                return candidate
            }
        }
        return nil
    }

    static var parakeetDirectory: URL? {
        guard let root = environmentRoot else { return nil }
        let fm = FileManager.default
        let candidates = [
            root,
            root.appendingPathComponent("parakeet-ultra", isDirectory: true),
            root.appendingPathComponent("models/parakeet-ultra", isDirectory: true),
        ]
        for candidate in candidates {
            if fm.fileExists(atPath: candidate.appendingPathComponent("Encoder.mlmodelc").path) {
                return candidate
            }
        }
        return nil
    }

    static func temporaryDirectory(prefix: String = "amapoani-speech") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func collect(
        _ stream: AsyncThrowingStream<SpeechAudioChunk, Error>
    ) async throws -> [SpeechAudioChunk] {
        var chunks: [SpeechAudioChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }
        return chunks
    }

}
