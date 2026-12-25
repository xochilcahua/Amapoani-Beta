import CryptoKit
import Darwin
import Foundation

public actor ModelLibrary: ModelLibraryControlling {
    public nonisolated let configuration: ModelLibraryConfiguration
    private let catalogs: [ModelCapability: ModelAssetSet]?
    private let environment: ModelLibraryEnvironment
    private var searchLocations: [URL]
    private var currentStates: [ModelCapability: ModelState]
    private var notices: [ModelCapability: String] = [:]
    private var continuations: [UUID: AsyncStream<(ModelCapability, ModelState)>.Continuation] = [:]
    private var active: [ModelCapability: ActiveOperation] = [:]
    private var verifiedInProcess: Set<ModelCapability> = []
    private var backgroundVerifications: [ModelCapability: Task<Void, Never>] = [:]
    public nonisolated let hashCache: ModelHashCache

    private struct ActiveOperation {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<ModelState, Error>]
    }

    private struct SourceGroup {
        let sourcePath: String
        let compiledPath: String
        let files: [ModelFile]
    }

    private struct VoiceGroup {
        let source: ModelFile
        let outputPath: String
        let name: String
    }

    private struct IndexSpec {
        let localPath: String
        let data: Data
    }

    private struct WorkItem {
        let file: ModelFile
        let destination: URL
        let partialRelative: String
        let partialURL: URL
        let partialBytes: Int64
    }

    public init(configuration: ModelLibraryConfiguration = ModelLibraryConfiguration()) {
        self.init(
            configuration: configuration,
            catalogs: nil,
            environment: ModelLibraryEnvironment(),
            hashCache: ModelHashCache())
    }

    init(
        configuration: ModelLibraryConfiguration,
        catalogs: [ModelCapability: ModelAssetSet]?,
        environment: ModelLibraryEnvironment,
        hashCache: ModelHashCache = ModelHashCache()
    ) {
        self.configuration = configuration
        self.catalogs = catalogs
        self.environment = environment
        self.searchLocations = configuration.searchLocations
        self.hashCache = hashCache
        self.currentStates = Dictionary(
            uniqueKeysWithValues: ModelCapability.allCases.map { ($0, .missing) })
    }

    func assetSet(for capability: ModelCapability) -> ModelAssetSet {
        if let catalogs {
            return catalogs[capability]
                ?? ModelAssetSet(capability: capability, repository: "", files: [])
        }
        switch capability {
        case .reading:
            return ModelCatalog.reading(macOSMajorVersion: environment.macOSMajorVersion())
        case .dictation:
            return ModelCatalog.dictation
        }
    }

    public func state(for capability: ModelCapability) -> ModelState {
        currentStates[capability] ?? .missing
    }

    public func updates() -> AsyncStream<(ModelCapability, ModelState)> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: (ModelCapability, ModelState).self)
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.dropContinuation(id) }
        }
        return stream
    }

    private func dropContinuation(_ id: UUID) {
        continuations[id] = nil
    }

    private func setState(_ state: ModelState, for capability: ModelCapability) {
        currentStates[capability] = state
        for continuation in continuations.values {
            continuation.yield((capability, state))
        }
    }

    public func refresh(_ capability: ModelCapability) async -> ModelState {
        if active[capability] != nil {
            return currentStates[capability] ?? .missing
        }
        let set = assetSet(for: capability)
        let directory = assetDirectory(for: capability)
        let result: ModelState
        do {
            let lockFD = try await acquireCapabilityLock(capability)
            defer { ModelFileLock.release(lockFD) }
            try await reconcilePending(capability, directory: directory)
            guard let receipt = try ModelReceipt.load(from: directory, capability: capability),
                receipt.catalogFingerprint == ModelReceipt.fingerprint(of: set),
                receipt.preparedBuild == environment.osBuild()
            else {
                result = .missing
                setState(result, for: capability)
                return result
            }
            let groups = sourceGroups(in: set)
            let voices = voiceGroups(in: set)
            let specs = try indexSpecs(in: set)
            if try await allCatalogSatisfied(
                set: set, groups: groups, voices: voices, specs: specs,
                receipt: receipt, directory: directory, requireOwned: true)
            {
                result = .ready
            } else {
                result = .missing
            }
        } catch {
            result = .missing
        }
        setState(result, for: capability)
        return result
    }

    @discardableResult
    public func prepare(
        _ capability: ModelCapability,
        using preparer: @escaping ModelPreparer
    ) async throws -> ModelState {
        try Task.checkCancellation()
        let operation = operationFor(capability, preparer: preparer)
        let token = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard var record = active[capability], record.id == operation.id else {
                    continuation.resume(returning: currentStates[capability] ?? .missing)
                    return
                }
                record.waiters[token] = continuation
                active[capability] = record
                if Task.isCancelled {
                    cancelWaiter(capability: capability, id: operation.id, token: token)
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(capability: capability, id: operation.id, token: token) }
        }
    }

    private func operationFor(
        _ capability: ModelCapability,
        preparer: @escaping ModelPreparer
    ) -> ActiveOperation {
        if let existing = active[capability] {
            return existing
        }
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            let outcome: Result<ModelState, Error>
            do {
                outcome = .success(try await self.execute(capability, id: id, preparer: preparer))
            } catch {
                outcome = .failure(error)
            }
            await self.completeOperation(capability: capability, id: id, outcome: outcome)
        }
        let operation = ActiveOperation(id: id, task: task, waiters: [:])
        active[capability] = operation
        return operation
    }

    private func cancelWaiter(capability: ModelCapability, id: UUID, token: UUID) {
        guard var record = active[capability], record.id == id,
            let continuation = record.waiters.removeValue(forKey: token)
        else { return }
        active[capability] = record
        continuation.resume(throwing: CancellationError())
        if record.waiters.isEmpty {
            record.task.cancel()
        }
    }

    private func completeOperation(
        capability: ModelCapability,
        id: UUID,
        outcome: Result<ModelState, Error>
    ) {
        guard let record = active[capability], record.id == id else { return }
        active[capability] = nil
        for continuation in record.waiters.values {
            continuation.resume(with: outcome)
        }
    }

    public func remove(_ capability: ModelCapability) async throws {
        if active[capability] != nil {
            throw ModelLibraryError.busy(capability)
        }
        verifiedInProcess.remove(capability)
        let directory = assetDirectory(for: capability)
        let lockFD = try await acquireCapabilityLock(capability)
        defer { ModelFileLock.release(lockFD) }
        try validateOwnDirectory(directory, capability: capability)
        try await reconcilePending(capability, directory: directory)
        guard let receipt = try ModelReceipt.load(from: directory, capability: capability) else {
            try purgeOwnStaging(directory: directory)
            setState(.missing, for: capability)
            return
        }
        var urls: [URL] = []
        for entry in receipt.files {
            let url = try ModelLibraryError.safeURL(for: entry.path, in: directory)
            if FileManager.default.fileExists(atPath: url.path) {
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                if attributes?[.type] as? FileAttributeType == .typeDirectory {
                    throw ModelLibraryError.invalidReceiptPath(entry.path)
                }
            }
            urls.append(url)
        }
        for url in urls {
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
            } catch {
                throw ModelLibraryError.ioFailed(error.localizedDescription)
            }
        }
        try purgeOwnStaging(directory: directory)
        let receiptURL = directory.appendingPathComponent(ModelReceipt.fileName)
        do {
            if FileManager.default.fileExists(atPath: receiptURL.path) {
                try FileManager.default.removeItem(at: receiptURL)
            }
        } catch {
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
        setState(.missing, for: capability)
    }

    public func preparedBuild(for capability: ModelCapability) async -> String? {
        let directory = assetDirectory(for: capability)
        guard let receipt = try? ModelReceipt.load(from: directory, capability: capability) else {
            return nil
        }
        return receipt.preparedBuild
    }

    public func notice(for capability: ModelCapability) async -> String? {
        notices[capability]
    }

    public func diskUsage(for capability: ModelCapability) -> Int64 {
        let directory = assetDirectory(for: capability)
        guard FileManager.default.fileExists(atPath: directory.path) else { return 0 }
        return directorySize(at: directory)
    }

    public func updateSearchLocations(_ locations: [URL]) {
        var seen = Set<String>()
        searchLocations = locations.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    public func currentSearchLocations() -> [URL] {
        searchLocations
    }

    public nonisolated func assetDirectory(for capability: ModelCapability) -> URL {
        configuration.modelRoot.appendingPathComponent(capability.folderName, isDirectory: true)
    }

    private func reportProgress(
        capability: ModelCapability,
        id: UUID,
        received: Int64,
        expected: Int64
    ) {
        guard let record = active[capability], record.id == id else { return }
        guard case .downloading(let current, let currentExpected) = currentStates[capability]
        else { return }
        let clamped = max(current, min(received, expected))
        if clamped != current || currentExpected != expected {
            setState(.downloading(received: clamped, expected: expected), for: capability)
        }
    }

    private func execute(
        _ capability: ModelCapability,
        id: UUID,
        preparer: @escaping ModelPreparer
    ) async throws -> ModelState {
        do {
            let lockFD = try await acquireCapabilityLock(capability)
            defer { ModelFileLock.release(lockFD) }
            return try await runPrepare(capability, id: id, preparer: preparer)
        } catch is CancellationError {
            let message: String
            switch currentStates[capability] ?? .missing {
            case .preparing:
                message = "Preparation was cancelled. Try again."
            case .verifying:
                message = "Verification was cancelled. Try again."
            default:
                message = "The download was cancelled. Try again to resume."
            }
            setState(.failed(reason: message), for: capability)
            throw CancellationError()
        } catch let error as ModelLibraryError {
            setState(
                .failed(reason: error.errorDescription ?? "Model setup failed. Try again."),
                for: capability)
            throw error
        } catch {
            let failure = ModelLibraryError.ioFailed(error.localizedDescription)
            setState(
                .failed(reason: failure.errorDescription ?? "Model setup failed. Try again."),
                for: capability)
            throw failure
        }
    }

    private func sourceGroups(in set: ModelAssetSet) -> [SourceGroup] {
        var grouped: [String: [ModelFile]] = [:]
        for file in set.files {
            guard let range = file.localPath.range(of: ".mlpackage/") else { continue }
            let sourcePath = String(file.localPath[..<range.lowerBound]) + ".mlpackage"
            grouped[sourcePath, default: []].append(file)
        }
        return grouped.keys.sorted().map { sourcePath in
            let compiledPath =
                String(sourcePath.dropLast(".mlpackage".count)) + ".mlmodelc"
            return SourceGroup(
                sourcePath: sourcePath,
                compiledPath: compiledPath,
                files: grouped[sourcePath]!.sorted { $0.localPath < $1.localPath })
        }
    }

    private func voiceGroups(in set: ModelAssetSet) -> [VoiceGroup] {
        var result: [VoiceGroup] = []
        for file in set.files {
            guard file.localPath.hasSuffix(".json"), file.localPath.contains("/voices/"),
                file.remotePath.hasPrefix("voices/")
            else { continue }
            let name = String(file.localPath.split(separator: "/").last!.dropLast(".json".count))
            let outputPath = String(file.localPath.dropLast(".json".count)) + ".bin"
            result.append(VoiceGroup(source: file, outputPath: outputPath, name: name))
        }
        return result.sorted { $0.outputPath < $1.outputPath }
    }

    private func indexSpecs(in set: ModelAssetSet) throws -> [IndexSpec] {
        guard
            let manifest = set.files.first(where: {
                $0.localPath.hasSuffix("/manifest.json")
                    && $0.revision == ModelCatalog.kokoroV3Revision
            })
        else { return [] }
        let anchor = String(manifest.localPath.dropLast("/manifest.json".count))
        let baseEntries = set.files.filter {
            $0.revision == ModelCatalog.kokoroBaseRevision
                && $0.remotePath.hasPrefix("ANE/")
                && $0.localPath.hasPrefix(anchor + "/base/")
        }.sorted { $0.remotePath < $1.remotePath }
        let vocoderEntries = set.files.filter {
            $0.revision == ModelCatalog.kokoroVocoderRevision
                && $0.remotePath.hasPrefix("ANE/KokoroVocoder_v2.mlmodelc/")
        }.sorted { $0.remotePath < $1.remotePath }
        guard !baseEntries.isEmpty, !vocoderEntries.isEmpty else { return [] }
        func encode(_ entries: [ModelFile]) throws -> Data {
            let objects: [[String: Any]] = entries.map { file in
                var object: [String: Any] = [
                    "type": "file",
                    "path": file.remotePath,
                    "oid": file.gitObjectID,
                    "size": file.size,
                ]
                if let lfs = file.lfsObjectID {
                    object["lfs"] = ["oid": lfs]
                }
                return object
            }
            return try JSONSerialization.data(withJSONObject: objects, options: [.sortedKeys])
        }
        return [
            IndexSpec(localPath: anchor + "/base-index-v3.json", data: try encode(baseEntries)),
            IndexSpec(
                localPath: anchor + "/vocoder-v2-index-v3.json",
                data: try encode(vocoderEntries)),
        ]
    }

    private func validateOwnDirectory(_ directory: URL, capability: ModelCapability) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return }
        let attributes = try? fm.attributesOfItem(atPath: directory.path)
        guard attributes?[.type] as? FileAttributeType == .typeDirectory else {
            throw ModelLibraryError.fileConflict(path: capability.folderName)
        }
        let parentResolved = configuration.modelRoot.resolvingSymlinksInPath().standardizedFileURL
        let expected = parentResolved.appendingPathComponent(capability.folderName).standardizedFileURL
        let actual = directory.resolvingSymlinksInPath().standardizedFileURL
        guard actual == expected else {
            throw ModelLibraryError.fileConflict(path: capability.folderName)
        }
    }

    private func acquireCapabilityLock(_ capability: ModelCapability) async throws -> Int32 {
        let directory = assetDirectory(for: capability)
        try validateOwnDirectory(directory, capability: capability)
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try ModelPathSafety.ensureDirectoryNotSymlink(directory)
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw ModelLibraryError.ioFailed(error.localizedDescription)
            }
            try validateOwnDirectory(directory, capability: capability)
        }
        let lockURL = directory.appendingPathComponent(".lock")
        try ModelPathSafety.ensureNoSymlink(path: lockURL, root: directory)
        return try await ModelFileLock.acquire(at: lockURL)
    }

    private func fileSize(at url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let size = attributes[.size] as? NSNumber
        else { return -1 }
        return size.int64Value
    }

    private func isRegularFile(at url: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let type = attributes[.type] as? FileAttributeType
        else { return false }
        return type == .typeRegular
    }

    private func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        else { return 0 }
        var total: Int64 = 0
        for case let item as URL in enumerator {
            guard isRegularFile(at: item) else { continue }
            total += max(0, fileSize(at: item))
        }
        return total
    }

    private func fileIdentity(
        at url: URL,
        relativePath: String
    ) -> ModelReceipt.VerifiedEntry? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return ModelReceipt.VerifiedEntry(
            path: relativePath,
            size: Int64(info.st_size),
            modificationSeconds: Int64(info.st_mtimespec.tv_sec),
            modificationNanoseconds: Int64(info.st_mtimespec.tv_nsec),
            inode: UInt64(info.st_ino),
            device: UInt64(info.st_dev))
    }

    private func indexDataMatches(_ data: Data, _ expected: Data) -> Bool {
        guard let actualObject = try? JSONSerialization.jsonObject(with: data),
            let expectedObject = try? JSONSerialization.jsonObject(with: expected),
            let actual = actualObject as? NSArray,
            let wanted = expectedObject as? NSArray
        else { return false }
        return actual == wanted
    }

    private func indexFileMatches(_ spec: IndexSpec, at url: URL) -> Bool {
        guard isRegularFile(at: url), let data = try? Data(contentsOf: url) else { return false }
        return indexDataMatches(data, spec.data)
    }

    private func quickVerified(
        specs: [IndexSpec],
        receipt: inout ModelReceipt,
        directory: URL
    ) async throws -> Bool {
        guard let recorded = receipt.verified else { return false }
        guard Set(recorded.map(\.path)) == Set(receipt.files.map(\.path)) else { return false }
        var updated = recorded
        var changed = false
        for (index, entry) in recorded.enumerated() {
            let url = directory.appendingPathComponent(entry.path)
            guard let current = fileIdentity(at: url, relativePath: entry.path) else {
                return false
            }
            if current == entry { continue }
            if let spec = specs.first(where: { $0.localPath == entry.path }),
                let data = try? Data(contentsOf: url),
                indexDataMatches(data, spec.data)
            {
                updated[index] = current
                changed = true
                continue
            }
            return false
        }
        if changed {
            receipt.verified = updated
            try receipt.save(to: directory)
        }
        return true
    }

    private func pruneMissingSubstitutedEntries(
        receipt: inout ModelReceipt,
        groups: [SourceGroup],
        voices: [VoiceGroup],
        directory: URL
    ) {
        let groupPaths = Set(groups.flatMap { $0.files.map(\.localPath) })
        let voicePaths = Set(voices.map { $0.source.localPath })
        receipt.files.removeAll { entry in
            let url = directory.appendingPathComponent(entry.path)
            guard !FileManager.default.fileExists(atPath: url.path) else { return false }
            return groupPaths.contains(entry.path) || voicePaths.contains(entry.path)
        }
    }

    private func recordVerifiedEntries(
        receipt: inout ModelReceipt,
        directory: URL
    ) throws {
        var entries: [ModelReceipt.VerifiedEntry] = []
        for entry in receipt.files {
            let url = directory.appendingPathComponent(entry.path)
            guard let identity = fileIdentity(at: url, relativePath: entry.path) else {
                throw ModelLibraryError.missingFile(path: entry.path)
            }
            entries.append(identity)
        }
        entries.sort { $0.path < $1.path }
        receipt.verified = entries
    }

    private func receiptContentsMatch(
        _ receipt: ModelReceipt,
        specs: [IndexSpec],
        directory: URL
    ) async throws -> String? {
        let specPaths = Set(specs.map(\.localPath))
        for entry in receipt.files where !specPaths.contains(entry.path) {
            let url = directory.appendingPathComponent(entry.path)
            guard isRegularFile(at: url), fileSize(at: url) == entry.size,
                try await hashCache.freshHash(of: url) == entry.sha256
            else { return entry.path }
        }
        for spec in specs {
            let url = directory.appendingPathComponent(spec.localPath)
            guard isRegularFile(at: url), let data = try? Data(contentsOf: url),
                indexDataMatches(data, spec.data)
            else { return spec.localPath }
        }
        return nil
    }

    private func scheduleVerification(
        capability: ModelCapability,
        receipt: ModelReceipt,
        specs: [IndexSpec],
        directory: URL
    ) {
        guard backgroundVerifications[capability] == nil else { return }
        backgroundVerifications[capability] = Task { [weak self] in
            guard let self else { return }
            await self.runVerification(
                capability: capability, receipt: receipt, specs: specs, directory: directory)
        }
    }

    private func runVerification(
        capability: ModelCapability,
        receipt: ModelReceipt,
        specs: [IndexSpec],
        directory: URL
    ) async {
        defer { backgroundVerifications[capability] = nil }
        let damaged: String?
        do {
            damaged = try await receiptContentsMatch(receipt, specs: specs, directory: directory)
        } catch {
            damaged = "an unreadable file"
        }
        guard let damaged else {
            verifiedInProcess.insert(capability)
            return
        }
        verifiedInProcess.remove(capability)
        var report = false
        if let lockFD = try? await acquireCapabilityLock(capability) {
            defer { ModelFileLock.release(lockFD) }
            if var updated = try? ModelReceipt.load(from: directory, capability: capability),
                updated.preparedBuild == receipt.preparedBuild,
                updated.catalogFingerprint == receipt.catalogFingerprint
            {
                updated.verified = nil
                updated.preparedBuild = nil
                try? updated.save(to: directory)
                report = true
            }
        }
        guard report else { return }
        setState(
            .failed(
                reason:
                    "The model file \(damaged) for \(capability.label) is damaged. Remove the model and set it up again."
            ),
            for: capability)
    }

    private func verifyCatalogFile(
        _ url: URL,
        _ file: ModelFile,
        fresh: Bool
    ) async throws -> Bool {
        guard isRegularFile(at: url), fileSize(at: url) == file.size else { return false }
        switch file.hashKind {
        case .sha256:
            let digest = fresh ? try await hashCache.freshHash(of: url) : try await hashCache.hash(of: url)
            return digest == file.hashValue
        case .gitBlobOid:
            let digest = try await hashCache.freshGitBlobOid(of: url, size: file.size)
            return digest == file.hashValue
        }
    }

    private func searchRoots(for set: ModelAssetSet, revision: String) -> [URL] {
        let fm = FileManager.default
        var roots: [URL] = []
        roots.append(contentsOf: searchLocations)
        roots.append(contentsOf: configuration.fluidAudioCaches)
        let repoFolder = "models--" + set.repository.replacingOccurrences(of: "/", with: "--")
        for cache in configuration.huggingFaceCaches {
            roots.append(cache)
            let snapshots = cache.appendingPathComponent(repoFolder).appendingPathComponent("snapshots")
            if let entries = try? fm.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil),
                !entries.isEmpty
            {
                roots.append(contentsOf: entries.sorted { $0.path < $1.path })
            } else {
                roots.append(snapshots.appendingPathComponent(revision))
            }
        }
        var expanded: [URL] = []
        for root in roots {
            expanded.append(root)
            expanded.append(root.appendingPathComponent("Models", isDirectory: true))
        }
        var seen = Set<String>()
        return expanded.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private func relativeSourceCandidates(for file: ModelFile) -> [String] {
        var candidates = [file.localPath, file.remotePath]
        if file.localPath.hasPrefix("kokoro-82m-coreml/") {
            candidates.append(String(file.localPath.dropFirst("kokoro-82m-coreml/".count)))
        }
        if let range = file.localPath.range(of: "/en/") {
            candidates.append(String(file.localPath[range.upperBound...]))
        }
        var seen = Set<String>()
        return candidates.filter { seen.insert($0).inserted }
    }

    private func findLocalSource(
        for file: ModelFile,
        in set: ModelAssetSet,
        destination: URL
    ) async -> URL? {
        let fm = FileManager.default
        let destinationPath = destination.standardizedFileURL.path
        let relatives = relativeSourceCandidates(for: file)
        for root in searchRoots(for: set, revision: file.revision) {
            for relative in relatives {
                guard (try? ModelReceipt.validateRelativePath(relative)) != nil else { continue }
                let candidate = root.appendingPathComponent(relative)
                let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
                guard resolved.path != destinationPath else { continue }
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: resolved.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue
                else { continue }
                guard let verified = try? await verifyCatalogFile(resolved, file, fresh: true),
                    verified
                else { continue }
                return resolved
            }
        }
        return nil
    }

    private func derivedVoiceRelativeCandidates(for voice: VoiceGroup) -> [String] {
        var candidates = [voice.outputPath, "voices/\(voice.name).bin"]
        if let range = voice.outputPath.range(of: "/en/") {
            candidates.append(String(voice.outputPath[range.upperBound...]))
        }
        var seen = Set<String>()
        return candidates.filter { seen.insert($0).inserted }
    }

    private func findLocalDerivedVoiceBin(
        for voice: VoiceGroup,
        in set: ModelAssetSet
    ) async -> URL? {
        guard let expected = ModelCatalog.voiceBinDigests[voice.name] else { return nil }
        let fm = FileManager.default
        for root in searchRoots(for: set, revision: voice.source.revision) {
            for relative in derivedVoiceRelativeCandidates(for: voice) {
                guard (try? ModelReceipt.validateRelativePath(relative)) != nil else { continue }
                let candidate = root.appendingPathComponent(relative)
                let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: resolved.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue, fileSize(at: resolved) == 522_240
                else { continue }
                guard let digest = try? await hashCache.freshHash(of: resolved), digest == expected
                else { continue }
                return resolved
            }
        }
        return nil
    }

    private func compiledBundleValid(
        _ group: SourceGroup,
        receipt: ModelReceipt,
        directory: URL
    ) async throws -> Bool {
        let prefix = group.compiledPath + "/"
        let entries = receipt.files.filter { $0.path.hasPrefix(prefix) }
        guard !entries.isEmpty else { return false }
        let relatives = Set(entries.map { String($0.path.dropFirst(prefix.count)) })
        guard relatives.contains("coremldata.bin"), relatives.contains("model.mil"),
            relatives.contains("weights/weight.bin")
        else { return false }
        for entry in entries {
            let url = try ModelLibraryError.safeURL(for: entry.path, in: directory)
            guard isRegularFile(at: url), fileSize(at: url) == entry.size,
                try await hashCache.hash(of: url) == entry.sha256
            else { return false }
        }
        return true
    }

    private func derivedFileValid(
        _ relativePath: String,
        receipt: ModelReceipt,
        directory: URL
    ) async throws -> Bool {
        guard let entry = receipt.entry(for: relativePath) else { return false }
        let url = try ModelLibraryError.safeURL(for: relativePath, in: directory)
        guard isRegularFile(at: url), fileSize(at: url) == entry.size,
            try await hashCache.hash(of: url) == entry.sha256
        else { return false }
        return true
    }

    private func voiceDerivedValid(
        _ voice: VoiceGroup,
        receipt: ModelReceipt,
        directory: URL
    ) async throws -> Bool {
        guard try await derivedFileValid(voice.outputPath, receipt: receipt, directory: directory)
        else { return false }
        if let expected = ModelCatalog.voiceBinDigests[voice.name] {
            guard receipt.entry(for: voice.outputPath)?.sha256 == expected else { return false }
        }
        return true
    }

    private func isSubstituted(
        _ file: ModelFile,
        groups: [SourceGroup],
        voices: [VoiceGroup],
        receipt: ModelReceipt,
        directory: URL
    ) async throws -> Bool {
        if let group = groups.first(where: { group in
            group.files.contains { $0.localPath == file.localPath }
        }) {
            return try await compiledBundleValid(group, receipt: receipt, directory: directory)
        }
        if let voice = voices.first(where: { $0.source.localPath == file.localPath }) {
            return try await voiceDerivedValid(voice, receipt: receipt, directory: directory)
        }
        return false
    }

    private func allCatalogSatisfied(
        set: ModelAssetSet,
        groups: [SourceGroup],
        voices: [VoiceGroup],
        specs: [IndexSpec],
        receipt: ModelReceipt,
        directory: URL,
        requireOwned: Bool
    ) async throws -> Bool {
        for file in set.files {
            let destination = try ModelLibraryError.safeURL(for: file.localPath, in: directory)
            if isRegularFile(at: destination), fileSize(at: destination) == file.size,
                try await verifyCatalogFile(destination, file, fresh: false)
            {
                if requireOwned, receipt.entry(for: file.localPath) == nil { return false }
                continue
            }
            if try await isSubstituted(
                file, groups: groups, voices: voices, receipt: receipt, directory: directory)
            {
                continue
            }
            return false
        }
        for group in groups {
            if try await compiledBundleValid(group, receipt: receipt, directory: directory) == false {
                return false
            }
        }
        for voice in voices {
            if try await voiceDerivedValid(voice, receipt: receipt, directory: directory) == false {
                return false
            }
        }
        for spec in specs {
            guard receipt.entry(for: spec.localPath) != nil else { return false }
            let url = try ModelLibraryError.safeURL(for: spec.localPath, in: directory)
            guard indexFileMatches(spec, at: url) else { return false }
        }
        return true
    }

    private func hexSHA256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func runPrepare(
        _ capability: ModelCapability,
        id: UUID,
        preparer: @escaping ModelPreparer
    ) async throws -> ModelState {
        let set = assetSet(for: capability)
        let directory = assetDirectory(for: capability)
        let fingerprint = ModelReceipt.fingerprint(of: set)
        let build = environment.osBuild()
        let currentMajor = environment.macOSMajorVersion()
        try Task.checkCancellation()
        try validateOwnDirectory(directory, capability: capability)
        try await reconcilePending(capability, directory: directory)

        var receipt = try ModelReceipt.load(from: directory, capability: capability)
            ?? ModelReceipt(capability: capability)
        let resumablePartials = Dictionary(
            uniqueKeysWithValues: set.files.map { file in
                (stagingLocation(for: file, in: directory).relative, file.size)
            })
        try cleanOwnStaging(
            directory: directory,
            resumablePartials: resumablePartials,
            receipt: &receipt)
        let previousBuild = receipt.preparedBuild
        let previousMajor = receipt.macOSMajorVersion
        let previousFilePaths = Set(receipt.files.map(\.path))
        let sameCatalog = receipt.catalogFingerprint == fingerprint
        notices[capability] = nil
        let groups = sourceGroups(in: set)
        let voices = voiceGroups(in: set)
        let specs = try indexSpecs(in: set)

        if receipt.preparedBuild == build, sameCatalog,
            try await quickVerified(specs: specs, receipt: &receipt, directory: directory)
        {
            if currentStates[capability] != .ready {
                setState(.ready, for: capability)
            }
            if !verifiedInProcess.contains(capability) {
                scheduleVerification(
                    capability: capability, receipt: receipt, specs: specs, directory: directory)
            }
            return .ready
        }
        verifiedInProcess.remove(capability)

        if receipt.preparedBuild == build, sameCatalog,
            try await allCatalogSatisfied(
                set: set, groups: groups, voices: voices, specs: specs,
                receipt: receipt, directory: directory, requireOwned: true)
        {
            pruneMissingSubstitutedEntries(
                receipt: &receipt, groups: groups, voices: voices, directory: directory)
            try recordVerifiedEntries(receipt: &receipt, directory: directory)
            try receipt.save(to: directory)
            verifiedInProcess.insert(capability)
            if currentStates[capability] != .ready {
                setState(.ready, for: capability)
            }
            return .ready
        }

        var prepared = receipt
        prepared.preparedBuild = nil
        prepared.catalogFingerprint = fingerprint
        prepared.macOSMajorVersion = currentMajor

        var sourceGroupByLocal: [String: SourceGroup] = [:]
        var compiledValid: [String: Bool] = [:]
        for group in groups {
            var valid: Bool
            if sameCatalog {
                valid = try await compiledBundleValid(
                    group, receipt: receipt, directory: directory)
                if valid, receipt.preparedBuild != build {
                    let compiledURL = try ModelLibraryError.safeURL(
                        for: group.compiledPath, in: directory)
                    if (try? await environment.loadCompiledModel(compiledURL)) == nil {
                        valid = false
                    }
                }
            } else {
                valid = false
            }
            compiledValid[group.sourcePath] = valid
            for file in group.files {
                sourceGroupByLocal[file.localPath] = group
            }
        }
        var voiceGroupByLocal: [String: VoiceGroup] = [:]
        var voiceValid: [String: Bool] = [:]
        for voice in voices {
            let valid: Bool
            if sameCatalog {
                valid = try await voiceDerivedValid(
                    voice, receipt: receipt, directory: directory)
            } else {
                valid = false
            }
            voiceValid[voice.outputPath] = valid
            voiceGroupByLocal[voice.source.localPath] = voice
        }

        var localVoiceAdoption: [String: URL] = [:]
        for voice in voices where voiceValid[voice.outputPath] != true {
            if let candidate = await findLocalDerivedVoiceBin(for: voice, in: set) {
                localVoiceAdoption[voice.outputPath] = candidate
                voiceValid[voice.outputPath] = true
            }
        }

        var completedBytes: Int64 = 0
        var work: [WorkItem] = []
        for file in set.files {
            try Task.checkCancellation()
            if let group = sourceGroupByLocal[file.localPath],
                compiledValid[group.sourcePath] == true
            {
                continue
            }
            if let voice = voiceGroupByLocal[file.localPath],
                voiceValid[voice.outputPath] == true
            {
                continue
            }
            let destination = try ModelLibraryError.safeURL(for: file.localPath, in: directory)
            let owned = receipt.entry(for: file.localPath) != nil
            let exists = FileManager.default.fileExists(atPath: destination.path)
            var valid = false
            if exists {
                guard isRegularFile(at: destination) else {
                    if owned {
                        throw ModelLibraryError.ioFailed("\(file.localPath) is not a file")
                    }
                    throw ModelLibraryError.fileConflict(path: file.localPath)
                }
                if fileSize(at: destination) == file.size,
                    try await verifyCatalogFile(destination, file, fresh: false)
                {
                    valid = true
                } else if !owned {
                    throw ModelLibraryError.fileConflict(path: file.localPath)
                }
            }
            if valid {
                completedBytes += file.size
                if owned {
                    prepared.upsert(
                        try await receiptEntry(for: file, at: destination))
                }
                continue
            }
            let partial = stagingLocation(for: file, in: directory)
            var partialBytes: Int64 = 0
            if FileManager.default.fileExists(atPath: partial.url.path) {
                let partialOwned = receipt.entry(for: partial.relative) != nil
                if !isRegularFile(at: partial.url) || !partialOwned {
                    if owned {
                        throw ModelLibraryError.ioFailed("Invalid partial file for \(file.localPath)")
                    }
                    throw ModelLibraryError.fileConflict(path: partial.relative)
                }
                let size = fileSize(at: partial.url)
                if size > file.size {
                    try removeOwnedStaging(partial, receipt: &prepared, directory: directory)
                } else {
                    partialBytes = size
                }
            }
            work.append(
                WorkItem(
                    file: file,
                    destination: destination,
                    partialRelative: partial.relative,
                    partialURL: partial.url,
                    partialBytes: partialBytes))
        }

        var needed = work.reduce(Int64(0)) { total, item in
            total + max(0, item.file.size - item.partialBytes)
        }
        for candidate in localVoiceAdoption.values {
            needed += max(0, fileSize(at: candidate))
        }
        if needed > 0, let available = environment.freeSpace(configuration.modelRoot),
            available < needed
        {
            throw ModelLibraryError.insufficientSpace(required: needed, available: available)
        }

        if prepared != receipt, FileManager.default.fileExists(atPath: directory.path) {
            try prepared.save(to: directory)
        }
        receipt = prepared

        if !work.isEmpty || !localVoiceAdoption.isEmpty {
            do {
                try ModelPathSafety.ensureDirectoryNotSymlink(directory)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try ModelPathSafety.ensureNoSymlink(path: directory, root: directory)
            } catch let error as ModelLibraryError {
                throw error
            } catch {
                if ModelReceipt.isDiskFull(error) {
                    throw ModelLibraryError.diskFull(path: capability.folderName)
                }
                throw ModelLibraryError.ioFailed(error.localizedDescription)
            }
            setState(
                .downloading(received: completedBytes, expected: set.totalBytes), for: capability)
            for item in work {
                try Task.checkCancellation()
                try await install(
                    item,
                    capability: capability,
                    id: id,
                    set: set,
                    directory: directory,
                    receipt: &receipt,
                    completedBytes: completedBytes)
                completedBytes += item.file.size
                setState(
                    .downloading(received: completedBytes, expected: set.totalBytes),
                    for: capability)
            }
            for voice in voices {
                guard let candidate = localVoiceAdoption[voice.outputPath] else { continue }
                try Task.checkCancellation()
                try await adoptVoiceBin(
                    candidate, voice: voice, directory: directory, receipt: &receipt)
                completedBytes += voice.source.size
                setState(
                    .downloading(
                        received: min(completedBytes, set.totalBytes), expected: set.totalBytes),
                    for: capability)
            }
        }

        setState(.verifying, for: capability)
        for file in set.files {
            try Task.checkCancellation()
            if let group = sourceGroupByLocal[file.localPath],
                compiledValid[group.sourcePath] == true
            {
                continue
            }
            if let voice = voiceGroupByLocal[file.localPath],
                voiceValid[voice.outputPath] == true
            {
                continue
            }
            let destination = try ModelLibraryError.safeURL(for: file.localPath, in: directory)
            guard isRegularFile(at: destination), fileSize(at: destination) == file.size else {
                throw ModelLibraryError.missingFile(path: file.localPath)
            }
            guard try await verifyCatalogFile(destination, file, fresh: false) else {
                throw ModelLibraryError.checksumMismatch(path: file.localPath)
            }
        }

        try Task.checkCancellation()
        receipt.preparedBuild = nil
        receipt.catalogFingerprint = fingerprint
        try receipt.save(to: directory)
        setState(.preparing, for: capability)

        var didCompileThisRun = false
        for group in groups {
            if try await compiledBundleValid(group, receipt: receipt, directory: directory) {
                continue
            }
            try await compileBundle(group, directory: directory, receipt: &receipt)
            didCompileThisRun = true
        }
        for voice in voices {
            if try await voiceDerivedValid(voice, receipt: receipt, directory: directory) {
                continue
            }
            try await convertVoice(voice, directory: directory, receipt: &receipt)
        }
        try await ensureIndexFiles(specs: specs, directory: directory, receipt: &receipt)

        guard
            try await allCatalogSatisfied(
                set: set, groups: groups, voices: voices, specs: specs,
                receipt: receipt, directory: directory, requireOwned: false)
        else {
            throw ModelLibraryError.missingFile(path: "prepared model set")
        }

        do {
            try await preparer(capability, directory)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let previousBuild, previousBuild != build, !didCompileThisRun, !groups.isEmpty {
                for group in groups {
                    try invalidateCompiledGroup(group, directory: directory, receipt: &receipt)
                }
                try receipt.save(to: directory)
                for group in groups {
                    try await compileBundle(group, directory: directory, receipt: &receipt)
                }
                do {
                    try await preparer(capability, directory)
                } catch is CancellationError {
                    throw CancellationError()
                } catch let secondError {
                    if let modelError = secondError as? ModelLibraryError { throw modelError }
                    throw ModelLibraryError.preparationFailed(secondError.localizedDescription)
                }
            } else {
                if let modelError = error as? ModelLibraryError { throw modelError }
                throw ModelLibraryError.preparationFailed(error.localizedDescription)
            }
        }
        try Task.checkCancellation()
        receipt.preparedBuild = build
        receipt.macOSMajorVersion = currentMajor
        pruneMissingSubstitutedEntries(
            receipt: &receipt, groups: groups, voices: voices, directory: directory)
        try recordVerifiedEntries(receipt: &receipt, directory: directory)
        try receipt.save(to: directory)
        verifiedInProcess.insert(capability)
        if capability == .reading, let previousMajor, previousMajor != currentMajor {
            let added: [ModelFile]
            if catalogs == nil {
                let oldPaths = Set(
                    ModelCatalog.reading(macOSMajorVersion: previousMajor).files.map(\.localPath))
                added = set.files.filter { !oldPaths.contains($0.localPath) }
            } else {
                added = set.files.filter { !previousFilePaths.contains($0.localPath) }
            }
            if !added.isEmpty {
                let bytes = added.reduce(Int64(0)) { $0 + $1.size }
                notices[capability] =
                    "macOS \(currentMajor) needs a different Kokoro file set; added \(added.count) files (\(bytes) bytes)."
            }
        }
        setState(.ready, for: capability)
        return .ready
    }

    private func receiptEntry(for file: ModelFile, at url: URL) async throws -> ModelReceipt.Entry {
        let actualSha: String
        if file.hashKind == .sha256 {
            actualSha = file.hashValue
        } else {
            actualSha = try await hashCache.freshHash(of: url)
        }
        return ModelReceipt.Entry(path: file.localPath, size: file.size, sha256: actualSha)
    }

    private func relativeCapabilityPath(of url: URL, in directory: URL) throws -> String {
        let base = directory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base + "/") else {
            throw ModelLibraryError.invalidReceiptPath(path)
        }
        return String(path.dropFirst(base.count + 1))
    }

    private func entriesForDirectory(
        _ root: URL,
        relativeBase: String,
        directory: URL
    ) async throws -> [ModelReceipt.Entry] {
        let fm = FileManager.default
        let rootPath = root.standardizedFileURL.path
        guard let enumerator = fm.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        else {
            throw ModelLibraryError.ioFailed("Could not enumerate \(root.path)")
        }
        var urls: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            urls.append(item)
        }
        var entries: [ModelReceipt.Entry] = []
        for item in urls {
            guard isRegularFile(at: item) else { continue }
            try ModelPathSafety.ensureNoSymlink(path: item, root: directory)
            let itemPath = item.standardizedFileURL.path
            guard itemPath.hasPrefix(rootPath + "/") else { continue }
            let relative = String(itemPath.dropFirst(rootPath.count + 1))
            let size = fileSize(at: item)
            let digest = try await hashCache.freshHash(of: item)
            entries.append(
                ModelReceipt.Entry(
                    path: relativeBase + "/" + relative, size: size, sha256: digest))
        }
        return entries
    }

    private func matchesIntended(
        _ intended: [ModelReceipt.Entry],
        at url: URL,
        destinationPath: String,
        isDirectory: Bool
    ) async -> Bool {
        let fm = FileManager.default
        if !isDirectory {
            guard intended.count == 1, let entry = intended.first else { return false }
            guard isRegularFile(at: url), fileSize(at: url) == entry.size else { return false }
            return (try? await hashCache.freshHash(of: url)) == entry.sha256
        }
        var expected: [String: ModelReceipt.Entry] = [:]
        for entry in intended {
            guard entry.path.hasPrefix(destinationPath + "/") else { return false }
            expected[String(entry.path.dropFirst(destinationPath.count + 1))] = entry
        }
        guard !expected.isEmpty else { return false }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey])
        else { return false }
        let base = url.standardizedFileURL.path
        var actual: [String: URL] = [:]
        while let item = enumerator.nextObject() as? URL {
            guard isRegularFile(at: item) else { continue }
            let itemPath = item.standardizedFileURL.path
            guard itemPath.hasPrefix(base + "/") else { continue }
            actual[String(itemPath.dropFirst(base.count + 1))] = item
        }
        guard Set(actual.keys) == Set(expected.keys) else { return false }
        for (relative, entry) in expected {
            guard let item = actual[relative], fileSize(at: item) == entry.size,
                (try? await hashCache.freshHash(of: item)) == entry.sha256
            else { return false }
        }
        return true
    }

    private func performPendingMove(
        _ pending: ModelReceipt.Pending,
        directory: URL
    ) async throws {
        let fm = FileManager.default
        let stagingURL = try ModelLibraryError.safeURL(for: pending.stagingPath, in: directory)
        let destinationURL = try ModelLibraryError.safeURL(for: pending.destinationPath, in: directory)
        try ModelPathSafety.ensureNoSymlink(path: stagingURL, root: directory)
        try ModelPathSafety.ensureNoSymlink(path: destinationURL, root: directory)
        let parent = destinationURL.deletingLastPathComponent()
        try ModelPathSafety.ensureNoSymlink(path: parent, root: directory)
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            if ModelReceipt.isDiskFull(error) {
                throw ModelLibraryError.diskFull(path: pending.destinationPath)
            }
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
        try ModelPathSafety.ensureNoSymlink(path: destinationURL, root: directory)
        if pending.stagingIsDirectory {
            if let backupRelative = pending.backupPath {
                let backupURL = try ModelLibraryError.safeURL(for: backupRelative, in: directory)
                try ModelPathSafety.ensureNoSymlink(path: backupURL, root: directory)
                if fm.fileExists(atPath: destinationURL.path) {
                    if fm.fileExists(atPath: backupURL.path) {
                        try fm.removeItem(at: backupURL)
                    }
                    try fm.moveItem(at: destinationURL, to: backupURL)
                }
                try fm.moveItem(at: stagingURL, to: destinationURL)
                if fm.fileExists(atPath: backupURL.path) {
                    try? fm.removeItem(at: backupURL)
                }
            } else {
                try fm.moveItem(at: stagingURL, to: destinationURL)
            }
        } else {
            if rename(stagingURL.path, destinationURL.path) != 0 {
                let code = errno
                if code == ENOSPC {
                    throw ModelLibraryError.diskFull(path: pending.destinationPath)
                }
                throw ModelLibraryError.ioFailed(String(cString: strerror(code)))
            }
        }
    }

    private func cleanupPendingLeftovers(
        _ pending: ModelReceipt.Pending,
        directory: URL
    ) throws {
        let fm = FileManager.default
        let stagingURL = try ModelLibraryError.safeURL(for: pending.stagingPath, in: directory)
        if fm.fileExists(atPath: stagingURL.path) {
            try ModelPathSafety.ensureNoSymlink(path: stagingURL, root: directory)
            try? fm.removeItem(at: stagingURL)
        }
        if let backupRelative = pending.backupPath {
            let backupURL = try ModelLibraryError.safeURL(for: backupRelative, in: directory)
            if fm.fileExists(atPath: backupURL.path) {
                try ModelPathSafety.ensureNoSymlink(path: backupURL, root: directory)
                try? fm.removeItem(at: backupURL)
            }
        }
    }

    private func reconcilePending(
        _ capability: ModelCapability,
        directory: URL
    ) async throws {
        guard var receipt = try ModelReceipt.load(from: directory, capability: capability),
            let pending = receipt.pending
        else { return }
        let destinationURL = try ModelLibraryError.safeURL(
            for: pending.destinationPath, in: directory)
        let stagingURL = try ModelLibraryError.safeURL(for: pending.stagingPath, in: directory)
        try ModelPathSafety.ensureNoSymlink(path: destinationURL, root: directory)
        try ModelPathSafety.ensureNoSymlink(path: stagingURL, root: directory)
        let destinationMatches = await matchesIntended(
            pending.intendedEntries, at: destinationURL,
            destinationPath: pending.destinationPath, isDirectory: pending.stagingIsDirectory)
        if destinationMatches {
            try cleanupPendingLeftovers(pending, directory: directory)
            receipt.pending = nil
            receipt.files = pending.finalFiles
            try receipt.save(to: directory)
            return
        }
        let stagingMatches = await matchesIntended(
            pending.intendedEntries, at: stagingURL,
            destinationPath: pending.destinationPath, isDirectory: pending.stagingIsDirectory)
        if stagingMatches {
            try await performPendingMove(pending, directory: directory)
            try cleanupPendingLeftovers(pending, directory: directory)
            receipt.pending = nil
            receipt.files = pending.finalFiles
            try receipt.save(to: directory)
            return
        }
        let fm = FileManager.default
        if !fm.fileExists(atPath: destinationURL.path), let backupRelative = pending.backupPath {
            let backupURL = try ModelLibraryError.safeURL(for: backupRelative, in: directory)
            if fm.fileExists(atPath: backupURL.path) {
                try ModelPathSafety.ensureNoSymlink(path: backupURL, root: directory)
                try fm.moveItem(at: backupURL, to: destinationURL)
            }
        }
        if fm.fileExists(atPath: stagingURL.path) {
            try ModelPathSafety.ensureNoSymlink(path: stagingURL, root: directory)
            try? fm.removeItem(at: stagingURL)
        }
        if let backupRelative = pending.backupPath {
            let backupURL = try ModelLibraryError.safeURL(for: backupRelative, in: directory)
            if fm.fileExists(atPath: backupURL.path) {
                try ModelPathSafety.ensureNoSymlink(path: backupURL, root: directory)
                try? fm.removeItem(at: backupURL)
            }
        }
        receipt.pending = nil
        receipt.files = pending.previousFiles
        try receipt.save(to: directory)
    }

    private func commitPendingChange(
        stagingRelative: String,
        destinationRelative: String,
        stagingIsDirectory: Bool,
        intendedEntries: [ModelReceipt.Entry],
        receipt: inout ModelReceipt,
        directory: URL
    ) async throws {
        let fm = FileManager.default
        let stagingURL = try ModelLibraryError.safeURL(for: stagingRelative, in: directory)
        let destinationURL = try ModelLibraryError.safeURL(for: destinationRelative, in: directory)
        try ModelPathSafety.ensureNoSymlink(path: stagingURL, root: directory)
        try ModelPathSafety.ensureNoSymlink(path: destinationURL, root: directory)
        if !stagingIsDirectory, fm.fileExists(atPath: destinationURL.path),
            receipt.entry(for: destinationRelative) == nil
        {
            throw ModelLibraryError.fileConflict(path: destinationRelative)
        }
        if stagingIsDirectory, fm.fileExists(atPath: destinationURL.path),
            !receipt.files.contains(where: { $0.path.hasPrefix(destinationRelative + "/") })
        {
            throw ModelLibraryError.fileConflict(path: destinationRelative)
        }
        var backupRelative: String?
        if stagingIsDirectory, fm.fileExists(atPath: destinationURL.path) {
            let candidate = ".staging/old-\(UUID().uuidString).mlmodelc"
            let backupURL = try ModelLibraryError.safeURL(for: candidate, in: directory)
            try ModelPathSafety.ensureNoSymlink(path: backupURL, root: directory)
            backupRelative = candidate
        }
        let previousFiles = receipt.files
        let stagingPrefix = stagingIsDirectory ? stagingRelative + "/" : nil
        var finalFiles = previousFiles.filter { entry in
            if entry.path == destinationRelative || entry.path.hasPrefix(destinationRelative + "/") {
                return false
            }
            if entry.path == stagingRelative { return false }
            if let stagingPrefix, entry.path.hasPrefix(stagingPrefix) { return false }
            if let backupRelative,
                entry.path == backupRelative || entry.path.hasPrefix(backupRelative + "/")
            {
                return false
            }
            return true
        }
        finalFiles.append(contentsOf: intendedEntries)
        finalFiles.sort { $0.path < $1.path }
        let pending = ModelReceipt.Pending(
            stagingPath: stagingRelative,
            destinationPath: destinationRelative,
            stagingIsDirectory: stagingIsDirectory,
            backupPath: backupRelative,
            intendedEntries: intendedEntries,
            previousFiles: previousFiles,
            finalFiles: finalFiles)
        receipt.files = finalFiles
        receipt.pending = pending
        try receipt.save(to: directory)
        try environment.crashPoint("intent-saved:\(destinationRelative)")
        try await performPendingMove(pending, directory: directory)
        try environment.crashPoint("moved:\(destinationRelative)")
        try cleanupPendingLeftovers(pending, directory: directory)
        receipt.pending = nil
        receipt.files = finalFiles
        try receipt.save(to: directory)
        try environment.crashPoint("finalized:\(destinationRelative)")
    }

    private func publishCompiledDirectory(
        from source: URL,
        group: SourceGroup,
        directory: URL,
        receipt: inout ModelReceipt
    ) async throws {
        let fm = FileManager.default
        let stagingRoot = directory.appendingPathComponent(".staging", isDirectory: true)
        let staging = stagingRoot.appendingPathComponent(
            "compiled-\(UUID().uuidString).mlmodelc", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            try ModelPathSafety.ensureNoSymlink(path: staging, root: directory)
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            try ModelPathSafety.ensureNoSymlink(path: staging, root: directory)
            try fm.copyItem(at: source, to: staging)
        } catch let error as ModelLibraryError {
            throw error
        } catch {
            if ModelReceipt.isDiskFull(error) {
                throw ModelLibraryError.diskFull(path: group.compiledPath)
            }
            throw ModelLibraryError.compilationFailed(
                path: group.sourcePath, detail: error.localizedDescription)
        }
        try environment.crashPoint("staged:\(group.compiledPath)")
        let entries = try await entriesForDirectory(
            staging, relativeBase: group.compiledPath, directory: directory)
        guard !entries.isEmpty else {
            throw ModelLibraryError.compilationFailed(
                path: group.sourcePath,
                detail:
                    "compiled bundle \(group.compiledPath) has no regular files, only missing entries or symbolic links")
        }
        for required in ["coremldata.bin", "model.mil", "weights/weight.bin"] {
            guard isRegularFile(at: staging.appendingPathComponent(required)) else {
                throw ModelLibraryError.compilationFailed(
                    path: group.sourcePath,
                    detail: "compiled bundle \(group.compiledPath) is missing \(required)")
            }
        }
        let stagingRelative = try relativeCapabilityPath(of: staging, in: directory)
        try await commitPendingChange(
            stagingRelative: stagingRelative,
            destinationRelative: group.compiledPath,
            stagingIsDirectory: true,
            intendedEntries: entries,
            receipt: &receipt,
            directory: directory)
    }

    private func invalidateCompiledGroup(
        _ group: SourceGroup,
        directory: URL,
        receipt: inout ModelReceipt
    ) throws {
        let fm = FileManager.default
        let prefix = group.compiledPath + "/"
        let entries = receipt.files.filter { $0.path.hasPrefix(prefix) }
        let listedPaths = Set(entries.map(\.path))
        for entry in entries {
            let url = try ModelLibraryError.safeURL(for: entry.path, in: directory)
            if fm.fileExists(atPath: url.path) {
                if isRegularFile(at: url) {
                    do { try fm.removeItem(at: url) } catch {
                        throw ModelLibraryError.ioFailed(error.localizedDescription)
                    }
                }
            }
        }
        let destination = directory.appendingPathComponent(group.compiledPath, isDirectory: true)
        if let enumerator = fm.enumerator(
            at: destination, includingPropertiesForKeys: [.isRegularFileKey])
        {
            var actual: Set<String> = []
            while let item = enumerator.nextObject() as? URL {
                guard isRegularFile(at: item) else { continue }
                let path = item.standardizedFileURL.path
                let base = directory.standardizedFileURL.path + "/"
                if path.hasPrefix(base) {
                    actual.insert(String(path.dropFirst(base.count)))
                }
            }
            if actual.isSubset(of: listedPaths) {
                try? fm.removeItem(at: destination)
            }
        }
        receipt.files.removeAll { $0.path.hasPrefix(prefix) }
    }

    private func compileBundle(
        _ group: SourceGroup,
        directory: URL,
        receipt: inout ModelReceipt
    ) async throws {
        for file in group.files {
            try Task.checkCancellation()
            let source = try ModelLibraryError.safeURL(for: file.localPath, in: directory)
            guard isRegularFile(at: source), fileSize(at: source) == file.size else {
                throw ModelLibraryError.missingFile(path: file.localPath)
            }
            guard try await verifyCatalogFile(source, file, fresh: false) else {
                throw ModelLibraryError.checksumMismatch(path: file.localPath)
            }
        }
        let package = try ModelLibraryError.safeURL(for: group.sourcePath, in: directory)
        let compiled: URL
        do {
            compiled = try await environment.compileModel(package)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ModelLibraryError {
            throw error
        } catch {
            throw ModelLibraryError.compilationFailed(
                path: group.sourcePath, detail: error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: compiled) }
        try Task.checkCancellation()
        try await publishCompiledDirectory(
            from: compiled, group: group, directory: directory, receipt: &receipt)
    }

    private func convertVoice(
        _ voice: VoiceGroup,
        directory: URL,
        receipt: inout ModelReceipt
    ) async throws {
        let source = try ModelLibraryError.safeURL(for: voice.source.localPath, in: directory)
        guard isRegularFile(at: source), fileSize(at: source) == voice.source.size else {
            throw ModelLibraryError.missingFile(path: voice.source.localPath)
        }
        guard try await verifyCatalogFile(source, voice.source, fresh: false) else {
            throw ModelLibraryError.checksumMismatch(path: voice.source.localPath)
        }
        let json: Data
        do {
            json = try Data(contentsOf: source)
        } catch {
            throw ModelLibraryError.voiceConversionFailed(
                path: voice.source.localPath, detail: error.localizedDescription)
        }
        let output: Data
        do {
            output = try ModelVoiceConverter.convert(json: json)
        } catch let error as ModelLibraryError {
            throw ModelLibraryError.voiceConversionFailed(
                path: voice.source.localPath, detail: error.errorDescription ?? "invalid rows")
        } catch {
            throw ModelLibraryError.voiceConversionFailed(
                path: voice.source.localPath, detail: error.localizedDescription)
        }
        let digest = hexSHA256(output)
        if let expected = ModelCatalog.voiceBinDigests[voice.name], digest != expected {
            throw ModelLibraryError.voiceConversionFailed(
                path: voice.source.localPath,
                detail: "converted bytes did not match the expected voice pack")
        }
        try await writeDerivedData(
            output, relativePath: voice.outputPath, digest: digest,
            directory: directory, receipt: &receipt)
        try ModelPathSafety.ensureNoSymlink(path: source, root: directory)
        try? FileManager.default.removeItem(at: source)
        receipt.remove(path: voice.source.localPath)
        try receipt.save(to: directory)
    }

    private func adoptVoiceBin(
        _ candidate: URL,
        voice: VoiceGroup,
        directory: URL,
        receipt: inout ModelReceipt
    ) async throws {
        let fm = FileManager.default
        let expected = ModelCatalog.voiceBinDigests[voice.name]
        let destination = try ModelLibraryError.safeURL(for: voice.outputPath, in: directory)
        try ModelPathSafety.ensureNoSymlink(path: destination, root: directory)
        if fm.fileExists(atPath: destination.path), receipt.entry(for: voice.outputPath) == nil {
            throw ModelLibraryError.fileConflict(path: voice.outputPath)
        }
        let stagingRoot = directory.appendingPathComponent(".staging", isDirectory: true)
        let staging = stagingRoot.appendingPathComponent("voice-\(UUID().uuidString).bin")
        defer { try? fm.removeItem(at: staging) }
        do {
            try ModelPathSafety.ensureNoSymlink(path: staging, root: directory)
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            try ModelPathSafety.ensureNoSymlink(path: staging, root: directory)
            try copyFile(from: candidate, to: staging, root: directory)
        } catch let error as ModelLibraryError {
            throw error
        } catch {
            if ModelReceipt.isDiskFull(error) {
                throw ModelLibraryError.diskFull(path: voice.outputPath)
            }
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
        try environment.crashPoint("staged:\(voice.outputPath)")
        let digest = try await hashCache.freshHash(of: staging)
        if let expected, digest != expected {
            throw ModelLibraryError.checksumMismatch(path: voice.outputPath)
        }
        let entry = ModelReceipt.Entry(
            path: voice.outputPath, size: fileSize(at: staging), sha256: digest)
        let stagingRelative = try relativeCapabilityPath(of: staging, in: directory)
        try await commitPendingChange(
            stagingRelative: stagingRelative,
            destinationRelative: voice.outputPath,
            stagingIsDirectory: false,
            intendedEntries: [entry],
            receipt: &receipt,
            directory: directory)
    }

    private func writeDerivedData(
        _ data: Data,
        relativePath: String,
        digest: String,
        directory: URL,
        receipt: inout ModelReceipt
    ) async throws {
        let fm = FileManager.default
        let destination = try ModelLibraryError.safeURL(for: relativePath, in: directory)
        try ModelPathSafety.ensureNoSymlink(path: destination, root: directory)
        if fm.fileExists(atPath: destination.path), receipt.entry(for: relativePath) == nil {
            throw ModelLibraryError.fileConflict(path: relativePath)
        }
        let stagingRoot = directory.appendingPathComponent(".staging", isDirectory: true)
        let staging = stagingRoot.appendingPathComponent("derived-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        do {
            try ModelPathSafety.ensureNoSymlink(path: staging, root: directory)
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            try ModelPathSafety.ensureNoSymlink(path: staging, root: directory)
            try data.write(to: staging)
        } catch let error as ModelLibraryError {
            throw error
        } catch {
            if ModelReceipt.isDiskFull(error) {
                throw ModelLibraryError.diskFull(path: relativePath)
            }
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
        try environment.crashPoint("staged:\(relativePath)")
        let entry = ModelReceipt.Entry(
            path: relativePath, size: Int64(data.count), sha256: digest)
        let stagingRelative = try relativeCapabilityPath(of: staging, in: directory)
        try await commitPendingChange(
            stagingRelative: stagingRelative,
            destinationRelative: relativePath,
            stagingIsDirectory: false,
            intendedEntries: [entry],
            receipt: &receipt,
            directory: directory)
    }

    private func ensureIndexFiles(
        specs: [IndexSpec],
        directory: URL,
        receipt: inout ModelReceipt
    ) async throws {
        for spec in specs {
            let url = try ModelLibraryError.safeURL(for: spec.localPath, in: directory)
            if receipt.entry(for: spec.localPath) != nil, indexFileMatches(spec, at: url) {
                continue
            }
            try await writeDerivedData(
                spec.data, relativePath: spec.localPath, digest: hexSHA256(spec.data),
                directory: directory, receipt: &receipt)
        }
    }

    private func cleanOwnStaging(
        directory: URL,
        resumablePartials: [String: Int64],
        receipt: inout ModelReceipt
    ) throws {
        let fm = FileManager.default
        let stagingRoot = directory.appendingPathComponent(".staging", isDirectory: true)
        try ModelPathSafety.ensureNoSymlink(path: stagingRoot, root: directory)
        guard let attributes = try? fm.attributesOfItem(atPath: stagingRoot.path) else {
            let before = receipt.files.count
            receipt.files.removeAll { $0.path.hasPrefix(".staging/") }
            if receipt.files.count != before {
                try receipt.save(to: directory)
            }
            return
        }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw ModelLibraryError.fileConflict(path: ".staging")
        }
        let children: [URL]
        do {
            children = try fm.contentsOfDirectory(
                at: stagingRoot, includingPropertiesForKeys: nil)
        } catch {
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
        var keep = Set<String>()
        for child in children {
            let relative = ".staging/" + child.lastPathComponent
            if let maximumSize = resumablePartials[relative],
                receipt.entry(for: relative) != nil,
                isRegularFile(at: child),
                fileSize(at: child) <= maximumSize
            {
                try ModelPathSafety.ensureNoSymlink(path: child, root: directory)
                keep.insert(relative)
                continue
            }
            do {
                try fm.removeItem(at: child)
            } catch {
                throw ModelLibraryError.ioFailed(error.localizedDescription)
            }
        }
        let before = receipt.files
        receipt.files.removeAll { entry in
            entry.path.hasPrefix(".staging/") && !keep.contains(entry.path)
        }
        if receipt.files != before {
            try receipt.save(to: directory)
        }
        let remaining = (try? fm.contentsOfDirectory(atPath: stagingRoot.path)) ?? []
        if remaining.isEmpty {
            do {
                try fm.removeItem(at: stagingRoot)
            } catch {
                throw ModelLibraryError.ioFailed(error.localizedDescription)
            }
        }
    }

    private func purgeOwnStaging(directory: URL) throws {
        let fm = FileManager.default
        let stagingRoot = directory.appendingPathComponent(".staging", isDirectory: true)
        try ModelPathSafety.ensureNoSymlink(path: stagingRoot, root: directory)
        guard fm.fileExists(atPath: stagingRoot.path) else { return }
        let attributes = try? fm.attributesOfItem(atPath: stagingRoot.path)
        guard attributes?[.type] as? FileAttributeType == .typeDirectory else {
            throw ModelLibraryError.fileConflict(path: ".staging")
        }
        do {
            let children = try fm.contentsOfDirectory(
                at: stagingRoot, includingPropertiesForKeys: nil)
            for child in children {
                try ModelPathSafety.ensureNoSymlink(path: child, root: directory)
                if let enumerator = fm.enumerator(at: child, includingPropertiesForKeys: nil) {
                    var paths: [URL] = []
                    while let item = enumerator.nextObject() as? URL {
                        paths.append(item)
                    }
                    for item in paths.reversed() {
                        try ModelPathSafety.ensureNoSymlink(path: item, root: directory)
                    }
                }
                try fm.removeItem(at: child)
            }
            try fm.removeItem(at: stagingRoot)
        } catch let error as ModelLibraryError {
            throw error
        } catch {
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
    }

    private func stagingLocation(for file: ModelFile, in directory: URL) -> (relative: String, url: URL) {
        let digest = SHA256.hash(data: Data(file.localPath.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let relative = ".staging/\(digest).partial"
        return (relative, directory.appendingPathComponent(relative))
    }

    private func removeOwnedStaging(
        _ staging: (relative: String, url: URL),
        receipt: inout ModelReceipt,
        directory: URL
    ) throws {
        do {
            try ModelPathSafety.ensureNoSymlink(path: staging.url, root: directory)
            if FileManager.default.fileExists(atPath: staging.url.path) {
                try FileManager.default.removeItem(at: staging.url)
            }
        } catch let error as ModelLibraryError {
            throw error
        } catch {
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
        receipt.remove(path: staging.relative)
        try receipt.save(to: directory)
    }

    private func removeStagingFile(
        _ staging: (relative: String, url: URL),
        directory: URL
    ) throws {
        try ModelPathSafety.ensureNoSymlink(path: staging.url, root: directory)
        if FileManager.default.fileExists(atPath: staging.url.path) {
            do {
                try FileManager.default.removeItem(at: staging.url)
            } catch {
                if ModelReceipt.isDiskFull(error) {
                    throw ModelLibraryError.diskFull(path: staging.relative)
                }
                throw ModelLibraryError.ioFailed(error.localizedDescription)
            }
        }
    }

    private func cleanupOwnedStaging(
        _ staging: (relative: String, url: URL),
        receipt: inout ModelReceipt,
        directory: URL
    ) {
        try? removeOwnedStaging(staging, receipt: &receipt, directory: directory)
    }

    private func install(
        _ item: WorkItem,
        capability: ModelCapability,
        id: UUID,
        set: ModelAssetSet,
        directory: URL,
        receipt: inout ModelReceipt,
        completedBytes: Int64
    ) async throws {
        let file = item.file
        let staging = (relative: item.partialRelative, url: item.partialURL)

        if let source = await findLocalSource(for: file, in: set, destination: item.destination) {
            if FileManager.default.fileExists(atPath: staging.url.path) {
                try removeOwnedStaging(staging, receipt: &receipt, directory: directory)
            }
            try ModelPathSafety.ensureNoSymlink(path: staging.url, root: directory)
            receipt.upsert(
                ModelReceipt.Entry(path: staging.relative, size: 0, sha256: file.hashValue))
            try receipt.save(to: directory)
            do {
                try copyFile(from: source, to: staging.url, root: directory)
                try environment.crashPoint("staged:\(file.localPath)")
                guard try await verifyCatalogFile(staging.url, file, fresh: true) else {
                    try? FileManager.default.removeItem(at: staging.url)
                    receipt.remove(path: staging.relative)
                    try receipt.save(to: directory)
                    throw ModelLibraryError.checksumMismatch(path: file.localPath)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as ModelLibraryError {
                throw error
            } catch {
                try? FileManager.default.removeItem(at: staging.url)
                receipt.remove(path: staging.relative)
                try? receipt.save(to: directory)
                if ModelReceipt.isDiskFull(error) {
                    throw ModelLibraryError.diskFull(path: file.localPath)
                }
                throw ModelLibraryError.ioFailed(error.localizedDescription)
            }
            try await moveIntoPlace(
                staging: staging, destination: item.destination, file: file,
                receipt: &receipt, directory: directory)
            return
        }

        if item.partialBytes > 0, item.partialBytes == file.size {
            if try await verifyCatalogFile(staging.url, file, fresh: true) {
                try await moveIntoPlace(
                    staging: staging, destination: item.destination, file: file,
                    receipt: &receipt, directory: directory)
                return
            }
            try removeOwnedStaging(staging, receipt: &receipt, directory: directory)
        }

        if receipt.entry(for: staging.relative) == nil {
            try ModelPathSafety.ensureNoSymlink(path: staging.url, root: directory)
            receipt.upsert(
                ModelReceipt.Entry(path: staging.relative, size: 0, sha256: file.hashValue))
            try receipt.save(to: directory)
        }
        let existingBytes: Int64
        if FileManager.default.fileExists(atPath: staging.url.path) {
            existingBytes = max(0, fileSize(at: staging.url))
        } else {
            existingBytes = 0
        }
        let base = completedBytes
        let total = set.totalBytes
        let url = try downloadURL(for: file, in: set)
        var retriedFromZero = false
        let written: Int64
        while true {
            do {
                written = try await ModelHTTP.download(
                    url: url,
                    partialURL: staging.url,
                    rootDirectory: directory,
                    existingBytes: retriedFromZero ? 0 : existingBytes,
                    expectedSize: file.size,
                    displayPath: file.localPath,
                    sessionInvalidator: environment.onSessionInvalidated,
                    onProgress: { [weak self] bytes in
                        guard let self else { return }
                        Task {
                            await self.reportProgress(
                                capability: capability, id: id,
                                received: base + bytes, expected: total)
                        }
                    },
                    sleep: environment.sleep)
                break
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as ModelLibraryError {
                if case .rangeNotSatisfiable = error, existingBytes > 0, !retriedFromZero {
                    try removeStagingFile(staging, directory: directory)
                    retriedFromZero = true
                    continue
                }
                if case .notFound = error {
                    cleanupOwnedStaging(staging, receipt: &receipt, directory: directory)
                } else if case .unexpectedPage = error {
                    cleanupOwnedStaging(staging, receipt: &receipt, directory: directory)
                }
                throw error
            } catch {
                throw ModelLibraryError.downloadFailed(
                    path: file.localPath, detail: error.localizedDescription)
            }
        }
        try Task.checkCancellation()
        guard isRegularFile(at: staging.url) else {
            try? FileManager.default.removeItem(at: staging.url)
            receipt.remove(path: staging.relative)
            try? receipt.save(to: directory)
            throw ModelLibraryError.downloadFailed(
                path: file.localPath, detail: "incomplete file (\(written) bytes)")
        }
        guard fileSize(at: staging.url) == file.size else {
            try? FileManager.default.removeItem(at: staging.url)
            receipt.remove(path: staging.relative)
            try? receipt.save(to: directory)
            throw ModelLibraryError.checksumMismatch(path: file.localPath)
        }
        guard try await verifyCatalogFile(staging.url, file, fresh: true) else {
            try? FileManager.default.removeItem(at: staging.url)
            receipt.remove(path: staging.relative)
            try? receipt.save(to: directory)
            throw ModelLibraryError.checksumMismatch(path: file.localPath)
        }
        try await moveIntoPlace(
            staging: staging, destination: item.destination, file: file,
            receipt: &receipt, directory: directory)
    }

    private func moveIntoPlace(
        staging: (relative: String, url: URL),
        destination: URL,
        file: ModelFile,
        receipt: inout ModelReceipt,
        directory: URL
    ) async throws {
        try ModelPathSafety.ensureNoSymlink(path: staging.url, root: directory)
        try ModelPathSafety.ensureNoSymlink(path: destination, root: directory)
        if FileManager.default.fileExists(atPath: destination.path) {
            let owned = receipt.entry(for: file.localPath) != nil
            if !owned {
                throw ModelLibraryError.fileConflict(path: file.localPath)
            }
        }
        let entry = try await receiptEntry(for: file, at: staging.url)
        try await commitPendingChange(
            stagingRelative: staging.relative,
            destinationRelative: file.localPath,
            stagingIsDirectory: false,
            intendedEntries: [entry],
            receipt: &receipt,
            directory: directory)
    }

    private func downloadURL(for file: ModelFile, in set: ModelAssetSet) throws -> URL {
        let base = configuration.baseURL.absoluteString.trimmingCharacters(
            in: CharacterSet(charactersIn: "/"))
        let string = "\(base)/\(set.repository)/resolve/\(file.revision)/\(file.remotePath)"
        guard let url = URL(string: string) else {
            throw ModelLibraryError.downloadFailed(path: file.localPath, detail: "invalid URL")
        }
        return url
    }

    private func copyFile(from source: URL, to destination: URL, root: URL) throws {
        let fm = FileManager.default
        try ModelPathSafety.ensureNoSymlink(path: destination, root: root)
        do {
            try fm.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ModelPathSafety.ensureNoSymlink(path: destination, root: root)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            guard fm.createFile(atPath: destination.path, contents: nil) else {
                throw ModelLibraryError.ioFailed("Could not create \(destination.path)")
            }
        } catch let error as ModelLibraryError {
            throw error
        } catch {
            if ModelReceipt.isDiskFull(error) {
                throw ModelLibraryError.diskFull(path: destination.lastPathComponent)
            }
            throw ModelLibraryError.ioFailed(error.localizedDescription)
        }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        while true {
            let hasMore: Bool = try autoreleasepool {
                guard let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty else {
                    return false
                }
                do {
                    try output.write(contentsOf: chunk)
                } catch {
                    if ModelReceipt.isDiskFull(error) {
                        throw ModelLibraryError.diskFull(path: destination.lastPathComponent)
                    }
                    throw ModelLibraryError.ioFailed(error.localizedDescription)
                }
                return true
            }
            if !hasMore { break }
        }
    }
}
