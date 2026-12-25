import AVFoundation
import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Voice samples and catalog models", .serialized)
struct VoiceSampleTests {
    struct Voice {
        let name: String
        let language: SpeechLanguage
        let sentence: String
    }

    static let voices: [Voice] = [
        Voice(
            name: "af_heart", language: .english,
            sentence: "When the last ferry pulls away, the harbor goes quiet. Did they leave the light on?"),
        Voice(
            name: "af_bella", language: .english,
            sentence: "When the last ferry pulls away, the harbor goes quiet. Did they leave the light on?"),
        Voice(
            name: "am_michael", language: .english,
            sentence: "When the last ferry pulls away, the harbor goes quiet. Did they leave the light on?"),
        Voice(
            name: "bf_emma", language: .english,
            sentence: "When the last ferry pulls away, the harbor goes quiet. Did they leave the light on?"),
        Voice(
            name: "ef_dora", language: .spanish,
            sentence: "Cuando zarpa el último barco, el puerto se queda en silencio. ¿Alguien dejó la luz encendida?"),
        Voice(
            name: "em_alex", language: .spanish,
            sentence: "Cuando zarpa el último barco, el puerto se queda en silencio. ¿Alguien dejó la luz encendida?"),
    ]

    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static var modelSourceRoot: URL? {
        guard let value = ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"], !value.isEmpty else {
            return nil
        }
        let root = URL(fileURLWithPath: value, isDirectory: true)
        let candidates = [
            root,
            root.appendingPathComponent("home/.cache/fluidaudio/Models", isDirectory: true),
            root.appendingPathComponent("Models", isDirectory: true),
        ]
        let fm = FileManager.default
        for candidate in candidates {
            if fm.fileExists(atPath: candidate.appendingPathComponent("kokoro-82m-coreml/ANE-v3").path) {
                return candidate
            }
        }
        return nil
    }

    static var sampleOutputDirectory: URL? {
        guard let value = ProcessInfo.processInfo.environment["AMAPOANI_VOICE_SAMPLE_OUTPUT"],
            !value.isEmpty
        else { return nil }
        return URL(fileURLWithPath: value, isDirectory: true)
    }

    static func synthesize(
        voice: Voice,
        assetsDirectory: URL
    ) async throws -> [Float] {
        let engine = KokoroSpeechSynthesizer(assetsDirectory: assetsDirectory)
        try await engine.prepare()
        let request = SynthesisRequest(
            text: voice.sentence, voice: voice.name, language: voice.language)
        var samples: [Float] = []
        for try await chunk in engine.synthesize(request) {
            samples.append(contentsOf: chunk.samples)
        }
        return samples
    }

    static func writeWAV(samples: [Float], to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(
            pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { pointer in
            buffer.floatChannelData![0].update(from: pointer.baseAddress!, count: samples.count)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
    }

    @Test("Bundled voice samples exist as compressed m4a files and decode")
    func bundledVoiceSamples() throws {
        let directory = Self.repositoryRoot
            .appendingPathComponent("Sources/AmapoaniUI/Resources/VoiceSamples", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(!files.contains { $0.hasSuffix(".wav") })
        for voice in Self.voices {
            let url = directory.appendingPathComponent("\(voice.name).m4a")
            #expect(FileManager.default.fileExists(atPath: url.path))
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            #expect((values.fileSize ?? 0) > 1000)
            #expect((values.fileSize ?? 0) < 200_000)
            let file = try AVAudioFile(forReading: url)
            #expect(file.processingFormat.sampleRate == 24_000)
            #expect(file.processingFormat.channelCount == 1)
            #expect(file.length > 24_000)
            #expect(file.length <= 24_000 * 30)
        }
    }

    @Test(
        "Voice conversion matches the existing FluidAudio voice packs byte for byte",
        .enabled(if: VoiceSampleTests.modelSourceRoot != nil, "AMAPOANI_SPEECH_MODELS is not set")
    )
    func voiceConversionRoundTrip() throws {
        let source = try #require(Self.modelSourceRoot)
        let voicesDirectory = source.appendingPathComponent(
            "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en/voices")
        for voice in Self.voices {
            let bin = try Data(contentsOf: voicesDirectory.appendingPathComponent("\(voice.name).bin"))
            let rows = try ModelVoiceConverter.rows(fromBinary: bin)
            let json = try JSONEncoder().encode(rows)
            let converted = try ModelVoiceConverter.convert(json: json)
            #expect(converted == bin, "converted voice differs for \(voice.name)")
            #expect(ModelCatalog.voiceBinDigests[voice.name] == sha256Hex(converted))
        }
        let invalid = Data("{\"1\": [1.0]}".utf8)
        do {
            _ = try ModelVoiceConverter.convert(json: invalid)
            Issue.record("invalid voice JSON should throw")
        } catch let error as ModelLibraryError {
            guard case .voiceConversionFailed = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
    }

    @Test(
        "Library downloads published sources, compiles, converts and all six voices speak",
        .enabled(if: VoiceSampleTests.modelSourceRoot != nil, "AMAPOANI_SPEECH_MODELS is not set")
    )
    func libraryFilledFolderSpeaksSixVoices() async throws {
        let source = try #require(Self.modelSourceRoot)
        let root = try makeTempDirectory("library-kokoro-proof")
        defer { try? FileManager.default.removeItem(at: root) }
        let voiceSearch = try makeTempDirectory("library-voice-bins")
        defer { try? FileManager.default.removeItem(at: voiceSearch) }
        let voiceDirectory = source.appendingPathComponent(
            "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en/voices")
        let missingJSONNames = ["af_bella", "am_michael", "bf_emma", "ef_dora", "em_alex"]
        for name in missingJSONNames {
            let from = voiceDirectory.appendingPathComponent("\(name).bin")
            let to = voiceSearch.appendingPathComponent("voices/\(name).bin")
            try writeFile(try Data(contentsOf: from), to: to)
        }
        let catalog = ModelCatalog.reading(macOSMajorVersion: 27)
        let catalogByRequest = Dictionary(
            uniqueKeysWithValues: catalog.files.map { file in
                ("/\(ModelCatalog.kokoroRepository)/resolve/\(file.revision)/\(file.remotePath)", file)
            })
        let servedBytes = MutableBox(Int64(0))
        let servedPaths = MutableBox([String]())
        let server = try TestHTTPServer { request in
            guard let file = catalogByRequest[request.path] else {
                return .status(404, "not in catalog")
            }
            let sourceURL = source.appendingPathComponent(file.localPath)
            guard let data = try? Data(contentsOf: sourceURL) else {
                return .status(404, "source not on this Mac")
            }
            servedBytes.withLock { $0 += Int64(data.count) }
            servedPaths.withLock { $0.append(request.path) }
            return .ok(data)
        }
        defer { server.stop() }
        let configuration = ModelLibraryConfiguration(
            modelRoot: root,
            searchLocations: [voiceSearch],
            baseURL: server.baseURL,
            fluidAudioCaches: [],
            huggingFaceCaches: [])
        let library = ModelLibrary(
            configuration: configuration,
            catalogs: nil,
            environment: ModelLibraryEnvironment(macOSMajorVersion: { 27 }),
            hashCache: ModelHashCache())
        let state = try await library.prepare(.reading) { _, directory in
            try await KokoroSpeechSynthesizer(assetsDirectory: directory).prepare()
        }
        #expect(state == .ready)
        let directory = library.assetDirectory(for: .reading)
        let files = try relativeFiles(in: directory)
        #expect(files.contains { $0.contains(".mlmodelc/") })
        #expect(files.contains { $0.hasSuffix("/en/voices/af_bella.bin") })
        #expect(files.contains { $0.hasSuffix("/en/voices/af_bella.json") } == false)
        #expect(files.contains { $0.hasSuffix("base-index-v3.json") })
        #expect(files.contains { $0.hasSuffix("vocoder-v2-index-v3.json") })
        #expect(!servedPaths.get().contains { $0.hasSuffix(".json") && $0.contains("/voices/") })
        let diskBytes = files.reduce(Int64(0)) { total, relative in
            total + Int64(
                (try? FileManager.default.attributesOfItem(
                    atPath: directory.appendingPathComponent(relative).path)[.size] as? NSNumber)?.int64Value ?? 0)
        }
        for voice in Self.voices {
            let samples = try await Self.synthesize(voice: voice, assetsDirectory: directory)
            #expect(samples.count > 4_800, "voice \(voice.name) produced no audio")
            let peak = samples.map { abs($0) }.max() ?? 0
            #expect(peak > 0.001, "voice \(voice.name) was silent")
        }
        if let output = ProcessInfo.processInfo.environment["AMAPOANI_T23_PROOF_OUTPUT"],
            !output.isEmpty
        {
            let lines = [
                "catalog reading files: \(catalog.files.count)",
                "catalog reading bytes: \(catalog.totalBytes)",
                "catalog dictation files: \(ModelCatalog.dictation.files.count)",
                "catalog dictation bytes: \(ModelCatalog.dictation.totalBytes)",
                "catalog total bytes: \(catalog.totalBytes + ModelCatalog.dictation.totalBytes)",
                "server served bytes: \(servedBytes.get())",
                "server served requests: \(servedPaths.get().count)",
                "disk bytes after prepare: \(diskBytes)",
                "disk files after prepare: \(files.count)",
                "",
            ]
            try Data(lines.joined(separator: "\n").utf8).write(
                to: URL(fileURLWithPath: output), options: .atomic)
        }
    }

    @Test(
        "Generate voice sample wavs for the script",
        .enabled(
            if: VoiceSampleTests.modelSourceRoot != nil && VoiceSampleTests.sampleOutputDirectory != nil,
            "AMAPOANI_SPEECH_MODELS or AMAPOANI_VOICE_SAMPLE_OUTPUT is not set")
    )
    func generateVoiceSamples() async throws {
        let source = try #require(Self.modelSourceRoot)
        let output = try #require(Self.sampleOutputDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for voice in Self.voices {
            let samples = try await Self.synthesize(voice: voice, assetsDirectory: source)
            #expect(samples.count > 4_800)
            try Self.writeWAV(
                samples: samples,
                to: output.appendingPathComponent("\(voice.name).wav"))
        }
    }
}
