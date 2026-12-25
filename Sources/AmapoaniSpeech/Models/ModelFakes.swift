import Foundation

public actor FakeModelLibrary: ModelLibraryControlling {
    private var currentStates: [ModelCapability: ModelState]
    private var builds: [ModelCapability: String]
    private let root: URL
    private var continuations: [UUID: AsyncStream<(ModelCapability, ModelState)>.Continuation] = [:]
    public var preparationError: ModelLibraryError?
    public var preparedBuildValue: String?
    public private(set) var prepareCalls: [ModelCapability] = []
    public private(set) var removeCalls: [ModelCapability] = []
    public private(set) var refreshCalls: [ModelCapability] = []
    public var diskUsageValues: [ModelCapability: Int64] = [:]
    private var searchLocations: [URL] = []

    public init(
        root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("fake-model-library"),
        states: [ModelCapability: ModelState] = [:],
        builds: [ModelCapability: String] = [:]
    ) {
        self.root = root
        self.currentStates = states
        self.builds = builds
        for capability in ModelCapability.allCases where currentStates[capability] == nil {
            currentStates[capability] = .missing
        }
    }

    public func state(for capability: ModelCapability) -> ModelState {
        currentStates[capability] ?? .missing
    }

    public func updates() -> AsyncStream<(ModelCapability, ModelState)> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: (ModelCapability, ModelState).self)
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.dropContinuation(id) }
        }
        return stream
    }

    private func dropContinuation(_ id: UUID) {
        continuations[id] = nil
    }

    public func setState(_ state: ModelState, for capability: ModelCapability) {
        currentStates[capability] = state
        for continuation in continuations.values {
            continuation.yield((capability, state))
        }
    }

    public func refresh(_ capability: ModelCapability) async -> ModelState {
        refreshCalls.append(capability)
        return currentStates[capability] ?? .missing
    }

    @discardableResult
    public func prepare(
        _ capability: ModelCapability,
        using preparer: @escaping ModelPreparer
    ) async throws -> ModelState {
        prepareCalls.append(capability)
        setState(.preparing, for: capability)
        if let preparationError {
            setState(.failed(reason: preparationError.errorDescription ?? "Preparation failed."), for: capability)
            throw preparationError
        }
        do {
            try await preparer(capability, assetDirectory(for: capability))
        } catch {
            let failure = ModelLibraryError.preparationFailed(error.localizedDescription)
            setState(.failed(reason: failure.errorDescription ?? "Preparation failed."), for: capability)
            throw failure
        }
        builds[capability] = preparedBuildValue ?? "test-build"
        setState(.ready, for: capability)
        return .ready
    }

    public func remove(_ capability: ModelCapability) async throws {
        removeCalls.append(capability)
        builds[capability] = nil
        setState(.missing, for: capability)
    }

    public func preparedBuild(for capability: ModelCapability) async -> String? {
        builds[capability]
    }

    public func notice(for capability: ModelCapability) async -> String? {
        nil
    }

    public nonisolated func assetDirectory(for capability: ModelCapability) -> URL {
        root.appendingPathComponent(capability.folderName, isDirectory: true)
    }

    public func diskUsage(for capability: ModelCapability) -> Int64 {
        diskUsageValues[capability] ?? 0
    }

    public func updateSearchLocations(_ locations: [URL]) {
        searchLocations = locations
    }

    public func currentSearchLocations() -> [URL] {
        searchLocations
    }
}
