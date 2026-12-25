import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Moved model folder")
struct MovedModelFolderTests {
    static let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"

    static func entry(
        _ remote: String, _ local: String, _ text: String, _ revision: String, lfs: Bool = false
    ) -> (ModelFile, Data) {
        let data = Data(text.utf8)
        let file = ModelFile(
            remotePath: remote, localPath: anchor + local, revision: revision,
            size: Int64(data.count), hashKind: .sha256, hashValue: sha256Hex(data),
            gitObjectID: "oid-\(text)", lfsObjectID: lfs ? sha256Hex(data) : nil)
        return (file, data)
    }

    static func entries() -> [(ModelFile, Data)] {
        [
            entry("ANE-v3/manifest.json", "/manifest.json", "{}", ModelCatalog.kokoroV3Revision),
            entry(
                "ANE/KokoroAlbert.mlpackage/Manifest.json", "/base/KokoroAlbert.mlpackage/Manifest.json",
                "package", ModelCatalog.kokoroBaseRevision),
            entry(
                "ANE/KokoroAlbert.mlpackage/Data/com.apple.CoreML/model.mlmodel",
                "/base/KokoroAlbert.mlpackage/Data/com.apple.CoreML/model.mlmodel",
                "model", ModelCatalog.kokoroBaseRevision, lfs: true),
            entry(
                "ANE/KokoroVocoder_v2.mlmodelc/model.mil", "/base/KokoroVocoder_v2.mlmodelc/model.mil",
                "vocoder", ModelCatalog.kokoroVocoderRevision),
            entry(
                "ANE/KokoroVocoder_v2.mlmodelc/coremldata.bin",
                "/base/KokoroVocoder_v2.mlmodelc/coremldata.bin",
                "core", ModelCatalog.kokoroVocoderRevision, lfs: true),
        ]
    }

    static func environment(compilations: MutableBox<Int>) -> ModelLibraryEnvironment {
        ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            compileModel: ModelLibraryCompilationTests.fakeCompiler(calls: compilations))
    }

    static func reorderKeys(at url: URL) throws {
        let objects = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        let rows = try objects.map { object -> String in
            let fields = try object.keys.sorted(by: >).map { key -> String in
                let value = try JSONSerialization.data(
                    withJSONObject: object[key]!, options: [.fragmentsAllowed])
                return "\"\(key)\" : \(String(decoding: value, as: UTF8.self))"
            }
            return "  {\n    " + fields.joined(separator: ",\n    ") + "\n  }"
        }
        try Data(("[\n" + rows.joined(separator: ",\n") + "\n]\n").utf8).write(to: url)
    }

    func moveAndRecognise(rewritingIndexes rewrite: Bool) async throws {
        let original = try makeTempDirectory("moved-original")
        let source = try makeTempDirectory("moved-source")
        let parent = try makeTempDirectory("moved-destination")
        defer {
            for url in [original, source, parent] { try? FileManager.default.removeItem(at: url) }
        }
        let entries = Self.entries()
        for (file, data) in entries {
            try writeFile(data, to: source.appendingPathComponent(file.localPath))
        }
        let set = ModelAssetSet(
            capability: .reading, repository: "Test/kokoro", files: entries.map(\.0))
        let compilations = MutableBox(0)
        let first = makeLibrary(
            root: original, catalogs: [.reading: set], searchLocations: [source],
            environment: Self.environment(compilations: compilations))
        #expect(try await first.prepare(.reading) { _, _ in } == .ready)
        let compiledBefore = compilations.get()

        let moved = parent.appendingPathComponent("Local Speech Models", isDirectory: true)
        try FileManager.default.moveItem(at: original, to: moved)
        try FileManager.default.removeItem(at: source)
        let server = try TestHTTPServer { _ in .status(500, "no downloads") }
        defer { server.stop() }
        let second = makeLibrary(
            root: moved, catalogs: [.reading: set], baseURL: server.baseURL,
            environment: Self.environment(compilations: compilations))
        if rewrite {
            let directory = second.assetDirectory(for: .reading)
            for name in ["base-index-v3.json", "vocoder-v2-index-v3.json"] {
                let url = directory.appendingPathComponent(Self.anchor + "/" + name)
                let before = try Data(contentsOf: url)
                try Self.reorderKeys(at: url)
                #expect(try Data(contentsOf: url) != before)
            }
        }
        #expect(await second.refresh(.reading) == .ready)
        #expect(try await second.prepare(.reading) { _, _ in } == .ready)
        #expect(server.requests().isEmpty)
        #expect(compilations.get() == compiledBefore)
    }

    @Test func completeFolderMovedElsewhereIsRecognisedWithoutDownload() async throws {
        try await moveAndRecognise(rewritingIndexes: false)
    }

    @Test func movedFolderIsRecognisedAfterBothIndexFilesAreRewritten() async throws {
        try await moveAndRecognise(rewritingIndexes: true)
    }
}
