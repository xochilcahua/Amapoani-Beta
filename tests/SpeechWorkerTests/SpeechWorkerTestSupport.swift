import Darwin
import Foundation
import Synchronization
@testable import AmapoaniSpeech

enum WorkerTestFailure: Error, Sendable, CustomStringConvertible {
    case timedOut(String)
    case process(String)
    case worker(String)
    case missing(String)

    var description: String {
        switch self {
        case .timedOut(let label):
            return "Timed out: \(label)"
        case .process(let message):
            return "Process error: \(message)"
        case .worker(let message):
            return "Worker error: \(message)"
        case .missing(let message):
            return "Missing: \(message)"
        }
    }
}

final class TestBox<Value: Sendable>: Sendable {
    private let value: Mutex<Value>

    init(_ value: Value) {
        self.value = Mutex(value)
    }

    func get() -> Value {
        value.withLock { $0 }
    }

    func set(_ newValue: Value) {
        value.withLock { $0 = newValue }
    }

    func mutate(_ body: (inout Value) -> Void) {
        value.withLock { body(&$0) }
    }
}

final class TestMonotonicClock: MonotonicClock, Sendable {
    private let value: Mutex<UInt64>

    init(_ start: UInt64 = 0) {
        self.value = Mutex(start)
    }

    func nowMilliseconds() -> UInt64 {
        value.withLock { $0 }
    }

    func set(_ milliseconds: UInt64) {
        value.withLock { $0 = milliseconds }
    }

    func advance(by milliseconds: UInt64) {
        value.withLock { $0 += milliseconds }
    }
}

actor TestGate {
    private var entered = false
    private var released = false
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        entered = true
        let waiters = enteredWaiters
        enteredWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
        if !released {
            await withCheckedContinuation { continuation in
                if released {
                    continuation.resume()
                } else {
                    releaseWaiters.append(continuation)
                }
            }
        }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { continuation in
            if entered {
                continuation.resume()
            } else {
                enteredWaiters.append(continuation)
            }
        }
    }

    func release() {
        released = true
        let waiters = releaseWaiters
        releaseWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }
}

enum WorkerFixture {
    static let isThreadSanitized: Bool = {
        if ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_TSAN"] == "1" {
            return true
        }
        guard let runtime = dlopen(nil, RTLD_LAZY) else { return false }
        return dlsym(runtime, "__tsan_init") != nil
    }()

    static var timeoutScale: Double {
        isThreadSanitized ? 20 : 1
    }

    static func timingLimit(_ normalSeconds: Double) -> Double {
        normalSeconds * timeoutScale
    }

    static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    static var environmentRoot: URL? {
        guard let value = ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_MODELS"],
            !value.isEmpty
        else {
            return nil
        }
        return URL(fileURLWithPath: value, isDirectory: true)
    }

    static var kokoroDirectory: URL? {
        guard let root = environmentRoot else { return nil }
        let fm = FileManager.default
        let candidates = [
            root,
            root.appendingPathComponent("Models", isDirectory: true),
            root.appendingPathComponent("home/.cache/fluidaudio/Models", isDirectory: true),
        ]
        for candidate in candidates {
            if fm.fileExists(
                atPath: candidate.appendingPathComponent("kokoro-82m-coreml/ANE-v3").path)
            {
                return candidate
            }
        }
        return nil
    }

    static var parakeetDirectory: URL? {
        guard let root = environmentRoot else { return nil }
        let fm = FileManager.default
        let candidates = [
            root,
            root.appendingPathComponent("parakeet-ultra", isDirectory: true),
            root.appendingPathComponent("models/parakeet-ultra", isDirectory: true),
        ]
        for candidate in candidates {
            if fm.fileExists(atPath: candidate.appendingPathComponent("Encoder.mlmodelc").path) {
                return candidate
            }
        }
        return nil
    }

    static var workerExecutable: URL? {
        if let value = ProcessInfo.processInfo.environment["AMAPOANI_SPEECH_WORKER"],
            !value.isEmpty
        {
            let url = URL(fileURLWithPath: value)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        let fm = FileManager.default
        let build = root.appendingPathComponent(".build", isDirectory: true)
        let testPath = Bundle.main.executableURL?.path ?? ""
        let prefersRelease =
            testPath.contains("/Release/") || testPath.contains("/.build/release/")
        let configurations = prefersRelease ? ["release", "debug"] : ["debug", "release"]
        var candidates: [URL] = []
        for configuration in configurations {
            let product = configuration == "release" ? "Release" : "Debug"
            candidates.append(build.appendingPathComponent("\(configuration)/ahampo-speech"))
            candidates.append(
                build.appendingPathComponent(
                    "out/Products/\(product)/ahampo-speech"))
            candidates.append(
                build.appendingPathComponent(
                    "arm64-apple-macosx/\(configuration)/ahampo-speech"))
        }
        for candidate in candidates where fm.isExecutableFile(atPath: candidate.path) {
            return candidate
        }
        return nil
    }

    static func requireWorker() throws -> URL {
        guard let url = workerExecutable else {
            throw WorkerTestFailure.missing("ahampo-speech debug executable")
        }
        return url
    }

    static func temporaryDirectory(prefix: String = "amapoani-worker") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func fakeLaunch(
        _ mode: String,
        arguments: [String] = [],
        preparation: @escaping @Sendable () async throws -> Void = {}
    ) throws -> SpeechWorkerLaunch {
        SpeechWorkerLaunch(
            executableURL: try requireWorker(),
            arguments: [mode] + arguments,
            preparation: preparation)
    }

    static func cleanEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "DYLD_LIBRARY_PATH")
        return environment
    }

    static func launchedPIDs(at url: URL) -> [pid_t] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { pid_t(String($0)) }
    }

    static func processIsAlive(_ pid: pid_t) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    static func waitForCondition(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        _ condition: @Sendable () -> Bool
    ) async -> Bool {
        let scaled = UInt64(Double(timeoutNanoseconds) * timeoutScale)
        let deadline = ContinuousClock.now + .nanoseconds(Int64(scaled))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return condition()
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    static func collect(
        _ stream: AsyncThrowingStream<SpeechAudioChunk, Error>
    ) async throws -> [SpeechAudioChunk] {
        var chunks: [SpeechAudioChunk] = []
        for try await chunk in stream {
            chunks.append(chunk)
        }
        return chunks
    }
}

func openFileDescriptorCount() -> Int {
    var count = 0
    for fd in 0..<getdtablesize() where fcntl(Int32(fd), F_GETFD) != -1 {
        count += 1
    }
    return count
}

func currentResidentMB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(
        MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
            task_info(
                mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
        }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return Double(info.resident_size) / 1024.0 / 1024.0
}

func currentPeakResidentMB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(
        MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
            task_info(
                mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
        }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return Double(info.resident_size_max) / 1024.0 / 1024.0
}

func processResidentMB(_ pid: pid_t) -> Double {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = ["-o", "rss=", "-p", String(pid)]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        return 0
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let kilobytes = Double(text) else { return 0 }
    return kilobytes / 1024.0
}

func zombieChildCount(parent: pid_t) -> Int {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = ["-ax", "-o", "ppid=,stat="]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        return 0
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    var count = 0
    for line in text.split(whereSeparator: \.isNewline) {
        let parts = line.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 2, let ppid = pid_t(parts[0]) else { continue }
        if ppid == parent && parts[1].hasPrefix("Z") {
            count += 1
        }
    }
    return count
}

final class RunningWorker {
    let process = Process()
    let input = Pipe()
    let output = Pipe()

    init(arguments: [String]) throws {
        process.executableURL = try WorkerFixture.requireWorker()
        process.arguments = arguments
        process.environment = WorkerFixture.cleanEnvironment()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw WorkerTestFailure.process(error.localizedDescription)
        }
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
    }

    func send(_ frame: SpeechWorkerFrame) throws {
        try SpeechWorkerFrameCodec.writeFrame(frame, to: input.fileHandleForWriting)
    }

    func sendRaw(_ data: Data) throws {
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    func closeInput() {
        try? input.fileHandleForWriting.close()
    }

    private enum ReadOutcome: Sendable {
        case frame(SpeechWorkerFrame?)
        case failure(String)
    }

    func readFrame(timeoutSeconds: Double = 3) async throws -> SpeechWorkerFrame? {
        let box = TestBox<ReadOutcome?>(nil)
        let handle = output.fileHandleForReading
        Thread {
            do {
                let frame = try SpeechWorkerFrameCodec.readFrame(from: handle)
                box.set(.frame(frame))
            } catch {
                box.set(.failure(error.localizedDescription))
            }
        }.start()
        let scaled = timeoutSeconds * WorkerFixture.timeoutScale
        let deadline = ContinuousClock.now + .nanoseconds(Int64(scaled * 1_000_000_000))
        while ContinuousClock.now < deadline {
            if let result = box.get() {
                switch result {
                case .frame(let frame):
                    return frame
                case .failure(let message):
                    throw WorkerTestFailure.worker(message)
                }
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        throw WorkerTestFailure.timedOut("worker frame read")
    }

    func waitForExit(timeoutSeconds: Double = 3) async throws -> Int32 {
        let scaled = timeoutSeconds * WorkerFixture.timeoutScale
        let deadline = ContinuousClock.now + .nanoseconds(Int64(scaled * 1_000_000_000))
        while process.isRunning {
            if ContinuousClock.now >= deadline {
                throw WorkerTestFailure.timedOut("worker exit")
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        return process.terminationStatus
    }

    func forceStop() {
        if process.isRunning {
            Darwin.kill(process.processIdentifier, SIGKILL)
        }
        closeInput()
        try? output.fileHandleForReading.close()
    }

    deinit {
        forceStop()
    }
}
