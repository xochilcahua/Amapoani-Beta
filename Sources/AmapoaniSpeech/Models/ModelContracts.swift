import CoreML
import Foundation

public enum ModelCapability: String, Codable, Sendable, CaseIterable, Hashable {
    case reading
    case dictation

    public var label: String {
        switch self {
        case .reading: return "Kokoro v3"
        case .dictation: return "Parakeet Ultra"
        }
    }

    public var folderName: String {
        switch self {
        case .reading: return "ahampo-kokoro-v3"
        case .dictation: return "ahampo-parakeet-ultra"
        }
    }
}

public enum ModelState: Equatable, Sendable {
    case missing
    case downloading(received: Int64, expected: Int64)
    case verifying
    case preparing
    case ready
    case failed(reason: String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var failureReason: String? {
        if case .failed(let reason) = self { return reason }
        return nil
    }
}

public enum ModelHashKind: String, Codable, Sendable, Hashable {
    case sha256
    case gitBlobOid
}

public struct ModelFile: Codable, Sendable, Equatable, Hashable {
    public var remotePath: String
    public var localPath: String
    public var revision: String
    public var size: Int64
    public var hashKind: ModelHashKind
    public var hashValue: String
    public var gitObjectID: String
    public var lfsObjectID: String?

    public init(
        remotePath: String,
        localPath: String,
        revision: String,
        size: Int64,
        hashKind: ModelHashKind,
        hashValue: String,
        gitObjectID: String,
        lfsObjectID: String? = nil
    ) {
        self.remotePath = remotePath
        self.localPath = localPath
        self.revision = revision
        self.size = size
        self.hashKind = hashKind
        self.hashValue = hashValue
        self.gitObjectID = gitObjectID
        self.lfsObjectID = lfsObjectID
    }

    public var sha256: String? {
        hashKind == .sha256 ? hashValue : nil
    }

    public var gitBlobOid: String? {
        hashKind == .gitBlobOid ? hashValue : nil
    }
}

public struct ModelAssetSet: Sendable, Equatable {
    public var capability: ModelCapability
    public var repository: String
    public var files: [ModelFile]

    public init(capability: ModelCapability, repository: String, files: [ModelFile]) {
        self.capability = capability
        self.repository = repository
        self.files = files
    }

    public var totalBytes: Int64 {
        files.reduce(0) { $0 + $1.size }
    }
}

public typealias ModelPreparer = @Sendable (ModelCapability, URL) async throws -> Void

public enum ModelLibraryError: Error, LocalizedError, Equatable, Sendable {
    case notImplemented
    case insufficientSpace(required: Int64, available: Int64)
    case downloadFailed(path: String, detail: String)
    case checksumMismatch(path: String)
    case missingFile(path: String)
    case fileConflict(path: String)
    case preparationFailed(String)
    case compilationFailed(path: String, detail: String)
    case voiceConversionFailed(path: String, detail: String)
    case busy(ModelCapability)
    case receiptUnreadable(String)
    case invalidReceiptPath(String)
    case notFound(path: String)
    case diskFull(path: String)
    case noConnection(path: String)
    case unexpectedPage(path: String)
    case rangeNotSatisfiable(path: String)
    case symbolicLink(path: String)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notImplemented:
            return "This model library operation is not available yet."
        case .insufficientSpace(let required, let available):
            return
                "Not enough free disk space: need \(Self.megabytes(required)) MB, \(Self.megabytes(available)) MB available. Free some space and try again."
        case .downloadFailed(let path, let detail):
            return "Downloading \(path) failed: \(detail). Check your connection and Try again."
        case .checksumMismatch(let path):
            return "The downloaded file \(path) did not match its checksum. Try again."
        case .missingFile(let path):
            return "Missing model file \(path). Try again."
        case .fileConflict(let path):
            return "\(path) is occupied by a file this library did not install. Move it and try again."
        case .preparationFailed(let message):
            return "First-time preparation failed: \(message). Try again."
        case .compilationFailed(let path, let detail):
            return "Compiling \(path) failed: \(detail). Try again."
        case .voiceConversionFailed(let path, let detail):
            return "Converting voice \(path) failed: \(detail). Try again."
        case .busy(let capability):
            return
                "\(capability.label) is busy. Wait for the current task to finish and try again."
        case .receiptUnreadable(let path):
            return
                "The model receipt at \(path) could not be read, so nothing was removed. Remove that folder and try again."
        case .invalidReceiptPath(let path):
            return "The model receipt contains an unsafe path (\(path)); nothing was removed."
        case .notFound(let path):
            return "The model file \(path) was not found on the server (HTTP 404). Check the setup and Try again."
        case .diskFull(let path):
            return "The disk is full while writing \(path). Free some space and Try again."
        case .noConnection(let path):
            return "Could not reach the server for \(path). Check your connection and Try again."
        case .unexpectedPage(let path):
            return "The server returned an unexpected page instead of \(path). Try again."
        case .rangeNotSatisfiable(let path):
            return "The server rejected the partial download of \(path). Try again."
        case .symbolicLink(let path):
            return "\(path) is a symbolic link; refusing to write through it. Remove the link and Try again."
        case .ioFailed(let message):
            return "The model library could not write its files: \(message). Check disk permissions and free space, then try again."
        }
    }

    private static func megabytes(_ bytes: Int64) -> Int64 {
        max(0, bytes + 1_048_575) / 1_048_576
    }
}

public struct ModelLibraryConfiguration: Sendable {
    public var modelRoot: URL
    public var searchLocations: [URL]
    public var baseURL: URL
    public var fluidAudioCaches: [URL]
    public var huggingFaceCaches: [URL]

    public init(
        modelRoot: URL? = nil,
        searchLocations: [URL] = [],
        baseURL: URL = ModelLibraryConfiguration.defaultBaseURL,
        fluidAudioCaches: [URL]? = nil,
        huggingFaceCaches: [URL]? = nil
    ) {
        self.modelRoot = modelRoot ?? Self.defaultModelRoot
        self.searchLocations = searchLocations
        self.baseURL = baseURL
        self.fluidAudioCaches = fluidAudioCaches ?? Self.defaultFluidAudioCaches
        self.huggingFaceCaches = huggingFaceCaches ?? Self.defaultHuggingFaceCaches
    }

    public static let defaultBaseURL = URL(string: "https://huggingface.co")!

    public static var defaultModelRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Local Speech Models", isDirectory: true)
    }

    public static var defaultFluidAudioCaches: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".cache/fluidaudio/Models", isDirectory: true),
            home.appendingPathComponent("Library/Application Support/FluidAudio/Models", isDirectory: true),
        ]
    }

    public static var defaultHuggingFaceCaches: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".cache/huggingface/hub", isDirectory: true),
            home.appendingPathComponent("Library/Caches/huggingface/hub", isDirectory: true),
        ]
    }
}

public protocol ModelLibraryControlling: Sendable {
    func state(for capability: ModelCapability) async -> ModelState
    func updates() async -> AsyncStream<(ModelCapability, ModelState)>
    func refresh(_ capability: ModelCapability) async -> ModelState
    @discardableResult
    func prepare(_ capability: ModelCapability, using preparer: @escaping ModelPreparer) async throws
        -> ModelState
    func remove(_ capability: ModelCapability) async throws
    func preparedBuild(for capability: ModelCapability) async -> String?
    func notice(for capability: ModelCapability) async -> String?
    func assetDirectory(for capability: ModelCapability) -> URL
    func diskUsage(for capability: ModelCapability) async -> Int64
    func updateSearchLocations(_ locations: [URL]) async
    func currentSearchLocations() async -> [URL]
}

struct ModelLibraryEnvironment: Sendable {
    var freeSpace: @Sendable (URL) -> Int64?
    var osBuild: @Sendable () -> String
    var macOSMajorVersion: @Sendable () -> Int
    var onSessionInvalidated: @Sendable () -> Void
    var compileModel: @Sendable (URL) async throws -> URL
    var loadCompiledModel: @Sendable (URL) async throws -> Void
    var crashPoint: @Sendable (String) throws -> Void
    var sleep: @Sendable (TimeInterval) async throws -> Void

    init(
        freeSpace: @escaping @Sendable (URL) -> Int64? = ModelLibraryEnvironment.defaultFreeSpace,
        osBuild: @escaping @Sendable () -> String = { ProcessInfo.processInfo.operatingSystemVersionString },
        macOSMajorVersion: @escaping @Sendable () -> Int = {
            ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        },
        onSessionInvalidated: @escaping @Sendable () -> Void = {},
        compileModel: @escaping @Sendable (URL) async throws -> URL = ModelLibraryEnvironment.defaultCompileModel,
        loadCompiledModel: @escaping @Sendable (URL) async throws -> Void = ModelLibraryEnvironment.defaultLoadCompiledModel,
        crashPoint: @escaping @Sendable (String) throws -> Void = { _ in },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = ModelLibraryEnvironment.defaultSleep
    ) {
        self.freeSpace = freeSpace
        self.osBuild = osBuild
        self.macOSMajorVersion = macOSMajorVersion
        self.onSessionInvalidated = onSessionInvalidated
        self.compileModel = compileModel
        self.loadCompiledModel = loadCompiledModel
        self.crashPoint = crashPoint
        self.sleep = sleep
    }

    static func defaultSleep(_ seconds: TimeInterval) async throws {
        guard seconds > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    static func defaultCompileModel(_ package: URL) async throws -> URL {
        try await Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try MLModel.compileModel(at: package)
        }.value
    }

    static func defaultLoadCompiledModel(_ compiled: URL) async throws -> Void {
        try await Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuOnly
            _ = try MLModel(contentsOf: compiled, configuration: configuration)
        }.value
    }

    static func defaultFreeSpace(at url: URL) -> Int64? {
        var probe = url
        let fm = FileManager.default
        while !fm.fileExists(atPath: probe.path), probe.path != "/" {
            probe.deleteLastPathComponent()
        }
        guard let values = try? probe.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
        ]) else { return nil }
        if let important = values.volumeAvailableCapacityForImportantUsage {
            return Int64(important)
        }
        if let capacity = values.volumeAvailableCapacity {
            return Int64(capacity)
        }
        return nil
    }
}
