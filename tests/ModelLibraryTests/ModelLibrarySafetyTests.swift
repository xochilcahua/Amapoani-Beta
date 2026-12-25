import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Model library safety and removal", .serialized)
struct ModelLibrarySafetyTests {
    static let alpha = Data((0..<1536).map { UInt8(($0 * 5) % 247) })
    static let beta = Data((0..<2048).map { UInt8(($0 * 9) % 239) })

    static func readingSet() -> ModelAssetSet {
        makeAssetSet(
            capability: .reading,
            repository: "Test/kokoro",
            files: [("tiny/alpha.bin", alpha, "rev-read")])
    }

    static func dictationSet() -> ModelAssetSet {
        makeAssetSet(
            capability: .dictation,
            repository: "Test/parakeet",
            files: [("tiny/dict.bin", beta, "rev-dict")])
    }

    static func prepareSource() throws -> URL {
        let source = try makeTempDirectory("safety-source")
        try writeFile(alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        try writeFile(beta, to: source.appendingPathComponent("tiny/dict.bin"))
        return source
    }

    @Test("Every unrelated Whisper, Kokoro v1.0 and receipt file keeps its hash")
    func unrelatedFilesAreUntouched() async throws {
        let root = try makeTempDirectory("safety-fixture")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Self.prepareSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let fixture: [(String, Data)] = [
            ("ggml-small-q5_1.bin", Data(repeating: 1, count: 4096)),
            ("ggml-small.en-q5_1.bin", Data(repeating: 2, count: 4096)),
            ("kokoro-multi-lang-v1_0/model.onnx", Data(repeating: 3, count: 4096)),
            ("kokoro-multi-lang-v1_0/voices.bin", Data(repeating: 4, count: 2048)),
            ("kokoro-int8-multi-lang-v1_0/model.int8.onnx", Data(repeating: 5, count: 4096)),
            ("kokoro-multi-lang-v1_0/espeak-ng-data/en_dict", Data("dict".utf8)),
            (".ahampo-reading-fp32", Data("legacy receipt".utf8)),
            (".ahampo-multilingualDictation", Data("legacy receipt".utf8)),
            ("tiny/alpha.bin", Data("outside our subfolder".utf8)),
            ("ahampo-kokoro-v3-notes.txt", Data("sibling note".utf8)),
        ]
        for (path, data) in fixture {
            try writeFile(data, to: root.appendingPathComponent(path))
        }
        let before = try snapshotFiles(in: root)
        let library = makeLibrary(
            root: root,
            catalogs: [.reading: Self.readingSet(), .dictation: Self.dictationSet()],
            searchLocations: [source])
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        #expect(try await library.prepare(.dictation) { _, _ in } == .ready)
        let readingDirectory = library.assetDirectory(for: .reading)
        let sentinel = readingDirectory.appendingPathComponent("notes-kept.txt")
        try writeFile(Data("not in receipt".utf8), to: sentinel)
        try await library.remove(.reading)
        #expect(await library.state(for: .reading) == .missing)
        #expect(await library.state(for: .dictation) == .ready)
        let after = try snapshotFiles(in: root)
        for (path, digest) in before {
            #expect(after[path] == digest, "file changed or vanished: \(path)")
        }
        #expect(after["ahampo-kokoro-v3/notes-kept.txt"] != nil)
        #expect(after["ahampo-kokoro-v3/tiny/alpha.bin"] == nil)
        #expect(after["ahampo-kokoro-v3/.receipt.json"] == nil)
        #expect(after["ahampo-parakeet-ultra/tiny/dict.bin"] == sha256Hex(Self.beta))
        #expect(after["ahampo-parakeet-ultra/.receipt.json"] != nil)
        #expect(await library.preparedBuild(for: .reading) == nil)
        #expect(await library.preparedBuild(for: .dictation) != nil)
    }

    @Test("Removal only deletes files listed in our receipt")
    func removalUsesReceiptOnly() async throws {
        let root = try makeTempDirectory("safety-remove")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Self.prepareSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let library = makeLibrary(
            root: root,
            catalogs: [.reading: Self.readingSet(), .dictation: Self.dictationSet()],
            searchLocations: [source])
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let directory = library.assetDirectory(for: .reading)
        let extra = directory.appendingPathComponent("extra/unlisted.bin")
        try writeFile(Data("keep me".utf8), to: extra)
        let receiptURL = directory.appendingPathComponent(".receipt.json")
        let receiptText = try String(contentsOf: receiptURL, encoding: .utf8)
        #expect(receiptText.contains("tiny/alpha.bin"))
        #expect(!receiptText.contains("extra/unlisted.bin"))
        try await library.remove(.reading)
        #expect(try snapshotFiles(in: directory) == [
            "extra/unlisted.bin": sha256Hex(Data("keep me".utf8)),
            ".lock": sha256Hex(Data()),
        ])
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("extra/unlisted.bin").path))
        try await library.remove(.reading)
        #expect(try relativeFiles(in: directory) == Set(["extra/unlisted.bin", ".lock"]))
    }

    @Test("Removal deletes owned partial downloads and leaves foreign files alone")
    func removalDeletesOwnedPartial() async throws {
        let root = try makeTempDirectory("safety-partial")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data((0..<12_000).map { UInt8(($0 * 3) % 251) })
        let set = makeAssetSet(
            capability: .reading, repository: "Test/kokoro",
            files: [("tiny/partial.bin", data, "rev-partial")])
        let server = try TestHTTPServer { _ in .drop(data, after: 1_000) }
        defer { server.stop() }
        let library = makeLibrary(root: root, catalogs: [.reading: set], baseURL: server.baseURL)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("dropped download should fail")
        } catch {}
        #expect(await waitUntil {
            await library.state(for: .reading).failureReason != nil
        })
        let directory = library.assetDirectory(for: .reading)
        let beforeRemove = try relativeFiles(in: directory)
        #expect(beforeRemove.contains { $0.contains(".partial") })
        let foreign = directory.appendingPathComponent("foreign-note.txt")
        try writeFile(Data("keep".utf8), to: foreign)
        try await library.remove(.reading)
        let afterRemove = try relativeFiles(in: directory)
        #expect(afterRemove == Set(["foreign-note.txt", ".lock"]))
        #expect(await library.state(for: .reading) == .missing)
    }

    @Test("Default configuration points at the shared folder and caches")
    func defaultConfiguration() {
        let defaultRoot = ModelLibraryConfiguration.defaultModelRoot
        #expect(defaultRoot.path.hasSuffix("Library/Application Support/Local Speech Models"))
        #expect(
            ModelLibraryConfiguration.defaultFluidAudioCaches.contains {
                $0.path.hasSuffix(".cache/fluidaudio/Models")
            })
        #expect(
            ModelLibraryConfiguration.defaultHuggingFaceCaches.contains {
                $0.path.hasSuffix(".cache/huggingface/hub")
            })
        #expect(ModelCapability.reading.folderName == "ahampo-kokoro-v3")
        #expect(ModelCapability.dictation.folderName == "ahampo-parakeet-ultra")
    }

    @Test("A foreign file at a catalog path is never overwritten or removed")
    func foreignFileConflict() async throws {
        let root = try makeTempDirectory("safety-conflict")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Self.prepareSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let library = makeLibrary(
            root: root, catalogs: [.reading: Self.readingSet()], searchLocations: [source])
        let destination = library.assetDirectory(for: .reading).appendingPathComponent("tiny/alpha.bin")
        let foreign = Data("someone else's file".utf8)
        try writeFile(foreign, to: destination)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("conflicting file should fail")
        } catch let error as ModelLibraryError {
            guard case .fileConflict(let path) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(path == "tiny/alpha.bin")
        }
        #expect(try sha256Hex(fileAt: destination) == sha256Hex(foreign))
        #expect(reasonContains(await library.state(for: .reading), ["did not install", "Move it"]))
        try await library.remove(.reading)
        #expect(try sha256Hex(fileAt: destination) == sha256Hex(foreign))
    }

    @Test("A malformed or path-escaping receipt never deletes anything")
    func corruptReceiptsRefuseRemoval() async throws {
        let root = try makeTempDirectory("safety-receipt")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Self.prepareSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let library = makeLibrary(
            root: root, catalogs: [.reading: Self.readingSet()], searchLocations: [source])
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let directory = library.assetDirectory(for: .reading)
        let receiptURL = directory.appendingPathComponent(".receipt.json")
        let installed = directory.appendingPathComponent("tiny/alpha.bin")
        let originalReceipt = try String(contentsOf: receiptURL, encoding: .utf8)
        try Data("{ not valid json".utf8).write(to: receiptURL)
        do {
            try await library.remove(.reading)
            Issue.record("corrupt receipt should fail removal")
        } catch let error as ModelLibraryError {
            guard case .receiptUnreadable = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        #expect(FileManager.default.fileExists(atPath: installed.path))
        #expect(FileManager.default.fileExists(atPath: receiptURL.path))
        let victimParent = try makeTempDirectory("safety-victim")
        defer { try? FileManager.default.removeItem(at: victimParent) }
        let victim = victimParent.appendingPathComponent("victim.bin")
        try writeFile(Data("do not delete".utf8), to: victim)
        let escaped = originalReceipt.replacingOccurrences(of: "tiny/alpha.bin", with: "../victim.bin")
        try Data(escaped.utf8).write(to: receiptURL)
        do {
            try await library.remove(.reading)
            Issue.record("path-escaping receipt should fail removal")
        } catch let error as ModelLibraryError {
            guard case .invalidReceiptPath = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        #expect(FileManager.default.fileExists(atPath: victim.path))
        #expect(FileManager.default.fileExists(atPath: installed.path))
        try Data(originalReceipt.utf8).write(to: receiptURL)
        try await library.remove(.reading)
        #expect(!FileManager.default.fileExists(atPath: installed.path))
    }

    @Test("A receipt entry that names a directory is refused before deleting anything")
    func receiptDirectoryEntry() async throws {
        let root = try makeTempDirectory("safety-receipt-dir")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Self.prepareSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let library = makeLibrary(
            root: root, catalogs: [.reading: Self.readingSet()], searchLocations: [source])
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let directory = library.assetDirectory(for: .reading)
        let receiptURL = directory.appendingPathComponent(".receipt.json")
        let installed = directory.appendingPathComponent("tiny/alpha.bin")
        let original = try String(contentsOf: receiptURL, encoding: .utf8)
        let changed = original.replacingOccurrences(of: "tiny/alpha.bin", with: "tiny")
        try Data(changed.utf8).write(to: receiptURL)
        do {
            try await library.remove(.reading)
            Issue.record("directory entry should be refused")
        } catch let error as ModelLibraryError {
            guard case .invalidReceiptPath = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        #expect(FileManager.default.fileExists(atPath: installed.path))
        #expect(FileManager.default.fileExists(atPath: receiptURL.path))
    }

    @Test("A symlinked model folder is refused without touching its target")
    func symlinkedModelFolderRefused() async throws {
        let root = try makeTempDirectory("safety-symlink")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Self.prepareSource()
        defer { try? FileManager.default.removeItem(at: source) }
        let outside = try makeTempDirectory("safety-outside")
        defer { try? FileManager.default.removeItem(at: outside) }
        let victim = outside.appendingPathComponent("victim.bin")
        try writeFile(Data("outside".utf8), to: victim)
        let link = root.appendingPathComponent(ModelCapability.reading.folderName)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let library = makeLibrary(
            root: root, catalogs: [.reading: Self.readingSet()], searchLocations: [source])
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("symlinked folder should be refused")
        } catch let error as ModelLibraryError {
            guard case .fileConflict = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        do {
            try await library.remove(.reading)
            Issue.record("symlinked folder removal should be refused")
        } catch let error as ModelLibraryError {
            guard case .fileConflict = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        #expect(try sha256Hex(fileAt: victim) == sha256Hex(Data("outside".utf8)))
        #expect(try relativeFiles(in: outside) == ["victim.bin"])
    }
}
