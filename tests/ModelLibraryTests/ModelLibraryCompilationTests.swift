import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Model library compilation and generation", .serialized)
struct ModelLibraryCompilationTests {
    struct CompileError: LocalizedError {
        let errorDescription: String?
    }

    static func sourceFiles(
        prefix: String = "models/Test",
        revision: String = "rev-compile"
    ) -> [(path: String, data: Data)] {
        [
            ("\(prefix).mlpackage/Manifest.json", Data("{\"manifest\":true}".utf8)),
            (
                "\(prefix).mlpackage/Data/com.apple.CoreML/model.mlmodel",
                Data(repeating: 0x11, count: 128)
            ),
            (
                "\(prefix).mlpackage/Data/com.apple.CoreML/weights/weight.bin",
                Data(repeating: 0x22, count: 256)
            ),
        ]
    }

    static func sourceSet(
        repository: String = "Test/compile",
        prefix: String = "models/Test",
        revision: String = "rev-compile"
    ) -> ModelAssetSet {
        let files = sourceFiles(prefix: prefix, revision: revision).map { item in
            ModelFile(
                remotePath: item.path,
                localPath: item.path,
                revision: revision,
                size: Int64(item.data.count),
                hashKind: .sha256,
                hashValue: sha256Hex(item.data),
                gitObjectID: "")
        }
        return ModelAssetSet(capability: .reading, repository: repository, files: files)
    }

    static func fakeCompiler(
        calls: MutableBox<Int>,
        failFirst: MutableBox<Bool> = MutableBox(false)
    ) -> @Sendable (URL) async throws -> URL {
        return { package in
            let count = calls.withLock { value -> Int in
                value += 1
                return value
            }
            if failFirst.withLock({ value in
                if value {
                    value = false
                    return true
                }
                return false
            }) {
                throw CompileError(errorDescription: "compile interrupted")
            }
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("compiled-\(UUID().uuidString).mlmodelc", isDirectory: true)
            try writeFile(
                Data("core-\(count)-\(package.lastPathComponent)".utf8),
                to: output.appendingPathComponent("coremldata.bin"))
            try writeFile(
                Data("model-\(count)".utf8), to: output.appendingPathComponent("model.mil"))
            try writeFile(
                Data("weight-\(count)".utf8),
                to: output.appendingPathComponent("weights/weight.bin"))
            return output
        }
    }

    static func makeSourceFolder(_ set: ModelAssetSet) throws -> URL {
        let folder = try makeTempDirectory("compile-source")
        for file in set.files {
            let sourceURL = folder.appendingPathComponent(file.localPath)
            guard let data = dataFor(file, in: set) else { continue }
            try writeFile(data, to: sourceURL)
        }
        return folder
    }

    static func dataFor(_ file: ModelFile, in set: ModelAssetSet) -> Data? {
        let components = file.localPath.components(separatedBy: "/")
        guard let fileName = components.last else { return nil }
        if fileName == "Manifest.json" { return Data("{\"manifest\":true}".utf8) }
        if fileName == "weight.bin" { return Data(repeating: 0x22, count: 256) }
        if fileName == "model.mlmodel" { return Data(repeating: 0x11, count: 128) }
        return nil
    }

    static func writeSourceSet(_ set: ModelAssetSet, to folder: URL) throws {
        for file in set.files {
            if let data = dataFor(file, in: set) {
                try writeFile(data, to: folder.appendingPathComponent(file.localPath))
            }
        }
    }

    @Test("Published sources are compiled once, published, recorded and reusable")
    func compilesAndPublishes() async throws {
        let root = try makeTempDirectory("compile-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("compile-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.sourceSet()
        try Self.writeSourceSet(set, to: source)
        let before = try snapshotFiles(in: source)
        let calls = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            compileModel: Self.fakeCompiler(calls: calls))
        let prepares = MutableBox(0)
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        #expect(
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            } == .ready)
        #expect(calls.get() == 1)
        #expect(prepares.get() == 1)
        #expect(try snapshotFiles(in: source) == before)
        let directory = library.assetDirectory(for: .reading)
        let compiled = directory.appendingPathComponent("models/Test.mlmodelc")
        #expect(
            try String(contentsOf: compiled.appendingPathComponent("coremldata.bin"), encoding: .utf8)
                == "core-1-Test.mlpackage")
        #expect(try relativeFiles(in: directory).contains("models/Test.mlmodelc/model.mil"))
        let receipt = try String(
            contentsOf: directory.appendingPathComponent(".receipt.json"), encoding: .utf8)
        #expect(receipt.contains("models/Test.mlmodelc/coremldata.bin"))
        #expect(receipt.contains("sha256"))
        #expect(
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            } == .ready)
        #expect(calls.get() == 1)
        #expect(prepares.get() == 1)
        try writeFile(
            Data("tampered".utf8), to: compiled.appendingPathComponent("coremldata.bin"))
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        #expect(calls.get() == 2)
        #expect(
            try String(contentsOf: compiled.appendingPathComponent("coremldata.bin"), encoding: .utf8)
                == "core-2-Test.mlpackage")
        for file in set.files {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(file.localPath))
        }
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        #expect(calls.get() == 2)
        #expect(await library.state(for: .reading) == .ready)
    }

    @Test("Failed compilation keeps sources and retries from them")
    func failedCompileRetriesFromSources() async throws {
        let root = try makeTempDirectory("compile-fail-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("compile-fail-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.sourceSet()
        try Self.writeSourceSet(set, to: source)
        let calls = MutableBox(0)
        let failFirst = MutableBox(true)
        let environment = ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            compileModel: Self.fakeCompiler(calls: calls, failFirst: failFirst))
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("compile failure should fail preparation")
        } catch let error as ModelLibraryError {
            guard case .compilationFailed(let path, let detail) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(path.contains("Test.mlpackage"))
            #expect(detail.contains("compile interrupted"))
        }
        #expect(calls.get() == 1)
        let failedState = await library.state(for: .reading)
        #expect(reasonContains(failedState, ["Compiling", "Try again"]))
        let directory = library.assetDirectory(for: .reading)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("models/Test.mlmodelc").path))
        for file in set.files {
            #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(file.localPath).path))
        }
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        #expect(calls.get() == 2)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("models/Test.mlmodelc/coremldata.bin").path))
    }

    @Test("Generated index files match FluidAudio's expected shape")
    func generatesIndexFiles() async throws {
        let root = try makeTempDirectory("index-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let anchor =
            "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
        let manifestData = Data("{\"manifest\":true}".utf8)
        let sourceManifest = Data("{\"manifest\":true}".utf8)
        let sourceModel = Data(repeating: 0x11, count: 128)
        let sourceWeights = Data(repeating: 0x22, count: 256)
        let vocoderData = Data("vocoder-model".utf8)
        let files = [
            ModelFile(
                remotePath: "ANE-v3/manifest.json", localPath: anchor + "/manifest.json",
                revision: ModelCatalog.kokoroV3Revision, size: Int64(manifestData.count),
                hashKind: .sha256, hashValue: sha256Hex(manifestData),
                gitObjectID: "manifestoid", lfsObjectID: nil),
            ModelFile(
                remotePath: "ANE/KokoroAlbert.mlpackage/Manifest.json",
                localPath: anchor + "/base/KokoroAlbert.mlpackage/Manifest.json",
                revision: ModelCatalog.kokoroBaseRevision, size: Int64(sourceManifest.count),
                hashKind: .sha256, hashValue: sha256Hex(sourceManifest),
                gitObjectID: "base-manifest-oid", lfsObjectID: nil),
            ModelFile(
                remotePath: "ANE/KokoroAlbert.mlpackage/Data/com.apple.CoreML/model.mlmodel",
                localPath: anchor + "/base/KokoroAlbert.mlpackage/Data/com.apple.CoreML/model.mlmodel",
                revision: ModelCatalog.kokoroBaseRevision, size: Int64(sourceModel.count),
                hashKind: .sha256, hashValue: sha256Hex(sourceModel),
                gitObjectID: "base-model-oid", lfsObjectID: sha256Hex(sourceModel)),
            ModelFile(
                remotePath: "ANE/KokoroAlbert.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
                localPath: anchor + "/base/KokoroAlbert.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
                revision: ModelCatalog.kokoroBaseRevision, size: Int64(sourceWeights.count),
                hashKind: .sha256, hashValue: sha256Hex(sourceWeights),
                gitObjectID: "base-weight-oid", lfsObjectID: sha256Hex(sourceWeights)),
            ModelFile(
                remotePath: "ANE/KokoroVocoder_v2.mlmodelc/model.mil",
                localPath: anchor + "/base/KokoroVocoder_v2.mlmodelc/model.mil",
                revision: ModelCatalog.kokoroVocoderRevision, size: Int64(vocoderData.count),
                hashKind: .sha256, hashValue: sha256Hex(vocoderData),
                gitObjectID: "vocoder-oid", lfsObjectID: nil),
        ]
        let set = ModelAssetSet(
            capability: .reading, repository: "Test/kokoro-index", files: files)
        let source = try makeTempDirectory("index-source")
        defer { try? FileManager.default.removeItem(at: source) }
        try writeFile(manifestData, to: source.appendingPathComponent(anchor + "/manifest.json"))
        try writeFile(
            sourceManifest,
            to: source.appendingPathComponent(anchor + "/base/KokoroAlbert.mlpackage/Manifest.json"))
        try writeFile(
            sourceModel,
            to: source.appendingPathComponent(
                anchor + "/base/KokoroAlbert.mlpackage/Data/com.apple.CoreML/model.mlmodel"))
        try writeFile(
            sourceWeights,
            to: source.appendingPathComponent(
                anchor + "/base/KokoroAlbert.mlpackage/Data/com.apple.CoreML/weights/weight.bin"))
        try writeFile(
            vocoderData,
            to: source.appendingPathComponent(
                anchor + "/base/KokoroVocoder_v2.mlmodelc/model.mil"))
        let calls = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            compileModel: Self.fakeCompiler(calls: calls))
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        #expect(calls.get() == 1)
        let directory = library.assetDirectory(for: .reading)
        let baseData = try Data(
            contentsOf: directory.appendingPathComponent(anchor + "/base-index-v3.json"))
        let baseArray = try #require(
            JSONSerialization.jsonObject(with: baseData) as? [[String: Any]])
        #expect(baseArray.count == 3)
        let basePaths = Set(baseArray.compactMap { $0["path"] as? String })
        #expect(basePaths == Set(files.dropFirst().prefix(3).map(\.remotePath)))
        let weightEntry = try #require(
            baseArray.first {
                ($0["path"] as? String)?.hasSuffix("weights/weight.bin") == true
            })
        #expect(weightEntry["oid"] as? String == "base-weight-oid")
        #expect((weightEntry["lfs"] as? [String: Any])?["oid"] as? String == sha256Hex(sourceWeights))
        let vocoderDataOnDisk = try Data(
            contentsOf: directory.appendingPathComponent(anchor + "/vocoder-v2-index-v3.json"))
        let vocoderArray = try #require(
            JSONSerialization.jsonObject(with: vocoderDataOnDisk) as? [[String: Any]])
        #expect(vocoderArray.count == 1)
        #expect(vocoderArray.first?["path"] as? String == "ANE/KokoroVocoder_v2.mlmodelc/model.mil")
        #expect(vocoderArray.first?["oid"] as? String == "vocoder-oid")
        let receipt = try String(
            contentsOf: directory.appendingPathComponent(".receipt.json"), encoding: .utf8)
        #expect(receipt.contains("base-index-v3.json"))
        #expect(receipt.contains("vocoder-v2-index-v3.json"))
    }

    @Test("A user folder's compiled bundle is never adopted")
    func refusesLocalCompiledBundle() async throws {
        let root = try makeTempDirectory("refuse-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("refuse-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.sourceSet()
        let compiled = source.appendingPathComponent("models/Test.mlmodelc")
        try writeFile(Data("local-core".utf8), to: compiled.appendingPathComponent("coremldata.bin"))
        try writeFile(Data("local-model".utf8), to: compiled.appendingPathComponent("model.mil"))
        try writeFile(
            Data(repeating: 0x22, count: 256),
            to: compiled.appendingPathComponent("weights/weight.bin"))
        let before = try snapshotFiles(in: source)
        let calls = MutableBox(0)
        let loaded = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            compileModel: Self.fakeCompiler(calls: calls),
            loadCompiledModel: { _ in
                loaded.withLock { $0 += 1 }
            })
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("a compiled bundle in a search folder must not be adopted")
        } catch {}
        #expect(calls.get() == 0)
        #expect(loaded.get() == 0)
        #expect(try snapshotFiles(in: source) == before)
        let directory = library.assetDirectory(for: .reading)
        #expect(
            !FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("models/Test.mlmodelc").path))
    }

    @Test("A local compiled bundle whose weights differ from the pinned files is not adopted")
    func rejectsCompiledBundleWithDifferentWeights() async throws {
        let root = try makeTempDirectory("reject-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("reject-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.sourceSet()
        let compiled = source.appendingPathComponent("models/Test.mlmodelc")
        try writeFile(Data("local-core".utf8), to: compiled.appendingPathComponent("coremldata.bin"))
        try writeFile(Data("local-model".utf8), to: compiled.appendingPathComponent("model.mil"))
        try writeFile(
            Data("different-weight".utf8),
            to: compiled.appendingPathComponent("weights/weight.bin"))
        let before = try snapshotFiles(in: source)
        let calls = MutableBox(0)
        let loaded = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            compileModel: Self.fakeCompiler(calls: calls),
            loadCompiledModel: { _ in
                loaded.withLock { $0 += 1 }
            })
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("a bundle with different weights must not be adopted")
        } catch {
        }
        #expect(loaded.get() == 0)
        #expect(calls.get() == 0)
        #expect(try snapshotFiles(in: source) == before)
        let directory = library.assetDirectory(for: .reading)
        #expect(
            !FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("models/Test.mlmodelc").path))
    }

    @Test("A system update recompiles from sources instead of adopting a local bundle")
    func systemUpdateDoesNotAdoptLocalBundle() async throws {
        let root = try makeTempDirectory("update-no-adopt-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("update-no-adopt-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let plantedRoot = try makeTempDirectory("update-no-adopt-planted")
        defer { try? FileManager.default.removeItem(at: plantedRoot) }
        let set = Self.sourceSet()
        try Self.writeSourceSet(set, to: source)
        let planted = plantedRoot.appendingPathComponent("models/Test.mlmodelc")
        try writeFile(Data("planted-core".utf8), to: planted.appendingPathComponent("coremldata.bin"))
        try writeFile(Data("planted-model".utf8), to: planted.appendingPathComponent("model.mil"))
        try writeFile(
            Data(repeating: 0x22, count: 256),
            to: planted.appendingPathComponent("weights/weight.bin"))
        let plantedBefore = try snapshotFiles(in: plantedRoot)
        let build = MutableBox("Build 1")
        let calls = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            osBuild: { build.get() },
            compileModel: Self.fakeCompiler(calls: calls),
            loadCompiledModel: { _ in
                if build.get() == "Build 2" {
                    throw CompileError(errorDescription: "compiled bundle failed to load")
                }
            })
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        let attempts = MutableBox(0)
        let preparer: ModelPreparer = { _, _ in
            let attempt = attempts.withLock { value -> Int in
                value += 1
                return value
            }
            if attempt == 2 {
                throw CompileError(errorDescription: "compiled bundle failed to load")
            }
        }
        #expect(try await library.prepare(.reading, using: preparer) == .ready)
        #expect(calls.get() == 1)
        await library.updateSearchLocations([source, plantedRoot])
        build.set("Build 2")
        #expect(try await library.prepare(.reading, using: preparer) == .ready)
        #expect(calls.get() == 2)
        let directory = library.assetDirectory(for: .reading)
        let model = directory.appendingPathComponent("models/Test.mlmodelc/model.mil")
        #expect(try String(contentsOf: model, encoding: .utf8) != "planted-model")
        #expect(try snapshotFiles(in: plantedRoot) == plantedBefore)
    }

    @Test("A system update recompiles only when loading fails")
    func systemUpdateRecompileOnlyOnLoadFailure() async throws {
        let root = try makeTempDirectory("update-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("update-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.sourceSet()
        try Self.writeSourceSet(set, to: source)
        let build = MutableBox("Build 1")
        let compiledCalls = MutableBox(0)
        let attempts = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            osBuild: { build.get() },
            compileModel: Self.fakeCompiler(calls: compiledCalls))
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        let preparer: ModelPreparer = { _, _ in
            let attempt = attempts.withLock { value -> Int in
                value += 1
                return value
            }
            if attempt == 2 {
                throw CompileError(errorDescription: "compiled bundle failed to load")
            }
        }
        #expect(try await library.prepare(.reading, using: preparer) == .ready)
        #expect(await library.preparedBuild(for: .reading) == "Build 1")
        #expect(compiledCalls.get() == 1)
        build.set("Build 2")
        #expect(try await library.prepare(.reading, using: preparer) == .ready)
        #expect(await library.preparedBuild(for: .reading) == "Build 2")
        #expect(compiledCalls.get() == 2)
        #expect(attempts.get() == 3)
        build.set("Build 3")
        #expect(try await library.prepare(.reading, using: preparer) == .ready)
        #expect(await library.preparedBuild(for: .reading) == "Build 3")
        #expect(compiledCalls.get() == 2)
        #expect(attempts.get() == 4)
    }

    @Test("A converted voice pack on disk satisfies a missing published voice JSON")
    func adoptsDerivedVoicePack() async throws {
        let bin = Self.repositoryRoot
            .appendingPathComponent(
                "work/bakeoff/home/.cache/fluidaudio/Models/kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en/voices/af_bella.bin")
        guard FileManager.default.fileExists(atPath: bin.path) else { return }
        let root = try makeTempDirectory("voice-adopt-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let search = try makeTempDirectory("voice-adopt-search")
        defer { try? FileManager.default.removeItem(at: search) }
        try writeFile(
            try Data(contentsOf: bin),
            to: search.appendingPathComponent("voices/af_bella.bin"))
        let file = ModelFile(
            remotePath: "voices/af_bella.json",
            localPath: "kokoro/voices/af_bella.json",
            revision: ModelCatalog.kokoroBaseRevision,
            size: 2_678_538,
            hashKind: .gitBlobOid,
            hashValue: "9988dab5bfcebb4335d2f41f3e3da8ce82012807",
            gitObjectID: "9988dab5bfcebb4335d2f41f3e3da8ce82012807")
        let set = ModelAssetSet(
            capability: .reading, repository: ModelCatalog.kokoroRepository, files: [file])
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [search])
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let directory = library.assetDirectory(for: .reading)
        let output = directory.appendingPathComponent("kokoro/voices/af_bella.bin")
        #expect(try sha256Hex(fileAt: output) == ModelCatalog.voiceBinDigests["af_bella"])
        #expect(!FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("kokoro/voices/af_bella.json").path))
        try await library.remove(.reading)
        #expect(try relativeFiles(in: directory) == Set([".lock"]))
    }

    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}
