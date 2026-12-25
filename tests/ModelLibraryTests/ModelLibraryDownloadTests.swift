import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Model library downloads and preparation", .serialized)
struct ModelLibraryDownloadTests {
    static let alpha = Data((0..<2048).map { UInt8(($0 * 7) % 251) })
    static let beta = Data((0..<3072).map { UInt8(($0 * 11) % 241) })
    static let large = Data((0..<96_000).map { UInt8(($0 * 13) % 251) })

    static func twoFileSet(
        capability: ModelCapability = .reading,
        repository: String = "Test/kokoro",
        revision: String = "rev-one",
        files: [(String, Data)]
    ) -> ModelAssetSet {
        makeAssetSet(
            capability: capability,
            repository: repository,
            files: files.map { ($0.0, $0.1, revision) })
    }

    @Test("Downloads pinned revisions visibly, prepares once and releases its URL session")
    func downloadsAndPrepares() async throws {
        let root = try makeTempDirectory("download-ok")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "tiny/alpha.bin": Self.alpha,
            "tiny/beta.bin": Self.beta,
        ]
        let set = Self.twoFileSet(files: files.map { ($0.key, $0.value) })
        let server = try TestHTTPServer { request in
            for (path, data) in files where request.path.hasSuffix("/resolve/rev-one/\(path)") {
                return .ok(data)
            }
            return .status(404, "missing")
        }
        defer { server.stop() }
        let invalidated = MutableBox(0)
        let environment = ModelLibraryEnvironment(
            osBuild: { "Build 1" },
            onSessionInvalidated: { invalidated.withLock { $0 += 1 } })
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], baseURL: server.baseURL,
            environment: environment)
        let updates = await library.updates()
        let collector = Task { () -> [ModelState] in
            var observed: [ModelState] = []
            for await (capability, state) in updates where capability == .reading {
                observed.append(state)
                if case .ready = state { break }
            }
            return observed
        }
        let calls = MutableBox(0)
        let sawFilesInsidePreparation = MutableBox(false)
        let state = try await library.prepare(.reading) { capability, directory in
            calls.withLock { $0 += 1 }
            #expect(capability == .reading)
            let inside = try relativeFiles(in: directory)
            sawFilesInsidePreparation.set(inside == Set(files.keys).union([".receipt.json", ".lock"]))
        }
        #expect(state == .ready)
        collector.cancel()
        let observed = await collector.value
        #expect(calls.get() == 1)
        #expect(sawFilesInsidePreparation.get())
        let directory = library.assetDirectory(for: .reading)
        let installed = try relativeFiles(in: root)
        #expect(installed.contains("ahampo-kokoro-v3/tiny/alpha.bin"))
        #expect(installed.contains("ahampo-kokoro-v3/tiny/beta.bin"))
        #expect(installed.contains("ahampo-kokoro-v3/.receipt.json"))
        #expect(!installed.contains { $0.contains(".partial") })
        let firstDownloading = try #require(observed.firstIndex { state in
            if case .downloading = state { return true }
            return false
        })
        let verifyingIndex = try #require(observed.firstIndex(of: .verifying))
        let preparingIndex = try #require(observed.firstIndex(of: .preparing))
        let readyIndex = try #require(observed.firstIndex(of: .ready))
        #expect(firstDownloading < verifyingIndex)
        #expect(verifyingIndex < preparingIndex)
        #expect(preparingIndex < readyIndex)
        #expect(observed.contains { state in
            if case .downloading(let received, let expected) = state {
                return received > 0 && expected == set.totalBytes
            }
            return false
        })
        let requests = server.requests()
        #expect(requests.count == 2)
        for request in requests {
            #expect(request.path.contains("/Test/kokoro/resolve/rev-one/tiny/"))
            #expect(request.headers["authorization"] == nil)
        }
        #expect(await library.preparedBuild(for: .reading) == "Build 1")
        #expect(
            await waitUntil {
                invalidated.get() >= 2
            })
        #expect(await library.state(for: .reading) == .ready)
        let second = try await library.prepare(.reading) { _, _ in
            calls.withLock { $0 += 1 }
        }
        #expect(second == .ready)
        #expect(calls.get() == 1)
        #expect(server.requests().count == 2)
        #expect(try relativeFiles(in: directory) == Set(files.keys).union([".receipt.json", ".lock"]))
    }

    @Test("Interrupted downloads resume with HTTP ranges")
    func resumesInterruptedDownload() async throws {
        let root = try makeTempDirectory("download-resume")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Self.large
        let set = Self.twoFileSet(files: [("tiny/large.bin", data)])
        let firstRequest = MutableBox(true)
        let server = try TestHTTPServer { request in
            if firstRequest.withLock({ value in
                if value {
                    value = false
                    return true
                }
                return false
            }) {
                return .drop(data, after: 4_000)
            }
            return .ok(data)
        }
        defer { server.stop() }
        let library = makeLibrary(root: root, catalogs: [.reading: set], baseURL: server.baseURL)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("first interrupted download should fail")
        } catch {
            #expect(error is ModelLibraryError || error is URLError)
        }
        #expect(await waitUntil {
            if case .failed(let reason) = await library.state(for: .reading) {
                return reason.contains("Try again")
            }
            return false
        })
        let directory = library.assetDirectory(for: .reading)
        let partialFiles = try relativeFiles(in: directory).filter { $0.contains(".partial") }
        #expect(!partialFiles.isEmpty)
        let partialPath = directory.appendingPathComponent(try #require(partialFiles.first))
        let partialSize = try #require(
            FileManager.default.attributesOfItem(atPath: partialPath.path)[.size] as? NSNumber
        ).int64Value
        #expect(partialSize > 0)
        #expect(partialSize < Int64(data.count))
        server.clearRequests()
        let state = try await library.prepare(.reading) { _, _ in }
        #expect(state == .ready)
        let resumed = try #require(server.requests().last)
        #expect(resumed.headers["range"] == "bytes=\(partialSize)-")
        #expect(try sha256Hex(fileAt: directory.appendingPathComponent("tiny/large.bin")) == sha256Hex(data))
        #expect(try !relativeFiles(in: directory).contains { $0.contains(".partial") })
    }

    @Test("Corrupt downloads are rejected and leave the working copy intact")
    func corruptDownloadKeepsWorkingCopy() async throws {
        let root = try makeTempDirectory("download-corrupt")
        defer { try? FileManager.default.removeItem(at: root) }
        let oldData = Data("old working copy".utf8)
        let newData = Data("new working copy".utf8)
        let corruptData = Data(repeating: 0x58, count: newData.count)
        let oldSet = Self.twoFileSet(files: [("tiny/model.bin", oldData)])
        let newSet = Self.twoFileSet(revision: "rev-two", files: [("tiny/model.bin", newData)])
        let serveCorrupt = MutableBox(false)
        let server = try TestHTTPServer { _ in
            if serveCorrupt.get() {
                return .ok(corruptData)
            }
            return .ok(oldData)
        }
        defer { server.stop() }
        let firstLibrary = makeLibrary(root: root, catalogs: [.reading: oldSet], baseURL: server.baseURL)
        #expect(try await firstLibrary.prepare(.reading) { _, _ in } == .ready)
        let modelURL = firstLibrary.assetDirectory(for: .reading).appendingPathComponent("tiny/model.bin")
        #expect(try sha256Hex(fileAt: modelURL) == sha256Hex(oldData))
        serveCorrupt.set(true)
        let secondLibrary = makeLibrary(
            root: root, catalogs: [.reading: newSet], baseURL: server.baseURL)
        do {
            _ = try await secondLibrary.prepare(.reading) { _, _ in }
            Issue.record("corrupt download should fail")
        } catch let error as ModelLibraryError {
            guard case .checksumMismatch = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        #expect(await waitUntil {
            await secondLibrary.state(for: .reading).failureReason?.contains("checksum") == true
        })
        #expect(try sha256Hex(fileAt: modelURL) == sha256Hex(oldData))
        #expect(try relativeFiles(in: firstLibrary.assetDirectory(for: .reading)).contains { $0.contains(".partial") } == false)
    }

    @Test("Free space is checked before any network request")
    func insufficientSpace() async throws {
        let root = try makeTempDirectory("download-space")
        defer { try? FileManager.default.removeItem(at: root) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        let server = try TestHTTPServer { _ in .ok(Self.alpha) }
        defer { server.stop() }
        let environment = ModelLibraryEnvironment(freeSpace: { _ in 128 })
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], baseURL: server.baseURL, environment: environment)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("prepare should refuse when space is short")
        } catch let error as ModelLibraryError {
            guard case .insufficientSpace(let required, let available) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(required == Int64(Self.alpha.count))
            #expect(available == 128)
        }
        #expect(server.requests().isEmpty)
        #expect(reasonContains(await library.state(for: .reading), ["free disk space", "Free some space"]))
        let directory = library.assetDirectory(for: .reading)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("tiny/alpha.bin").path))
    }

    @Test("Existing local and Hugging Face files are copied read-only")
    func localAdoptionCopiesOnly() async throws {
        let root = try makeTempDirectory("download-local")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let hf = try makeTempDirectory("download-hf")
        defer { try? FileManager.default.removeItem(at: hf) }
        let files = [
            "tiny/alpha.bin": Self.alpha,
            "tiny/beta.bin": Self.beta,
        ]
        let set = Self.twoFileSet(files: files.map { ($0.key, $0.value) })
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        let snapshot = hf.appendingPathComponent("models--Test--kokoro/snapshots/rev-one")
        try writeFile(Self.beta, to: snapshot.appendingPathComponent("tiny/beta.bin"))
        let beforeSource = try snapshotFiles(in: source)
        let beforeHF = try snapshotFiles(in: hf)
        let server = try TestHTTPServer { _ in .status(500, "network should not be used") }
        defer { server.stop() }
        let library = makeLibrary(
            root: root,
            catalogs: [.reading: set],
            baseURL: server.baseURL,
            searchLocations: [source],
            huggingFaceCaches: [hf])
        let state = try await library.prepare(.reading) { _, _ in }
        #expect(state == .ready)
        #expect(server.requests().isEmpty)
        #expect(try snapshotFiles(in: source) == beforeSource)
        #expect(try snapshotFiles(in: hf) == beforeHF)
        let directory = library.assetDirectory(for: .reading)
        #expect(try sha256Hex(fileAt: directory.appendingPathComponent("tiny/alpha.bin")) == sha256Hex(Self.alpha))
        #expect(try sha256Hex(fileAt: directory.appendingPathComponent("tiny/beta.bin")) == sha256Hex(Self.beta))
        #expect(try relativeFiles(in: directory) == Set(files.keys).union([".receipt.json", ".lock"]))
    }

    @Test("Preparation reruns after a system update and is skipped otherwise")
    func preparationSystemUpdate() async throws {
        let root = try makeTempDirectory("download-update")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-update-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        let build = MutableBox("Build 1")
        let prepares = MutableBox(0)
        let environment = ModelLibraryEnvironment(osBuild: { build.get() })
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source],
            environment: environment)
        #expect(try await library.prepare(.reading) { _, _ in
            prepares.withLock { $0 += 1 }
        } == .ready)
        #expect(await library.preparedBuild(for: .reading) == "Build 1")
        #expect(try await library.prepare(.reading) { _, _ in
            prepares.withLock { $0 += 1 }
        } == .ready)
        #expect(prepares.get() == 1)
        build.set("Build 2")
        let updates = await library.updates()
        let collector = Task { () -> [ModelState] in
            var observed: [ModelState] = []
            for await (capability, state) in updates where capability == .reading {
                observed.append(state)
                if case .ready = state { break }
            }
            return observed
        }
        #expect(try await library.prepare(.reading) { _, _ in
            prepares.withLock { $0 += 1 }
        } == .ready)
        collector.cancel()
        let observed = await collector.value
        #expect(prepares.get() == 2)
        #expect(observed.contains(.verifying))
        #expect(observed.contains(.preparing))
        #expect(observed.last == .ready)
        #expect(await library.preparedBuild(for: .reading) == "Build 2")
        build.set("Build 3")
        let refreshed = await library.refresh(.reading)
        #expect(refreshed == .missing)
    }

    @Test("One capability is ready while the other is still preparing")
    func capabilitiesPrepareIndependently() async throws {
        let root = try makeTempDirectory("download-independent")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-independent-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let readingSet = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        let dictationSet = Self.twoFileSet(
            capability: .dictation, repository: "Test/parakeet",
            files: [("tiny/dict.bin", Self.beta)])
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        try writeFile(Self.beta, to: source.appendingPathComponent("tiny/dict.bin"))
        let gate = AsyncGate()
        let library = makeLibrary(
            root: root,
            catalogs: [.reading: readingSet, .dictation: dictationSet],
            searchLocations: [source])
        let readingTask = Task {
            try await library.prepare(.reading) { _, _ in
                await gate.wait()
            }
        }
        #expect(await waitUntil { await library.state(for: .reading) == .preparing })
        let dictationState = try await library.prepare(.dictation) { _, _ in }
        #expect(dictationState == .ready)
        #expect(await library.state(for: .reading) == .preparing)
        await gate.release()
        #expect(try await readingTask.value == .ready)
        #expect(await library.state(for: .dictation) == .ready)
    }

    @Test("Concurrent prepare calls share one download and one preparation")
    func concurrentPrepareCoalesces() async throws {
        let root = try makeTempDirectory("download-twice")
        defer { try? FileManager.default.removeItem(at: root) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        let server = try TestHTTPServer { request in
            if request.path.hasSuffix("tiny/alpha.bin") {
                return .stream(Self.alpha, chunkSize: 512, delayMilliseconds: 5, honorRange: true)
            }
            return .status(404, "missing")
        }
        defer { server.stop() }
        let gate = AsyncGate()
        let prepares = MutableBox(0)
        let library = makeLibrary(root: root, catalogs: [.reading: set], baseURL: server.baseURL)
        let first = Task {
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
                await gate.wait()
            }
        }
        #expect(await waitUntil { await library.state(for: .reading) == .preparing })
        let second = Task {
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            }
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
        #expect(await library.state(for: .reading) == .preparing)
        await gate.release()
        let firstState = try await first.value
        let secondState = try await second.value
        #expect(firstState == .ready)
        #expect(secondState == .ready)
        #expect(prepares.get() == 1)
        #expect(server.requests().count == 1)
    }

    @Test("Cancellation during download keeps partial bytes for resume")
    func cancelDuringDownload() async throws {
        let root = try makeTempDirectory("download-cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Self.large
        let set = Self.twoFileSet(files: [("tiny/large.bin", data)])
        let streamSlowly = MutableBox(true)
        let server = try TestHTTPServer { _ in
            if streamSlowly.get() {
                return .stream(data, chunkSize: 2_000, delayMilliseconds: 20, honorRange: true)
            }
            return .ok(data)
        }
        defer { server.stop() }
        let library = makeLibrary(root: root, catalogs: [.reading: set], baseURL: server.baseURL)
        let task = Task {
            try await library.prepare(.reading) { _, _ in }
        }
        #expect(await waitUntil {
            if case .downloading(let received, _) = await library.state(for: .reading) {
                return received > 0
            }
            return false
        })
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("cancelled prepare should throw")
        } catch is CancellationError {
        } catch {
            Issue.record("wrong cancellation error \(error)")
        }
        #expect(await waitUntil {
            if case .failed(let reason) = await library.state(for: .reading) {
                return reason.contains("cancelled") || reason.contains("Cancelled")
            }
            return false
        })
        let directory = library.assetDirectory(for: .reading)
        let partials = try relativeFiles(in: directory).filter { $0.contains(".partial") }
        #expect(!partials.isEmpty)
        let partialURL = directory.appendingPathComponent(try #require(partials.first))
        let partialSize = try #require(
            FileManager.default.attributesOfItem(atPath: partialURL.path)[.size] as? NSNumber
        ).int64Value
        #expect(partialSize > 0)
        streamSlowly.set(false)
        server.clearRequests()
        let state = try await library.prepare(.reading) { _, _ in }
        #expect(state == .ready)
        let request = try #require(server.requests().last)
        #expect(request.headers["range"] == "bytes=\(partialSize)-")
        #expect(try sha256Hex(fileAt: directory.appendingPathComponent("tiny/large.bin")) == sha256Hex(data))
    }

    @Test("Failure halfway keeps installed files and retry skips them")
    func failureHalfwayRetries() async throws {
        let root = try makeTempDirectory("download-half")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "tiny/alpha.bin": Self.alpha,
            "tiny/beta.bin": Self.beta,
        ]
        let set = Self.twoFileSet(files: files.map { ($0.key, $0.value) })
        let failBeta = MutableBox(true)
        let server = try TestHTTPServer { request in
            if request.path.hasSuffix("tiny/alpha.bin") { return .ok(Self.alpha) }
            if request.path.hasSuffix("tiny/beta.bin") {
                return failBeta.get() ? .status(503, "later") : .ok(Self.beta)
            }
            return .status(404, "missing")
        }
        defer { server.stop() }
        let library = makeLibrary(root: root, catalogs: [.reading: set], baseURL: server.baseURL)
        do {
            _ = try await library.prepare(.reading) { _, _ in }
            Issue.record("second file should fail")
        } catch let error as ModelLibraryError {
            guard case .downloadFailed(let path, _) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(path == "tiny/beta.bin")
        }
        #expect(await waitUntil {
            await library.state(for: .reading).failureReason?.contains("Try again") == true
        })
        let directory = library.assetDirectory(for: .reading)
        #expect(try sha256Hex(fileAt: directory.appendingPathComponent("tiny/alpha.bin")) == sha256Hex(Self.alpha))
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("tiny/beta.bin").path))
        failBeta.set(false)
        server.clearRequests()
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        let retried = server.requests()
        #expect(!retried.contains { $0.path.hasSuffix("tiny/alpha.bin") })
        #expect(retried.contains { $0.path.hasSuffix("tiny/beta.bin") })
        #expect(try sha256Hex(fileAt: directory.appendingPathComponent("tiny/beta.bin")) == sha256Hex(Self.beta))
    }

    @Test("Cancelling a waiter stops only that waiter; the other still finishes")
    func stopWhileWaiting() async throws {
        let root = try makeTempDirectory("download-wait")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-wait-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        let gate = AsyncGate()
        let prepares = MutableBox(0)
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        let first = Task {
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
                await gate.wait()
            }
        }
        #expect(await waitUntil { await library.state(for: .reading) == .preparing })
        let second = Task {
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            }
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
        let started = Date()
        second.cancel()
        var cancelled = false
        do {
            _ = try await second.value
        } catch is CancellationError {
            cancelled = true
        } catch {
            Issue.record("wrong cancellation error \(error)")
        }
        let elapsed = Date().timeIntervalSince(started)
        #expect(cancelled)
        #expect(elapsed < 1.0)
        #expect(await library.state(for: .reading) == .preparing)
        await gate.release()
        #expect(try await first.value == .ready)
        #expect(prepares.get() == 1)
    }

    @Test("Cancelling the first waiter keeps the operation for the second")
    func cancelFirstWaiterKeepsSecond() async throws {
        let root = try makeTempDirectory("download-wait-first")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-wait-first-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        let gate = AsyncGate()
        let prepares = MutableBox(0)
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        let first = Task {
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
                await gate.wait()
            }
        }
        #expect(await waitUntil { await library.state(for: .reading) == .preparing })
        let second = Task {
            try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            }
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
        first.cancel()
        var cancelled = false
        do {
            _ = try await first.value
        } catch is CancellationError {
            cancelled = true
        } catch {
            Issue.record("wrong cancellation error \(error)")
        }
        #expect(cancelled)
        #expect(await library.state(for: .reading) == .preparing)
        await gate.release()
        #expect(try await second.value == .ready)
        #expect(prepares.get() == 1)
    }

    @Test("Cancelling the last waiter during preparation leaves a retryable failure")
    func cancelDuringPreparation() async throws {
        let root = try makeTempDirectory("download-prep-cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-prep-cancel-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        let gate = AsyncGate()
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        let task = Task {
            try await library.prepare(.reading) { capability, _ in
                await gate.wait()
                try Task.checkCancellation()
                throw ModelLibraryError.preparationFailed("\(capability)")
            }
        }
        #expect(await waitUntil { await library.state(for: .reading) == .preparing })
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("cancelled preparation should throw")
        } catch is CancellationError {
        } catch {
            Issue.record("wrong cancellation error \(error)")
        }
        await gate.release()
        #expect(await waitUntil {
            await library.state(for: .reading).failureReason?.contains("cancelled") == true
        })
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
    }

    @Test("Removing during preparation is refused, then works in order")
    func wrongOrderAndRemoval() async throws {
        let root = try makeTempDirectory("download-order")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-order-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        let gate = AsyncGate()
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        let task = Task {
            try await library.prepare(.reading) { _, _ in
                await gate.wait()
            }
        }
        #expect(await waitUntil { await library.state(for: .reading) == .preparing })
        do {
            try await library.remove(.reading)
            Issue.record("remove during preparation should be refused")
        } catch let error as ModelLibraryError {
            #expect(error == .busy(.reading))
        }
        #expect(await library.state(for: .reading) == .preparing)
        await gate.release()
        #expect(try await task.value == .ready)
        try await library.remove(.reading)
        #expect(await library.state(for: .reading) == .missing)
        #expect(await library.preparedBuild(for: .reading) == nil)
        try await library.remove(.reading)
        #expect(await library.state(for: .reading) == .missing)
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
        #expect(await library.state(for: .reading) == .ready)
    }

    @Test("An already cancelled prepare does not start work")
    func alreadyCancelledPrepare() async throws {
        let root = try makeTempDirectory("download-already-cancelled")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-already-cancelled-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        let prepares = MutableBox(0)
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.prepare(.reading) { _, _ in
                prepares.withLock { $0 += 1 }
            }
        }
        do {
            _ = try await task.value
            Issue.record("already cancelled prepare should throw")
        } catch is CancellationError {
        } catch {
            Issue.record("wrong cancellation error \(error)")
        }
        #expect(prepares.get() == 0)
        #expect(await library.state(for: .reading) == .missing)
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
    }

    @Test("Preparation errors become actionable failed states")
    func preparationFailure() async throws {
        let root = try makeTempDirectory("download-prep-fail")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTempDirectory("download-prep-fail-source")
        defer { try? FileManager.default.removeItem(at: source) }
        let set = Self.twoFileSet(files: [("tiny/alpha.bin", Self.alpha)])
        try writeFile(Self.alpha, to: source.appendingPathComponent("tiny/alpha.bin"))
        let library = makeLibrary(
            root: root, catalogs: [.reading: set], searchLocations: [source])
        struct Boom: LocalizedError {
            var errorDescription: String? { "worker exploded" }
        }
        do {
            _ = try await library.prepare(.reading) { _, _ in
                throw Boom()
            }
            Issue.record("preparation failure should throw")
        } catch let error as ModelLibraryError {
            guard case .preparationFailed(let message) = error else {
                Issue.record("wrong error \(error)")
                return
            }
            #expect(message.contains("worker exploded"))
        }
        #expect(reasonContains(await library.state(for: .reading), ["worker exploded", "Try again"]))
        #expect(await library.preparedBuild(for: .reading) == nil)
        #expect(try await library.prepare(.reading) { _, _ in } == .ready)
    }
}
