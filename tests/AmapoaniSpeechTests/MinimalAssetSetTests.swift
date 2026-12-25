import Foundation
import Testing
@testable import AmapoaniSpeech

struct AssetManifestFixture: Decodable {
    struct FileEntry: Decodable {
        let path: String
        let size: Int64
        let sha256: String
    }

    let assetSet: String
    let totalBytes: Int64
    let fileCount: Int
    let files: [FileEntry]
}

@Suite("Minimal asset sets")
struct MinimalAssetSetTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static func manifest(_ name: String) throws -> AssetManifestFixture {
        let url = root.appendingPathComponent("evidence/T1-3/\(name)")
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(AssetManifestFixture.self, from: data)
    }

    @Test("Base Kokoro assets are the default")
    func baseIsDefault() {
        #expect(
            KokoroSpeechSynthesizer.requiredAssetPaths()
                == KokoroSpeechSynthesizer.requiredAssetPaths(foldedGenerator: false))
    }

    static func entries(foldedGenerator: Bool, macOSMajorVersion: Int) -> [String] {
        KokoroAssets.requiredEntries(
            languages: [.english, .spanish],
            voices: ["af_heart"],
            foldedGenerator: foldedGenerator,
            macOSMajorVersion: macOSMajorVersion)
    }

    @Test("Asking for the folded generator changes nothing before macOS 27", arguments: [15, 26])
    func foldedGeneratorIsIgnoredBeforeMacOS27(version: Int) {
        let base = Self.entries(foldedGenerator: false, macOSMajorVersion: version)
        #expect(base == Self.entries(foldedGenerator: true, macOSMajorVersion: version))
        #expect(base.contains { $0.hasSuffix("/fast/KokoroSourceGenerator.mlmodelc") })
        #expect(!base.contains { $0.contains("/fold/") })
    }

    @Test("The folded generator is added only when asked for from macOS 27", arguments: [27, 28])
    func foldedGeneratorIsOptInFromMacOS27(version: Int) {
        let base = Self.entries(foldedGenerator: false, macOSMajorVersion: version)
        let folded = Self.entries(foldedGenerator: true, macOSMajorVersion: version)
        #expect(base != folded)
        #expect(!base.contains { $0.contains("/fold/") })
        #expect(folded.contains { $0.contains("/fold/") })
        #expect(!base.contains { $0.hasSuffix("/fast/KokoroSourceGenerator.mlmodelc") })
        #expect(!folded.contains { $0.hasSuffix("/fast/KokoroSourceGenerator.mlmodelc") })
    }

    @Test("Manifests list only compiled models and loose files with sizes and hashes")
    func manifestShape() throws {
        for (name, expectedSet) in [
            ("kokoro-base-files.json", "kokoro-base"),
            ("parakeet-ultra-files.json", "parakeet-ultra"),
        ] {
            let manifest = try Self.manifest(name)
            #expect(manifest.assetSet == expectedSet)
            #expect(manifest.fileCount == manifest.files.count)
            #expect(!manifest.files.isEmpty)
            #expect(manifest.files.reduce(Int64(0)) { $0 + $1.size } == manifest.totalBytes)
            for file in manifest.files {
                #expect(file.size > 0)
                #expect(file.sha256.count == 64)
                #expect(file.sha256.allSatisfy { $0.isHexDigit })
                #expect(!file.path.contains(".mlpackage"))
                #expect(!file.path.hasPrefix("/"))
            }
            #expect(Set(manifest.files.map(\.path)).count == manifest.files.count)
        }
        let kokoro = try Self.manifest("kokoro-base-files.json")
        #expect(kokoro.files.contains { $0.path.contains("/base/KokoroAlbert.mlmodelc/") })
        #expect(kokoro.files.contains { $0.path.contains("/decoder/") } == false)
        #expect(kokoro.files.contains { $0.path.contains("/fold/") } == false)
        let parakeet = try Self.manifest("parakeet-ultra-files.json")
        #expect(parakeet.files.contains { $0.path == "parakeet_vocab.json" })
        #expect(parakeet.files.contains { $0.path.contains("Encoder.mlmodelc/") })
    }

    @Test(
        "Engines load and run from folders holding only the manifest files",
        .enabled(if: ModelFixture.kokoroAvailable && ModelFixture.parakeetAvailable, "AMAPOANI_SPEECH_MODELS is not set")
    )
    func manifestOnlyFolders() async throws {
        let kokoroSource = try #require(ModelFixture.kokoroDirectory)
        let parakeetSource = try #require(ModelFixture.parakeetDirectory)
        let kokoroManifest = try Self.manifest("kokoro-base-files.json")
        let parakeetManifest = try Self.manifest("parakeet-ultra-files.json")
        let temp = try ModelFixture.temporaryDirectory(prefix: "amapoani-minimal-assets")
        defer { try? FileManager.default.removeItem(at: temp) }
        let kokoroFolder = temp.appendingPathComponent("kokoro", isDirectory: true)
        let parakeetFolder = temp.appendingPathComponent("parakeet", isDirectory: true)
        try Self.materialize(kokoroManifest, from: kokoroSource, to: kokoroFolder)
        try Self.materialize(parakeetManifest, from: parakeetSource, to: parakeetFolder)
        #expect(try Self.relativeFiles(in: kokoroFolder) == Set(kokoroManifest.files.map(\.path)))
        #expect(try Self.relativeFiles(in: parakeetFolder) == Set(parakeetManifest.files.map(\.path)))

        let synthesizer = KokoroSpeechSynthesizer(assetsDirectory: kokoroFolder)
        try await synthesizer.prepare()
        let chunks = try await ModelFixture.collect(
            synthesizer.synthesize(
                SynthesisRequest(text: "The budget is $2,450, about 12% more than last year.")))
        #expect(!chunks.isEmpty)
        #expect(chunks.flatMap(\.words).contains { $0.range.substring(in: "The budget is $2,450, about 12% more than last year.") == "$2,450" })

        let transcriber = ParakeetSpeechTranscriber(assetsDirectory: parakeetFolder)
        try await transcriber.prepare()
        let probe = try await SpeechEngineTests.speechSamples()
        let result = try await transcriber.transcribe(TranscriptionRequest(samples: probe.samples))
        #expect(!result.text.isEmpty)
        #expect(!result.words.isEmpty)
    }

    static func materialize(
        _ manifest: AssetManifestFixture,
        from source: URL,
        to destination: URL
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for file in manifest.files {
            let src = source.appendingPathComponent(file.path)
            let dst = destination.appendingPathComponent(file.path)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: dst)
        }
    }

    static func relativeFiles(in folder: URL) throws -> Set<String> {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        var result = Set<String>()
        let prefix = folder.standardizedFileURL.path + "/"
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true {
                let path = url.standardizedFileURL.path
                if path.hasPrefix(prefix) {
                    result.insert(String(path.dropFirst(prefix.count)))
                }
            }
        }
        return result
    }
}
