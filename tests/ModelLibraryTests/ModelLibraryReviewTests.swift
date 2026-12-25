import Foundation
import Testing
@testable import AmapoaniSpeech
@testable import FluidAudio

struct ReviewCrash: Error {}

@Suite("Model library review fixes", .serialized)
struct ModelLibraryReviewTests {
    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static let allVoices: Set<String> = [
        "af_heart", "af_bella", "am_michael", "bf_emma", "ef_dora", "em_alex",
    ]

    static func basicSet(_ data: Data = Data("model bytes".utf8)) -> ModelAssetSet {
        makeAssetSet(
            capability: .reading, repository: "Test/review",
            files: [("model.bin", data, "rev-1")])
    }

    static func expectedFixedVoiceBytes() -> Data {
        var data = Data(count: 510 * 256 * 4)
        func put(row: Int, col: Int, value: Float) {
            var bits = value.bitPattern.littleEndian
            let offset = (row * 256 + col) * 4
            withUnsafeBytes(of: &bits) { raw in
                data.replaceSubrange(offset..<(offset + 4), with: raw)
            }
        }
        put(row: 0, col: 0, value: 1.0)
        put(row: 0, col: 255, value: -2.0)
        put(row: 1, col: 0, value: 0.5)
        put(row: 1, col: 1, value: -0.25)
        put(row: 509, col: 0, value: 3.0)
        put(row: 509, col: 255, value: -4.0)
        return data
    }

    static func fixtureJSON() throws -> Data {
        let url = Self.repositoryRoot.appendingPathComponent("evidence/T2-3/voice-rows-fixed.json")
        return try Data(contentsOf: url)
    }

    @Test("Crash between intent and final receipt recovers without help")
    func crashFileMoveRecovery() async throws {
        let data = Data("model bytes".utf8)
        for point in ["intent-saved", "moved", "finalized"] {
            let root = try makeTempDirectory("crash-file-\(point)")
            defer { try? FileManager.default.removeItem(at: root) }
            let source = try makeTempDirectory("crash-file-source-\(point)")
            defer { try? FileManager.default.removeItem(at: source) }
            try writeFile(data, to: source.appendingPathComponent("model.bin"))
            let crash = MutableBox(true)
            let environment = ModelLibraryEnvironment(crashPoint: { name in
                if crash.get(), name.hasPrefix("\(point):") { throw ReviewCrash() }
            })
            let first = makeLibrary(
                root: root, catalogs: [.reading: Self.basicSet(data)],
                searchLocations: [source], environment: environment)
            do {
                _ = try await first.prepare(.reading) { _, _ in }
                if point != "finalized" { Issue.record("crash point \(point) not reached") }
            } catch {}
            try FileManager.default.removeItem(at: source)
            crash.set(false)
            let second = makeLibrary(
                root: root, catalogs: [.reading: Self.basicSet(data)],
                searchLocations: [source])
            #expect(try await second.prepare(.reading) { _, _ in } == .ready)
            let directory = second.assetDirectory(for: .reading)
            let installed = directory.appendingPathComponent("model.bin")
            #expect(try sha256Hex(fileAt: installed) == sha256Hex(data))
            let receipt = try String(
                contentsOf: directory.appendingPathComponent(".receipt.json"), encoding: .utf8)
            #expect(!receipt.contains("\"pending\""))
            #expect(try relativeFiles(in: directory) == Set(["model.bin", ".receipt.json", ".lock"]))
            try await second.remove(.reading)
            #expect(try relativeFiles(in: directory) == Set([".lock"]))
        }
    }

    @Test("Crash during compile publish or derived generation recovers without recompiling")
    func crashCompileAndDerivedRecovery() async throws {
        let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
        for point in ["intent-saved", "moved", "finalized"] {
            let root = try makeTempDirectory("crash-compile-\(point)")
            defer { try? FileManager.default.removeItem(at: root) }
            let source = try makeTempDirectory("crash-compile-source-\(point)")
            defer { try? FileManager.default.removeItem(at: source) }
            let set = ModelLibraryCompilationTests.sourceSet()
            try ModelLibraryCompilationTests.writeSourceSet(set, to: source)
            let crash = MutableBox(true)
            let calls = MutableBox(0)
            let environment = ModelLibraryEnvironment(
                compileModel: ModelLibraryCompilationTests.fakeCompiler(calls: calls),
                crashPoint: { name in
                    if crash.get(), name.hasPrefix("\(point):"),
                        name.contains("Test.mlmodelc")
                    {
                        throw ReviewCrash()
                    }
                })
            let first = makeLibrary(
                root: root, catalogs: [.reading: set], searchLocations: [source],
                environment: environment)
            do {
                _ = try await first.prepare(.reading) { _, _ in }
                if point != "finalized" { Issue.record("compile crash point \(point) not reached") }
            } catch {}
            crash.set(false)
            let second = makeLibrary(
                root: root, catalogs: [.reading: set], searchLocations: [source],
                environment: ModelLibraryEnvironment(compileModel: ModelLibraryCompilationTests.fakeCompiler(calls: calls)))
            #expect(try await second.prepare(.reading) { _, _ in } == .ready)
            if point == "intent-saved" {
                #expect(calls.get() == 2)
            } else {
                #expect(calls.get() == 1)
            }
            let directory = second.assetDirectory(for: .reading)
            #expect(
                FileManager.default.fileExists(
                    atPath: directory.appendingPathComponent("models/Test.mlmodelc/coremldata.bin").path))
            let receipt = try String(
                contentsOf: directory.appendingPathComponent(".receipt.json"), encoding: .utf8)
            #expect(!receipt.contains("\"pending\""))
        }

        let root = try makeTempDirectory("crash-derived")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("crash-derived-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let manifest = Data("{\"manifest\":true}".utf8)
        let base = Data("{\"manifest\":true}".utf8)
        let vocoder = Data("vocoder".utf8)
        let files = [
            makeCatalogFile(
                remotePath: "ANE-v3/manifest.json", localPath: anchor + "/manifest.json",
                data: manifest, revision: ModelCatalog.kokoroV3Revision,
                gitObjectID: "manifest"),
            makeCatalogFile(
                remotePath: "ANE/KokoroAlbert.mlpackage/Manifest.json",
                localPath: anchor + "/base/KokoroAlbert.mlpackage/Manifest.json",
                data: base, revision: ModelCatalog.kokoroBaseRevision,
                gitObjectID: "base"),
            makeCatalogFile(
                remotePath: "ANE/KokoroVocoder_v2.mlmodelc/model.mil",
                localPath: anchor + "/base/KokoroVocoder_v2.mlmodelc/model.mil",
                data: vocoder, revision: ModelCatalog.kokoroVocoderRevision,
                gitObjectID: "voc"),
        ]
        let set = ModelAssetSet(
            capability: .reading, repository: "Test/index", files: files)
        try writeFile(manifest, to: source.appendingPathComponent(anchor + "/manifest.json"))
        try writeFile(base, to: source.appendingPathComponent(anchor + "/base/KokoroAlbert.mlpackage/Manifest.json"))
        try writeFile(vocoder, to: source.appendingPathComponent(anchor + "/base/KokoroVocoder_v2.mlmodelc/model.mil"))
        let crash = MutableBox(true)
        let calls = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            compileModel: ModelLibraryCompilationTests.fakeCompiler(calls: calls),
            crashPoint: { name in
                if crash.get(), name.hasPrefix("moved:"), name.contains("base-index-v3.json") {
                    throw ReviewCrash()
                }
            })
        let first = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        do {
            _ = try await first.prepare(.reading) { _, _ in }
            Issue.record("derived crash point not reached")
        } catch {}
        crash.set(false)
        let second = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: ModelLibraryEnvironment(compileModel: ModelLibraryCompilationTests.fakeCompiler(calls: calls)))
        #expect(try await second.prepare(.reading) { _, _ in } == .ready)
        #expect(calls.get() == 1)
        let directory = second.assetDirectory(for: .reading)
        let indexURL = directory.appendingPathComponent(anchor + "/base-index-v3.json")
        let index = try Data(contentsOf: indexURL)
        let array = try #require(JSONSerialization.jsonObject(with: index) as? [[String: Any]])
        #expect(array.count == 1)
    }

    @Test("Symlinks below our root are refused before writing")
    func symlinkRefusal() async throws {
        let root = try makeTempDirectory("symlink-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("symlink-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let outside = try makeTempDirectory("symlink-outside")
        defer { try? FileManager.default.removeItem(at: outside) }
        let sentinel = outside.appendingPathComponent("precious.txt")
        try writeFile(Data("precious".utf8), to: sentinel)
        let before = try snapshotFiles(in: outside)
        let set = Self.basicSet()
        try writeFile(Data("model bytes".utf8), to: source.appendingPathComponent("model.bin"))
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        let directory = library.assetDirectory(for: .reading)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent(".staging"), withDestinationURL: outside)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("staging symlink should be refused")
        } catch let error as ModelLibraryError {
            guard case .symbolicLink = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        #expect(try snapshotFiles(in: outside) == before)
        #expect(reasonContains(await library.state(for: .reading), ["symbolic link"]))

        let root2 = try makeTempDirectory("symlink-root2")
        defer { try? FileManager.default.removeItem(at: root2) }
        let nested = Data("model bytes".utf8)
        let set2 = makeAssetSet(
            capability: .reading, repository: "Test/review",
            files: [("models/model.bin", nested, "rev-1")])
        let library2 = makeLibrary(
            root: root2, catalogs: [.reading: set2], searchLocations: [source])
        let dir2 = library2.assetDirectory(for: .reading)
        try FileManager.default.createDirectory(at: dir2, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: dir2.appendingPathComponent("models"), withDestinationURL: outside)
        do {
            _ = try await library2.prepare(.reading) { _, _ in }
            Issue.record("nested symlink should be refused")
        } catch let error as ModelLibraryError {
            guard case .symbolicLink = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        #expect(try snapshotFiles(in: outside) == before)
    }

    @Test("Catalog covers required Kokoro entries for macOS 15, 26 and 27 exactly")
    func catalogCoversRequiredEntries() throws {
        func producedEntries(_ set: ModelAssetSet) -> Set<String> {
            var result = Set<String>()
            var anchor: String?
            for file in set.files {
                let local = file.localPath
                if local.hasSuffix("/manifest.json"), file.remotePath == "ANE-v3/manifest.json" {
                    anchor = String(local.dropLast("/manifest.json".count))
                    result.insert(local)
                } else if let range = local.range(of: ".mlpackage/") {
                    result.insert(String(local[..<range.lowerBound]) + ".mlmodelc")
                } else if let range = local.range(of: ".mlmodelc/") {
                    result.insert(String(local[..<range.lowerBound]) + ".mlmodelc")
                } else if local.hasSuffix(".json"), local.contains("/voices/") {
                    result.insert(String(local.dropLast(".json".count)) + ".bin")
                } else {
                    result.insert(local)
                }
            }
            if let anchor {
                result.insert(anchor + "/base-index-v3.json")
                result.insert(anchor + "/vocoder-v2-index-v3.json")
            }
            return result
        }
        for version in [15, 26, 27] {
            let set = ModelCatalog.reading(macOSMajorVersion: version)
            let required = Set(
                KokoroAssets.requiredEntries(
                    languages: [.english, .spanish],
                    voices: Self.allVoices,
                    foldedGenerator: false,
                    macOSMajorVersion: version))
            let produced = producedEntries(set)
            #expect(produced.subtracting(required).isEmpty, "extra for macOS \(version): \(produced.subtracting(required))")
            #expect(required.subtracting(produced).isEmpty, "missing for macOS \(version): \(required.subtracting(produced))")
        }
        #expect(ModelCatalog.reading(macOSMajorVersion: 27).totalBytes == 178_807_964)
        #expect(ModelCatalog.reading(macOSMajorVersion: 26).totalBytes == 454_640_214)
        #expect(ModelCatalog.reading(macOSMajorVersion: 15).totalBytes == 454_640_214)
        #expect(ModelCatalog.reading(macOSMajorVersion: 26).files.count == 81)
        #expect(ModelCatalog.reading(macOSMajorVersion: 27).files.count == 56)
    }

    @Test("A major version change adds missing files and reports it")
    func majorVersionChangeAddsFiles() async throws {
        let workModels = Self.repositoryRoot
            .appendingPathComponent("work/bakeoff/home/.cache/fluidaudio/Models")
        guard FileManager.default.fileExists(atPath: workModels.path) else { return }
        let root = try makeTempDirectory("major-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let extra = try makeTempDirectory("major-extra")
        defer { try? FileManager.default.removeItem(at: extra) }
        let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
        let sourceGenerator = extra.appendingPathComponent(
            "\(anchor)/fast/KokoroSourceGenerator.mlmodelc")
        try writeFile(Data("core".utf8), to: sourceGenerator.appendingPathComponent("coremldata.bin"))
        try writeFile(Data("mil".utf8), to: sourceGenerator.appendingPathComponent("model.mil"))
        try writeFile(Data("weight".utf8), to: sourceGenerator.appendingPathComponent("weights/weight.bin"))
        let major = MutableBox(27)
        let compileCalls = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            macOSMajorVersion: { major.get() },
            compileModel: ModelLibraryCompilationTests.fakeCompiler(calls: compileCalls),
            loadCompiledModel: { url in
                if url.lastPathComponent == "KokoroSourceGenerator.mlmodelc" { return }
                throw ReviewCrash()
            })
        let configuration = ModelLibraryConfiguration(
            modelRoot: root,
            searchLocations: [workModels, extra],
            fluidAudioCaches: [],
            huggingFaceCaches: [])
        let library = ModelLibrary(
            configuration: configuration,
            catalogs: nil,
            environment: environment,
            hashCache: ModelHashCache())
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let directory = library.assetDirectory(for: .reading)
        #expect(
            KokoroAssets.missingFiles(
                in: directory,
                languages: [.english, .spanish],
                voices: Self.allVoices,
                foldedGenerator: false,
                macOSMajorVersion: 27
            ).isEmpty)
        #expect(await library.notice(for: .reading) == nil)
        major.set(26)
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        #expect(
            KokoroAssets.missingFiles(
                in: directory,
                languages: [.english, .spanish],
                voices: Self.allVoices,
                foldedGenerator: false,
                macOSMajorVersion: 26
            ).isEmpty)
        let notice = try #require(await library.notice(for: .reading))
        #expect(notice.contains("macOS 26"))
        #expect(notice.contains("25 files"))
        #expect(notice.contains("275832250"))
        let expectedLegacy = Set(
            KokoroAssets.requiredEntries(
                languages: [.english, .spanish],
                voices: Self.allVoices,
                foldedGenerator: false,
                macOSMajorVersion: 26))
        for entry in expectedLegacy {
            #expect(KokoroAssets.entryExists(directory, entry), "missing \(entry)")
        }
    }

    @Test("Two library instances serialise through a capability lock")
    func lockSerialisesInstances() async throws {
        let root = try makeTempDirectory("lock-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("lock-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let data = Data("model bytes".utf8)
        try writeFile(data, to: source.appendingPathComponent("model.bin"))
        let set = Self.basicSet(data)
        let gate = AsyncGate()
        let firstCalls = MutableBox(0)
        let secondCalls = MutableBox(0)
        let first = makeLibrary(root: root, catalogs: [.reading: set], searchLocations: [source])
        let second = makeLibrary(root: root, catalogs: [.reading: set], searchLocations: [source])
        let firstTask = Task {
            try await first.prepare(.reading) { _, _ in
                firstCalls.withLock { $0 += 1 }
                await gate.wait()
            }
        }
        #expect(await waitUntil { await first.state(for: .reading) == .preparing })
        let secondTask = Task {
            try await second.prepare(.reading) { _, _ in
                secondCalls.withLock { $0 += 1 }
            }
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
        #expect(await second.state(for: .reading) == .missing)
        await gate.release()
        #expect(try await firstTask.value == .ready)
        #expect(try await secondTask.value == .ready)
        #expect(firstCalls.get() == 1)
        #expect(secondCalls.get() == 0)
        #expect(FileManager.default.fileExists(
            atPath: first.assetDirectory(for: .reading).appendingPathComponent(".lock").path))
    }

    @Test("Voice rows convert to exact bytes and match FluidAudio's loader")
    func voiceFixedFixture() throws {
        let json = try Self.fixtureJSON()
        let expected = Self.expectedFixedVoiceBytes()
        let converted = try ModelVoiceConverter.convert(json: json)
        #expect(converted == expected)
        let fluid = try KokoroAneVoicePack.load(fromJSON: json).binaryData
        #expect(fluid == expected)
    }

    @Test("Converted voice JSON is deleted after success and output matches fixed bytes")
    func voiceConversionDeletesJSON() async throws {
        let root = try makeTempDirectory("voice-convert-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("voice-convert-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let json = try Self.fixtureJSON()
        let expected = Self.expectedFixedVoiceBytes()
        let relative = "kokoro/voices/zz_test.json"
        try writeFile(json, to: source.appendingPathComponent(relative))
        let sourceBefore = try snapshotFiles(in: source)
        let file = ModelFile(
            remotePath: "voices/zz_test.json",
            localPath: relative,
            revision: "rev-v",
            size: Int64(json.count),
            hashKind: .sha256,
            hashValue: sha256Hex(json),
            gitObjectID: "")
        let set = ModelAssetSet(capability: .reading, repository: "Test/voice", files: [file])
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let directory = library.assetDirectory(for: .reading)
        let output = directory.appendingPathComponent("kokoro/voices/zz_test.bin")
        #expect(try Data(contentsOf: output) == expected)
        #expect(!FileManager.default.fileExists(
            atPath: directory.appendingPathComponent(relative).path))
        let receipt = try String(
            contentsOf: directory.appendingPathComponent(".receipt.json"), encoding: .utf8)
        #expect(!receipt.contains("zz_test.json"))
        #expect(try snapshotFiles(in: source) == sourceBefore)
        try await library.remove(.reading)
        #expect(try relativeFiles(in: directory) == Set([".lock"]))
    }

    @Test("HTTP 416 drops the partial and retries once from zero")
    func http416RetriesFromZero() async throws {
        let root = try makeTempDirectory("http416-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data((0..<12_000).map { UInt8(($0 * 5) % 251) })
        let set = makeAssetSet(
            capability: .reading, repository: "Test/http",
            files: [("model.bin", data, "rev-1")])
        let requests = MutableBox(0)
        let server = try TestHTTPServer { request in
            let count = requests.withLock { value -> Int in
                value += 1
                return value
            }
            if count == 1 { return .drop(data, after: 1_000) }
            if count == 2, request.headers["range"] != nil {
                return .response(status: 416, headers: [:], body: Data())
            }
            return .ok(data)
        }
        defer { server.stop() }
        let library = makeLibrary(root: root, catalogs: [.reading: set], baseURL: server.baseURL)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("first dropped transfer should fail")
        } catch {}
        let directory = library.assetDirectory(for: .reading)
        let partials = try relativeFiles(in: directory).filter { $0.contains(".partial") }
        #expect(!partials.isEmpty)
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let log = server.requests()
        #expect(log.count == 3)
        #expect(log[1].headers["range"] != nil)
        #expect(log[2].headers["range"] == nil)
        #expect(try sha256Hex(fileAt: directory.appendingPathComponent("model.bin")) == sha256Hex(data))
        #expect(try !relativeFiles(in: directory).contains { $0.contains(".partial") })
    }

    @Test("Retry-After is honoured with a limit for 429 and 5xx")
    func retryAfterHonoured() async throws {
        let data = Data("retry bytes".utf8)
        let set = makeAssetSet(
            capability: .reading, repository: "Test/http",
            files: [("model.bin", data, "rev-1")])
        for status in [429, 500, 503] {
            let root = try makeTempDirectory("retry-root-\(status)")
            defer { try? FileManager.default.removeItem(at: root) }
            let count = MutableBox(0)
            let server = try TestHTTPServer { _ in
                let current = count.withLock { value -> Int in
                    value += 1
                    return value
                }
                if current == 1 {
                    return .response(
                        status: status, headers: ["Retry-After": "2"], body: Data())
                }
                return .ok(data)
            }
            defer { server.stop() }
            let delays = MutableBox([TimeInterval]())
            let environment = ModelLibraryEnvironment(sleep: { seconds in
                delays.withLock { $0.append(seconds) }
            })
            let library = makeLibrary(
                root: root, catalogs: [.reading: set], baseURL: server.baseURL,
                environment: environment)
            #expect(try await library.prepare(.reading) { _, _ in } == .ready)
            #expect(delays.get() == [2.0])
            #expect(server.requests().count == 2)
        }
        let root = try makeTempDirectory("retry-limit-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let server = try TestHTTPServer { _ in
            .response(status: 429, headers: ["Retry-After": "999"], body: Data())
        }
        defer { server.stop() }
        let delays = MutableBox([TimeInterval]())
        let environment = ModelLibraryEnvironment(sleep: { seconds in
            delays.withLock { $0.append(seconds) }
        })
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], baseURL: server.baseURL,
            environment: environment)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("persistent 429 should fail")
        } catch {}
        #expect(delays.get() == [5.0, 5.0])
        #expect(server.requests().count == 3)
    }

    @Test("Not found, disk full, no connection and unexpected page have different reasons")
    func distinctFailureReasons() async throws {
        let data = Data("reason bytes".utf8)
        let set = makeAssetSet(
            capability: .reading, repository: "Test/http",
            files: [("model.bin", data, "rev-1")])

        let root404 = try makeTempDirectory("reason-404")
        defer { try? FileManager.default.removeItem(at: root404) }
        let server404 = try TestHTTPServer { _ in .status(404, "missing") }
        defer { server404.stop() }
        let lib404 = makeLibrary(
            root: root404, catalogs: [.reading: set], baseURL: server404.baseURL)
        do {
            _ = try await lib404.prepare(.reading) { _, _ in }
            Issue.record("404 should fail")
        } catch let error as ModelLibraryError {
            guard case .notFound = error else {
                Issue.record("wrong 404 error \(error)")
                return
            }
        }
        let reason404 = await lib404.state(for: .reading).failureReason ?? ""

        let rootPage = try makeTempDirectory("reason-page")
        defer { try? FileManager.default.removeItem(at: rootPage) }
        let serverPage = try TestHTTPServer { _ in
            .response(
                status: 200, headers: ["Content-Type": "text/html"],
                body: Data("<!doctype html><html>sign in</html>".utf8))
        }
        defer { serverPage.stop() }
        let libPage = makeLibrary(
            root: rootPage, catalogs: [.reading: set], baseURL: serverPage.baseURL)
        do {
            _ = try await libPage.prepare(.reading) { _, _ in }
            Issue.record("HTML page should fail")
        } catch let error as ModelLibraryError {
            guard case .unexpectedPage = error else {
                Issue.record("wrong page error \(error)")
                return
            }
        }
        let reasonPage = await libPage.state(for: .reading).failureReason ?? ""

        let rootConn = try makeTempDirectory("reason-conn")
        defer { try? FileManager.default.removeItem(at: rootConn) }
        let libConn = makeLibrary(
            root: rootConn, catalogs: [.reading: set],
            baseURL: URL(string: "http://127.0.0.1:9")!)
        do {
            _ = try await libConn.prepare(.reading) { _, _ in }
            Issue.record("closed port should fail")
        } catch let error as ModelLibraryError {
            guard case .noConnection = error else {
                Issue.record("wrong connection error \(error)")
                return
            }
        }
        let reasonConn = await libConn.state(for: .reading).failureReason ?? ""

        let rootDisk = try makeTempDirectory("reason-disk")
        defer { try? FileManager.default.removeItem(at: rootDisk) }
        let diskEnv = ModelLibraryEnvironment(freeSpace: { _ in 0 })
        let libDisk = makeLibrary(
            root: rootDisk, catalogs: [.reading: set], baseURL: URL(string: "http://127.0.0.1:9")!,
            environment: diskEnv)
        do {
            _ = try await libDisk.prepare(.reading) { _, _ in }
            Issue.record("no space should fail")
        } catch let error as ModelLibraryError {
            guard case .insufficientSpace = error else {
                Issue.record("wrong disk error \(error)")
                return
            }
        }
        let reasonDisk = await libDisk.state(for: .reading).failureReason ?? ""
        let reasons = [reason404, reasonPage, reasonConn, reasonDisk]
        #expect(reasons.allSatisfy { !$0.isEmpty })
        #expect(Set(reasons).count == reasons.count)
        #expect(reason404.localizedCaseInsensitiveContains("not found"))
        #expect(reasonPage.localizedCaseInsensitiveContains("unexpected page"))
        #expect(reasonConn.localizedCaseInsensitiveContains("could not reach"))
        #expect(reasonDisk.localizedCaseInsensitiveContains("free disk space"))
        let diskFull = ModelLibraryError.diskFull(path: "model.bin").errorDescription ?? ""
        #expect(diskFull.localizedCaseInsensitiveContains("disk is full"))
    }

    @Test("Own staging leftovers are cleaned on prepare and remove while partials resume")
    func stagingCleanupKeepsResumablePartials() async throws {
        let data = Data((0..<12_000).map { UInt8(($0 * 7) % 251) })
        let set = makeAssetSet(
            capability: .reading, repository: "Test/staging",
            files: [("models/model.bin", data, "rev-1")])
        let root = try makeTempDirectory("staging-clean-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let requests = MutableBox(0)
        let server = try TestHTTPServer { request in
            let count = requests.withLock { value -> Int in
                value += 1
                return value
            }
            if count == 1 { return .drop(data, after: 1_000) }
            return .ok(data)
        }
        defer { server.stop() }
        let library = makeLibrary(root: root, catalogs: [.reading: set], baseURL: server.baseURL)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("first transfer should fail")
        } catch {}
        let directory = library.assetDirectory(for: .reading)
        let staging = directory.appendingPathComponent(".staging", isDirectory: true)
        let partials = try relativeFiles(in: directory).filter { $0.hasSuffix(".partial") }
        let partial = try #require(partials.first)
        let partialSize = try #require(
            FileManager.default.attributesOfItem(
                atPath: directory.appendingPathComponent(partial).path)[.size] as? NSNumber
        ).int64Value
        #expect(partialSize > 0)
        try writeFile(
            Data("orphan".utf8),
            to: staging.appendingPathComponent("compiled-orphan.mlmodelc/coremldata.bin"))
        try writeFile(Data("orphan".utf8), to: staging.appendingPathComponent("voice-orphan.bin"))
        try writeFile(Data("orphan".utf8), to: staging.appendingPathComponent("derived-orphan"))
        try writeFile(Data("orphan".utf8), to: staging.appendingPathComponent("stale.partial"))
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let log = server.requests()
        #expect(log.count == 2)
        #expect(log[1].headers["range"] == "bytes=\(partialSize)-")
        #expect(try sha256Hex(fileAt: directory.appendingPathComponent("models/model.bin")) == sha256Hex(data))
        #expect(try relativeFiles(in: directory).filter { $0.hasPrefix(".staging/") }.isEmpty)

        try writeFile(
            Data("orphan".utf8),
            to: staging.appendingPathComponent("compiled-orphan.mlmodelc/coremldata.bin"))
        try writeFile(Data("orphan".utf8), to: staging.appendingPathComponent("voice-orphan.bin"))
        try writeFile(Data("orphan".utf8), to: staging.appendingPathComponent("derived-orphan"))
        try writeFile(Data("orphan".utf8), to: staging.appendingPathComponent("stale.partial"))
        try writeFile(Data("keep".utf8), to: directory.appendingPathComponent("notes.txt"))
        try await library.remove(.reading)
        #expect(try relativeFiles(in: directory) == Set(["notes.txt", ".lock"]))
        #expect(!FileManager.default.fileExists(atPath: staging.path))
    }

    @Test("Generated index files decode with FluidAudio's decoder")
    func generatedIndexDecodes() async throws {
        let root = try makeTempDirectory("fluid-index-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let anchor = "kokoro-82m-coreml/ANE-v3/\(ModelCatalog.kokoroV3Revision)/en"
        let manifest = Data("{\"manifest\":true}".utf8)
        let base = Data("{\"manifest\":true}".utf8)
        let vocoder = Data("vocoder".utf8)
        let files = [
            makeCatalogFile(
                remotePath: "ANE-v3/manifest.json", localPath: anchor + "/manifest.json",
                data: manifest, revision: ModelCatalog.kokoroV3Revision,
                gitObjectID: "manifest"),
            makeCatalogFile(
                remotePath: "ANE/KokoroAlbert.mlpackage/Manifest.json",
                localPath: anchor + "/base/KokoroAlbert.mlpackage/Manifest.json",
                data: base, revision: ModelCatalog.kokoroBaseRevision,
                gitObjectID: "base-oid"),
            makeCatalogFile(
                remotePath: "ANE/KokoroVocoder_v2.mlmodelc/model.mil",
                localPath: anchor + "/base/KokoroVocoder_v2.mlmodelc/model.mil",
                data: vocoder, revision: ModelCatalog.kokoroVocoderRevision,
                gitObjectID: "voc-oid"),
        ]
        let source = try makeTempDirectory("fluid-index-source")
        defer { try? FileManager.default.removeItem(at: source) }
        try writeFile(manifest, to: source.appendingPathComponent(anchor + "/manifest.json"))
        try writeFile(base, to: source.appendingPathComponent(anchor + "/base/KokoroAlbert.mlpackage/Manifest.json"))
        try writeFile(vocoder, to: source.appendingPathComponent(anchor + "/base/KokoroVocoder_v2.mlmodelc/model.mil"))
        let calls = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            compileModel: ModelLibraryCompilationTests.fakeCompiler(calls: calls))
        let set = ModelAssetSet(capability: .reading, repository: "Test/index", files: files)
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let directory = library.assetDirectory(for: .reading)
        let baseData = try Data(
            contentsOf: directory.appendingPathComponent(anchor + "/base-index-v3.json"))
        let vocoderData = try Data(
            contentsOf: directory.appendingPathComponent(anchor + "/vocoder-v2-index-v3.json"))
        let baseDecoded = try JSONDecoder().decode(
            [KokoroAneV3Assets.TreeFile].self, from: baseData)
        let vocoderDecoded = try JSONDecoder().decode(
            [KokoroAneV3Assets.TreeFile].self, from: vocoderData)
        #expect(baseDecoded.count == 1)
        #expect(baseDecoded.first?.path == "ANE/KokoroAlbert.mlpackage/Manifest.json")
        #expect(baseDecoded.first?.oid == "base-oid")
        #expect(vocoderDecoded.count == 1)
        #expect(vocoderDecoded.first?.path == "ANE/KokoroVocoder_v2.mlmodelc/model.mil")
        #expect(vocoderDecoded.first?.oid == "voc-oid")
    }
}
