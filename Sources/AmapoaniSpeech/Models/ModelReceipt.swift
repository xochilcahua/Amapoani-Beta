import CryptoKit
import Darwin
import Foundation

struct ModelReceipt: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var path: String
        var size: Int64
        var sha256: String
    }

    struct VerifiedEntry: Codable, Equatable, Sendable {
        var path: String
        var size: Int64
        var modificationSeconds: Int64
        var modificationNanoseconds: Int64
        var inode: UInt64
        var device: UInt64
    }

    struct Pending: Codable, Equatable, Sendable {
        var stagingPath: String
        var destinationPath: String
        var stagingIsDirectory: Bool
        var backupPath: String?
        var intendedEntries: [Entry]
        var previousFiles: [Entry]
        var finalFiles: [Entry]
    }

    static let fileName = ".receipt.json"

    var capability: ModelCapability
    var files: [Entry]
    var preparedBuild: String?
    var catalogFingerprint: String?
    var pending: Pending?
    var macOSMajorVersion: Int?
    var verified: [VerifiedEntry]?

    init(
        capability: ModelCapability,
        files: [Entry] = [],
        preparedBuild: String? = nil,
        catalogFingerprint: String? = nil,
        pending: Pending? = nil,
        macOSMajorVersion: Int? = nil,
        verified: [VerifiedEntry]? = nil
    ) {
        self.capability = capability
        self.files = files
        self.preparedBuild = preparedBuild
        self.catalogFingerprint = catalogFingerprint
        self.pending = pending
        self.macOSMajorVersion = macOSMajorVersion
        self.verified = verified
    }

    func entry(for path: String) -> Entry? {
        files.first { $0.path == path }
    }

    mutating func upsert(_ entry: Entry) {
        if let index = files.firstIndex(where: { $0.path == entry.path }) {
            files[index] = entry
        } else {
            files.append(entry)
            files.sort { $0.path < $1.path }
        }
    }

    mutating func remove(path: String) {
        files.removeAll { $0.path == path }
    }

    static func fingerprint(of set: ModelAssetSet) -> String {
        var hasher = SHA256()
        for file in set.files.sorted(by: { $0.localPath < $1.localPath }) {
            let line =
                "\(file.remotePath)\u{0}\(file.localPath)\u{0}\(file.revision)\u{0}\(file.size)\u{0}\(file.hashKind.rawValue)\u{0}\(file.hashValue)\u{0}\(file.gitObjectID)\u{0}\(file.lfsObjectID ?? "")\n"
            hasher.update(data: Data(line.utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func load(
        from directory: URL,
        capability: ModelCapability
    ) throws -> ModelReceipt? {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ModelLibraryError.receiptUnreadable(url.path)
        }
        let receipt: ModelReceipt
        do {
            receipt = try JSONDecoder().decode(ModelReceipt.self, from: data)
        } catch {
            throw ModelLibraryError.receiptUnreadable(url.path)
        }
        guard receipt.capability == capability else {
            throw ModelLibraryError.receiptUnreadable(url.path)
        }
        for entry in receipt.files {
            try validateRelativePath(entry.path)
        }
        if let pending = receipt.pending {
            try validateRelativePath(pending.stagingPath)
            try validateRelativePath(pending.destinationPath)
            if let backup = pending.backupPath {
                try validateRelativePath(backup)
            }
            for entry in pending.intendedEntries {
                try validateRelativePath(entry.path)
            }
            for entry in pending.previousFiles {
                try validateRelativePath(entry.path)
            }
            for entry in pending.finalFiles {
                try validateRelativePath(entry.path)
            }
        }
        return receipt
    }

    func save(to directory: URL) throws {
        let url = directory.appendingPathComponent(Self.fileName)
        do {
            try ModelPathSafety.ensureDirectoryNotSymlink(directory)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try ModelPathSafety.ensureNoSymlink(path: url, root: directory)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(self)
            try data.write(to: url, options: .atomic)
        } catch let error as ModelLibraryError {
            throw error
        } catch {
            if Self.isDiskFull(error) {
                throw ModelLibraryError.diskFull(path: Self.fileName)
            }
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
    }

    static func isDiskFull(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return isDiskFull(underlying)
        }
        return false
    }

    static func validateRelativePath(_ path: String) throws {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else {
            throw ModelLibraryError.invalidReceiptPath(path)
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ModelLibraryError.invalidReceiptPath(path)
        }
    }
}

extension ModelLibraryError {
    static func safeURL(for relativePath: String, in directory: URL) throws -> URL {
        try ModelReceipt.validateRelativePath(relativePath)
        let base = directory.standardizedFileURL
        let candidate = base.appendingPathComponent(relativePath).standardizedFileURL
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard candidate.path.hasPrefix(prefix) else {
            throw ModelLibraryError.invalidReceiptPath(relativePath)
        }
        let resolvedBase = base.resolvingSymlinksInPath().standardizedFileURL
        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        let resolvedPrefix = resolvedBase.path.hasSuffix("/") ? resolvedBase.path : resolvedBase.path + "/"
        guard resolvedCandidate.path.hasPrefix(resolvedPrefix) else {
            throw ModelLibraryError.invalidReceiptPath(relativePath)
        }
        try ModelPathSafety.ensureNoSymlink(path: candidate, root: base)
        return candidate
    }
}
