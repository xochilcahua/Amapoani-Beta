import CryptoKit
import Darwin
import Foundation

public struct ModelFileFingerprint: Hashable, Sendable {
    public var path: String
    public var device: UInt64
    public var inode: UInt64
    public var size: Int64
    public var modificationSeconds: Int64
    public var modificationNanoseconds: Int64

    public init(
        path: String,
        device: UInt64,
        inode: UInt64,
        size: Int64,
        modificationSeconds: Int64,
        modificationNanoseconds: Int64
    ) {
        self.path = path
        self.device = device
        self.inode = inode
        self.size = size
        self.modificationSeconds = modificationSeconds
        self.modificationNanoseconds = modificationNanoseconds
    }
}

public struct ModelHashCacheStatistics: Equatable, Sendable {
    public var hits: Int
    public var misses: Int
    public var freshHashes: Int

    public init(hits: Int = 0, misses: Int = 0, freshHashes: Int = 0) {
        self.hits = hits
        self.misses = misses
        self.freshHashes = freshHashes
    }
}

public actor ModelHashCache {
    private var entries: [ModelFileFingerprint: String] = [:]
    private var hits = 0
    private var misses = 0
    private var freshHashes = 0
    private var computedOnMainThread = false

    public init() {}

    public func statistics() -> ModelHashCacheStatistics {
        ModelHashCacheStatistics(hits: hits, misses: misses, freshHashes: freshHashes)
    }

    public func clear() {
        entries.removeAll()
        hits = 0
        misses = 0
        freshHashes = 0
        computedOnMainThread = false
    }

    public func lastComputationRanOnMainThread() -> Bool {
        computedOnMainThread
    }

    public func hash(of url: URL) async throws -> String {
        try Task.checkCancellation()
        let fingerprint = try Self.fingerprint(of: url)
        if let cached = entries[fingerprint] {
            hits += 1
            return cached
        }
        misses += 1
        let result = try await Self.compute(url)
        computedOnMainThread = result.onMainThread
        entries[fingerprint] = result.digest
        return result.digest
    }

    public func freshHash(of url: URL) async throws -> String {
        try Task.checkCancellation()
        let fingerprint = try Self.fingerprint(of: url)
        freshHashes += 1
        let result = try await Self.compute(url)
        computedOnMainThread = result.onMainThread
        entries[fingerprint] = result.digest
        return result.digest
    }

    public func freshGitBlobOid(of url: URL, size: Int64) async throws -> String {
        try Task.checkCancellation()
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let onMainThread = pthread_main_np() != 0
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = Insecure.SHA1()
            hasher.update(data: Data("blob \(size)\u{0}".utf8))
            var total: Int64 = 0
            while true {
                let count: Int = try autoreleasepool {
                    guard let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty else {
                        return 0
                    }
                    hasher.update(data: chunk)
                    return chunk.count
                }
                if count == 0 { break }
                total += Int64(count)
                try Task.checkCancellation()
            }
            guard total == size else {
                throw ModelLibraryError.checksumMismatch(path: url.lastPathComponent)
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            return ComputeResult(digest: digest, onMainThread: onMainThread)
        }
        let result = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        freshHashes += 1
        computedOnMainThread = result.onMainThread
        return result.digest
    }

    public static func fingerprint(of url: URL) throws -> ModelFileFingerprint {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        var info = stat()
        if stat(resolved.path, &info) != 0 {
            let code = errno
            if code == ENOENT {
                throw ModelLibraryError.missingFile(path: url.path)
            }
            throw ModelLibraryError.ioFailed(String(cString: strerror(code)))
        }
        if (info.st_mode & S_IFMT) != S_IFREG {
            throw ModelLibraryError.missingFile(path: url.path)
        }
        return ModelFileFingerprint(
            path: resolved.path,
            device: UInt64(info.st_dev),
            inode: UInt64(info.st_ino),
            size: Int64(info.st_size),
            modificationSeconds: Int64(info.st_mtimespec.tv_sec),
            modificationNanoseconds: Int64(info.st_mtimespec.tv_nsec))
    }

    private struct ComputeResult: Sendable {
        let digest: String
        let onMainThread: Bool
    }

    private static func compute(_ url: URL) async throws -> ComputeResult {
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let onMainThread = pthread_main_np() != 0
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = SHA256()
            while true {
                let hasMore: Bool = try autoreleasepool {
                    guard let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty else {
                        return false
                    }
                    hasher.update(data: chunk)
                    return true
                }
                if !hasMore { break }
                try Task.checkCancellation()
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            return ComputeResult(digest: digest, onMainThread: onMainThread)
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
