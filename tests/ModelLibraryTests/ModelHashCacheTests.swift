import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Model hash cache")
struct ModelHashCacheTests {
    @Test("Hashes are reused until path, inode, size or time changes")
    func cacheInvalidation() async throws {
        let directory = try makeTempDirectory("hash-cache")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("weights.bin")
        let original = Data((0..<4096).map { UInt8($0 % 251) })
        try writeFile(original, to: file)
        let cache = ModelHashCache()
        let expected = sha256Hex(original)
        let first = try await cache.hash(of: file)
        #expect(first == expected)
        #expect(await cache.statistics() == ModelHashCacheStatistics(hits: 0, misses: 1, freshHashes: 0))
        let second = try await cache.hash(of: file)
        #expect(second == expected)
        #expect(await cache.statistics() == ModelHashCacheStatistics(hits: 1, misses: 1, freshHashes: 0))
        let later = Date(timeIntervalSinceNow: 120)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
        let afterTime = try await cache.hash(of: file)
        #expect(afterTime == expected)
        #expect(await cache.statistics() == ModelHashCacheStatistics(hits: 1, misses: 2, freshHashes: 0))
        let replacement = Data((0..<4097).map { UInt8($0 % 239) })
        try replacement.write(to: file)
        let afterSize = try await cache.hash(of: file)
        #expect(afterSize == sha256Hex(replacement))
        #expect(await cache.statistics() == ModelHashCacheStatistics(hits: 1, misses: 3, freshHashes: 0))
        let sibling = directory.appendingPathComponent("replacement.bin")
        try replacement.write(to: sibling)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: sibling)
        let afterInode = try await cache.hash(of: file)
        #expect(afterInode == sha256Hex(replacement))
        #expect(await cache.statistics() == ModelHashCacheStatistics(hits: 1, misses: 4, freshHashes: 0))
        let moved = directory.appendingPathComponent("moved.bin")
        try FileManager.default.moveItem(at: file, to: moved)
        let afterPath = try await cache.hash(of: moved)
        #expect(afterPath == sha256Hex(replacement))
        #expect(await cache.statistics() == ModelHashCacheStatistics(hits: 1, misses: 5, freshHashes: 0))
    }

    @Test("Fresh hashes bypass the cache")
    func freshHash() async throws {
        let directory = try makeTempDirectory("fresh-hash")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("weights.bin")
        let data = Data("fresh hash bytes".utf8)
        try writeFile(data, to: file)
        let cache = ModelHashCache()
        _ = try await cache.hash(of: file)
        let fresh = try await cache.freshHash(of: file)
        #expect(fresh == sha256Hex(data))
        let stats = await cache.statistics()
        #expect(stats.misses == 1)
        #expect(stats.freshHashes == 1)
    }

    @Test("Hashing runs off the main thread even when requested from the main actor")
    @MainActor
    func hashingIsOffMainThread() async throws {
        let directory = try makeTempDirectory("main-hash")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("weights.bin")
        try writeFile(Data(repeating: 7, count: 65_536), to: file)
        let cache = ModelHashCache()
        _ = try await cache.hash(of: file)
        #expect(await cache.lastComputationRanOnMainThread() == false)
    }

    @Test("Missing files and directories are rejected")
    func missingAndDirectory() async throws {
        let directory = try makeTempDirectory("hash-missing")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ModelHashCache()
        do {
            _ = try await cache.hash(of: directory.appendingPathComponent("missing.bin"))
            Issue.record("missing file should throw")
        } catch let error as ModelLibraryError {
            guard case .missingFile = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        do {
            _ = try await cache.freshHash(of: directory)
            Issue.record("directory should throw")
        } catch let error as ModelLibraryError {
            guard case .missingFile = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
    }

    @Test("Fingerprint records path, device, inode, size and both time fields")
    func fingerprintFields() throws {
        let directory = try makeTempDirectory("fingerprint")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("weights.bin")
        let data = Data(repeating: 3, count: 17)
        try writeFile(data, to: file)
        let first = try ModelHashCache.fingerprint(of: file)
        let second = try ModelHashCache.fingerprint(of: file)
        #expect(first == second)
        #expect(first.path.hasSuffix("weights.bin"))
        #expect(first.size == 17)
        #expect(first.inode != 0)
        #expect(first.modificationSeconds != 0)
        #expect(first.modificationNanoseconds >= 0)
    }
}
