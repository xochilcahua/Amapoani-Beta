import Darwin
import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Model library verification", .serialized)
struct ModelLibraryVerificationTests {
    static func assetSet() -> ModelAssetSet {
        makeAssetSet(
            capability: .reading,
            repository: "Test/verify",
            files: [
                ("models/alpha.bin", Data(repeating: 0x11, count: 4096), "rev"),
                ("models/beta.bin", Data(repeating: 0x22, count: 8192), "rev"),
                ("models/gamma.bin", Data(repeating: 0x33, count: 16384), "rev"),
            ])
    }

    static func writeSources(_ set: ModelAssetSet, to folder: URL) throws {
        for file in set.files {
            let data: Data
            switch file.localPath {
            case "models/alpha.bin": data = Data(repeating: 0x11, count: 4096)
            case "models/beta.bin": data = Data(repeating: 0x22, count: 8192)
            default: data = Data(repeating: 0x33, count: 16384)
            }
            try writeFile(data, to: folder.appendingPathComponent(file.localPath))
        }
    }

    @Test("A later prepare in the same process only checks file identity")
    func repeatedPrepareIsFast() async throws {
        let root = try makeTempDirectory("verify-repeat-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("verify-repeat-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.assetSet()
        try Self.writeSources(set, to: source)
        let prepares = MutableBox(0)
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        #expect(
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            } == .ready)
        let before = await library.hashCache.statistics()
        let start = Date()
        #expect(
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            } == .ready)
        let elapsed = Date().timeIntervalSince(start)
        let after = await library.hashCache.statistics()
        #expect(elapsed < 0.05, "second prepare took \(elapsed) s")
        #expect(prepares.get() == 1)
        #expect(after == before, "the second prepare must not hash anything")
    }

    @Test("A new launch trusts an unchanged receipt, starts no worker and verifies later")
    func newLaunchUsesReceiptWithoutWorker() async throws {
        let root = try makeTempDirectory("verify-launch-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("verify-launch-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.assetSet()
        try Self.writeSources(set, to: source)
        let first = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        #expect(try await first.prepare(.reading) { _, _ in } == .ready)
        let second = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [],
            hashCache: ModelHashCache())
        let prepares = MutableBox(0)
        let start = Date()
        #expect(
            try await second.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            } == .ready)
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed < 0.3, "launch prepare took \(elapsed) s")
        #expect(prepares.get() == 0)
        #expect(await waitUntil { await second.hashCache.statistics().freshHashes > 0 })
        #expect(await waitUntil { await second.state(for: .reading) == .ready })
    }

    @Test("A damaged file with unchanged identity is reported by the background check")
    func backgroundCheckReportsDamage() async throws {
        let root = try makeTempDirectory("verify-damage-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("verify-damage-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.assetSet()
        try Self.writeSources(set, to: source)
        let first = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        #expect(try await first.prepare(.reading) { _, _ in } == .ready)
        let directory = first.assetDirectory(for: .reading)
        let damaged = directory.appendingPathComponent("models/beta.bin")
        var info = stat()
        #expect(stat(damaged.path, &info) == 0)
        let times = [info.st_atimespec, info.st_mtimespec]
        var bytes = try Data(contentsOf: damaged)
        bytes[0] ^= 0xff
        try bytes.write(to: damaged)
        _ = times.withUnsafeBufferPointer { buffer in
            utimensat(AT_FDCWD, damaged.path, buffer.baseAddress, 0)
        }
        let second = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [],
            hashCache: ModelHashCache())
        let prepares = MutableBox(0)
        #expect(
            try await second.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            } == .ready)
        #expect(prepares.get() == 0)
        #expect(
            await waitUntil {
                if case .failed = await second.state(for: .reading) { return true }
                return false
            })
        let reason = await second.state(for: .reading).failureReason ?? ""
        #expect(reason.contains("models/beta.bin"))
    }

    @Test("A changed file takes the full way again")
    func changedFileTakesFullWay() async throws {
        let root = try makeTempDirectory("verify-changed-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("verify-changed-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.assetSet()
        try Self.writeSources(set, to: source)
        let first = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        #expect(try await first.prepare(.reading) { _, _ in } == .ready)
        let directory = first.assetDirectory(for: .reading)
        try writeFile(
            Data(repeating: 0x99, count: 32),
            to: directory.appendingPathComponent("models/alpha.bin"))
        let second = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            hashCache: ModelHashCache())
        let prepares = MutableBox(0)
        #expect(
            try await second.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            } == .ready)
        #expect(prepares.get() == 1)
        #expect(
            try sha256Hex(
                fileAt: directory.appendingPathComponent("models/alpha.bin"))
                == sha256Hex(Data(repeating: 0x11, count: 4096)))
    }

    @Test("Another macOS build takes the full way again")
    func otherBuildTakesFullWay() async throws {
        let root = try makeTempDirectory("verify-build-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("verify-build-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.assetSet()
        try Self.writeSources(set, to: source)
        let first = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: ModelLibraryEnvironment(osBuild: { "Build 1" }))
        #expect(try await first.prepare(.reading) { _, _ in } == .ready)
        let second = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: ModelLibraryEnvironment(osBuild: { "Build 2" }),
            hashCache: ModelHashCache())
        let prepares = MutableBox(0)
        #expect(
            try await second.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            } == .ready)
        #expect(prepares.get() == 1)
    }

    @Test("An empty compiled bundle names the bundle and what is missing")
    func emptyCompiledBundleSaysWhatIsWrong() async throws {
        let root = try makeTempDirectory("verify-empty-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("verify-empty-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = ModelLibraryCompilationTests.sourceSet()
        try ModelLibraryCompilationTests.writeSourceSet(set, to: source)
        let environment = ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            compileModel: { _ in
                let output = FileManager.default.temporaryDirectory
                    .appendingPathComponent("empty-\(UUID().uuidString).mlmodelc", isDirectory: true)
                try FileManager.default.createDirectory(
                    at: output, withIntermediateDirectories: true)
                return output
            })
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("an empty compiled bundle should fail")
        } catch let error as ModelLibraryError {
            guard case .compilationFailed(let path, let detail) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(path.contains("Test.mlpackage"))
            #expect(detail.contains("Test.mlmodelc"))
            #expect(detail.contains("no regular files"))
        }
    }
}
