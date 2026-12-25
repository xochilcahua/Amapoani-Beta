import Darwin
import Foundation
import Synchronization

public struct WorkerModelPreparer: Sendable {
    public var executableURL: URL
    public var arguments: @Sendable (ModelCapability, URL) -> [String]
    public var readyTimeout: Duration
    public var stopTimeout: Duration

    public init(
        executableURL: URL,
        arguments: @escaping @Sendable (ModelCapability, URL) -> [String] = {
            capability, directory in
            switch capability {
            case .reading: return ["reading", directory.path]
            case .dictation: return ["dictation", directory.path]
            }
        },
        readyTimeout: Duration = .seconds(120),
        stopTimeout: Duration = .seconds(2)
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.readyTimeout = readyTimeout
        self.stopTimeout = stopTimeout
    }

    public var preparer: ModelPreparer {
        { capability, directory in
            try await prepare(capability, directory: directory)
        }
    }

    public func prepare(_ capability: ModelCapability, directory: URL) async throws {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments(capability, directory)
        process.environment = SpeechWorkerEnvironment.filtered(
            ProcessInfo.processInfo.environment)
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            try? input.fileHandleForReading.close()
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            throw ModelLibraryError.preparationFailed(
                "The speech worker did not start: \(error.localizedDescription)")
        }
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        let writer = input.fileHandleForWriting
        let reader = output.fileHandleForReading
        let status = PreparationStatusBox()
        Thread {
            readUntilReady(reader, status: status)
        }.start()

        do {
            try await waitForReady(process, status: status)
        } catch {
            await Self.stop(process, writer: writer, reader: reader, timeout: stopTimeout)
            throw error
        }
        await Self.stop(process, writer: writer, reader: reader, timeout: stopTimeout)
    }

    private enum PreparationStatus {
        case waiting
        case ready
        case failed(String)
        case ended
    }

    private final class PreparationStatusBox: Sendable {
        private let value = Mutex(PreparationStatus.waiting)

        func get() -> PreparationStatus {
            value.withLock { $0 }
        }

        func set(_ status: PreparationStatus) {
            value.withLock { $0 = status }
        }
    }

    private func readUntilReady(
        _ reader: FileHandle,
        status: PreparationStatusBox
    ) {
        do {
            while let frame = try SpeechWorkerFrameCodec.readFrame(from: reader) {
                switch frame.kind {
                case .ready:
                    status.set(.ready)
                    return
                case .error:
                    let message = (try? frame.decodedError())?.errorDescription
                        ?? "The speech worker reported an error."
                    status.set(.failed(message))
                    return
                default:
                    continue
                }
            }
            status.set(.ended)
        } catch {
            status.set(.ended)
        }
    }

    private func waitForReady(
        _ process: Process,
        status: PreparationStatusBox
    ) async throws {
        let deadline = ContinuousClock.now + readyTimeout
        while true {
            try Task.checkCancellation()
            switch status.get() {
            case .ready:
                return
            case .failed(let message):
                throw ModelLibraryError.preparationFailed(message)
            case .ended:
                throw ModelLibraryError.preparationFailed(
                    "The speech worker ended before it was ready.")
            case .waiting:
                break
            }
            if !process.isRunning {
                throw ModelLibraryError.preparationFailed(
                    "The speech worker ended before it was ready.")
            }
            if ContinuousClock.now >= deadline {
                throw ModelLibraryError.preparationFailed(
                    "The speech worker did not become ready in time.")
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private static func stop(
        _ process: Process,
        writer: FileHandle,
        reader: FileHandle,
        timeout: Duration
    ) async {
        if process.isRunning {
            try? SpeechWorkerFrameCodec.writeFrame(.shutdown(), to: writer)
        }
        try? writer.close()
        if await waitForExit(process, timeout: .milliseconds(300)) {
            try? reader.close()
            return
        }
        if process.isRunning {
            process.terminate()
        }
        if await waitForExit(process, timeout: timeout) {
            try? reader.close()
            return
        }
        if process.isRunning {
            Darwin.kill(process.processIdentifier, SIGKILL)
        }
        _ = await waitForExit(process, timeout: .seconds(1))
        try? reader.close()
    }

    private static func waitForExit(_ process: Process, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while process.isRunning {
            if ContinuousClock.now >= deadline {
                return false
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return true
    }
}
