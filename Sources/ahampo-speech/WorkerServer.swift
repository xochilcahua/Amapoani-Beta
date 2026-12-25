import AmapoaniSpeech
import Foundation
import Synchronization

private final class WorkerFlag: Sendable {
    private let value: Mutex<Bool>

    init(_ value: Bool) {
        self.value = Mutex(value)
    }

    func get() -> Bool {
        value.withLock { $0 }
    }

    func set(_ newValue: Bool) {
        value.withLock { $0 = newValue }
    }
}

actor WorkerSession {
    private enum Engine {
        case synthesizer(any SpeechSynthesizer)
        case transcriber(any SpeechTranscriber)
    }

    private struct Upload {
        let sampleRate: Int
        let language: SpeechLanguage?
        let expectedSamples: Int
        var samples: [Float]
    }

    private let engine: Engine
    private let writer: SpeechWorkerPipeWriter
    private let fake: FakeWorkerOptions?
    private var active: [UInt64: Task<Void, Never>] = [:]
    private var serialTail: Task<Void, Never>?
    private var uploads: [UInt64: Upload] = [:]

    init(
        synthesizer: any SpeechSynthesizer,
        writer: SpeechWorkerPipeWriter,
        fake: FakeWorkerOptions?
    ) {
        self.engine = .synthesizer(synthesizer)
        self.writer = writer
        self.fake = fake
    }

    init(
        transcriber: any SpeechTranscriber,
        writer: SpeechWorkerPipeWriter,
        fake: FakeWorkerOptions?
    ) {
        self.engine = .transcriber(transcriber)
        self.writer = writer
        self.fake = fake
    }

    func shutdown() {
        for task in active.values {
            task.cancel()
        }
        active.removeAll()
        uploads.removeAll()
    }

    func handle(_ frame: SpeechWorkerFrame) async -> Bool {
        switch frame.kind {
        case .synthesize:
            if fake?.hangRequest == true {
                hangForever()
            }
            if fake?.crashOnRequest == true {
                exit(1)
            }
            if let marker = fake?.crashOnRequestOnce, WorkerFiles.createMarkerIfAbsent(marker) {
                exit(1)
            }
            if fake?.errorOnRequest == true {
                try? await writer.write(
                    .error(
                        requestID: frame.requestID,
                        error: SpeechError.engineFailure("Fake worker request failed")))
                return true
            }
            if let marker = fake?.errorOnRequestOnce,
                WorkerFiles.createMarkerIfAbsent(marker)
            {
                try? await writer.write(
                    .error(
                        requestID: frame.requestID,
                        error: SpeechError.engineFailure("Fake worker request failed")))
                return true
            }
            do {
                let request = try frame.decodedSynthesisRequest()
                enqueue(requestID: frame.requestID) { [weak self] in
                    guard let self else { return }
                    await self.runSynthesis(requestID: frame.requestID, request: request)
                }
            } catch {
                try? await writer.write(.error(requestID: frame.requestID, error: error))
            }
            return true
        case .transcribe:
            if fake?.hangRequest == true {
                hangForever()
            }
            if fake?.crashOnRequest == true {
                exit(1)
            }
            if let marker = fake?.crashOnRequestOnce, WorkerFiles.createMarkerIfAbsent(marker) {
                exit(1)
            }
            if fake?.errorOnRequest == true {
                try? await writer.write(
                    .error(
                        requestID: frame.requestID,
                        error: SpeechError.engineFailure("Fake worker request failed")))
                return true
            }
            if let marker = fake?.errorOnRequestOnce,
                WorkerFiles.createMarkerIfAbsent(marker)
            {
                try? await writer.write(
                    .error(
                        requestID: frame.requestID,
                        error: SpeechError.engineFailure("Fake worker request failed")))
                return true
            }
            do {
                let metadata = try frame.decodedTranscriptionMetadata()
                guard metadata.sampleCount >= 0 else {
                    throw SpeechWorkerFrameError.malformedPayload("negative sample count")
                }
                if uploads[frame.requestID] != nil || active[frame.requestID] != nil {
                    throw SpeechWorkerFrameError.malformedPayload("duplicate transcription request")
                }
                var samples: [Float] = []
                if metadata.sampleCount > 0 && metadata.sampleCount <= 100_000_000 {
                    samples.reserveCapacity(metadata.sampleCount)
                }
                uploads[frame.requestID] = Upload(
                    sampleRate: metadata.sampleRate,
                    language: metadata.language,
                    expectedSamples: metadata.sampleCount,
                    samples: samples)
            } catch {
                uploads.removeValue(forKey: frame.requestID)
                try? await writer.write(.error(requestID: frame.requestID, error: error))
            }
            return true
        case .audio:
            do {
                guard var upload = uploads[frame.requestID] else {
                    throw SpeechWorkerFrameError.malformedPayload("audio without a transcribe request")
                }
                let samples = try frame.decodedAudioSamples()
                guard upload.samples.count + samples.count <= upload.expectedSamples else {
                    throw SpeechWorkerFrameError.malformedPayload("too many audio samples")
                }
                upload.samples.append(contentsOf: samples)
                uploads[frame.requestID] = upload
            } catch {
                uploads.removeValue(forKey: frame.requestID)
                try? await writer.write(.error(requestID: frame.requestID, error: error))
            }
            return true
        case .end:
            guard let upload = uploads.removeValue(forKey: frame.requestID) else {
                try? await writer.write(
                    .error(
                        requestID: frame.requestID,
                        error: SpeechWorkerFrameError.malformedPayload(
                            "end without a transcribe request")))
                return true
            }
            guard upload.samples.count == upload.expectedSamples else {
                try? await writer.write(
                    .error(
                        requestID: frame.requestID,
                        error: SpeechWorkerFrameError.malformedPayload(
                            "expected \(upload.expectedSamples) samples, got \(upload.samples.count)"
                        )))
                return true
            }
            let request = TranscriptionRequest(
                samples: upload.samples,
                sampleRate: upload.sampleRate,
                language: upload.language)
            enqueue(requestID: frame.requestID) { [weak self] in
                guard let self else { return }
                await self.runTranscription(requestID: frame.requestID, request: request)
            }
            return true
        case .cancel:
            uploads.removeValue(forKey: frame.requestID)
            if fake?.ignoreCancel != true {
                active[frame.requestID]?.cancel()
            }
            return true
        case .shutdown:
            shutdown()
            return false
        default:
            try? await writer.write(
                .error(
                    requestID: frame.requestID,
                    error: SpeechError.engineFailure("Unexpected worker frame \(frame.kind)")))
            return true
        }
    }

    private func hangForever() -> Never {
        while true {
            sleep(1)
        }
    }

    private func enqueue(
        requestID: UInt64,
        operation: @escaping @Sendable () async -> Void
    ) {
        let previous = serialTail
        let task = Task { [weak self] in
            if let previous {
                _ = await previous.value
            }
            if Task.isCancelled {
                await self?.removeActive(requestID)
                return
            }
            await operation()
            await self?.removeActive(requestID)
        }
        serialTail = task
        active[requestID] = task
    }

    private func removeActive(_ requestID: UInt64) {
        active.removeValue(forKey: requestID)
    }

    private func runSynthesis(requestID: UInt64, request: SynthesisRequest) async {
        guard case .synthesizer(let engine) = engine else {
            try? await writer.write(
                .error(
                    requestID: requestID,
                    error: SpeechError.engineFailure("Worker is not a synthesizer")))
            return
        }
        var failAfterFirst = false
        if let marker = fake?.errorAfterFirstChunkOnce,
            WorkerFiles.createMarkerIfAbsent(marker)
        {
            failAfterFirst = true
        }
        var chunkNumber = 0
        do {
            for try await chunk in engine.synthesize(request) {
                try Task.checkCancellation()
                let frame = try SpeechWorkerFrame.chunk(requestID: requestID, chunk: chunk)
                try await writer.write(frame)
                try Task.checkCancellation()
                chunkNumber += 1
                if failAfterFirst, chunkNumber == 1 {
                    throw SpeechError.engineFailure("Fake worker failed after first chunk")
                }
            }
            try await writer.write(SpeechWorkerFrame(kind: .end, requestID: requestID))
        } catch is CancellationError {
            try? await writer.write(SpeechWorkerFrame(kind: .end, requestID: requestID))
        } catch {
            try? await writer.write(SpeechWorkerFrame.error(requestID: requestID, error: error))
        }
    }

    private func runTranscription(requestID: UInt64, request: TranscriptionRequest) async {
        guard case .transcriber(let engine) = engine else {
            try? await writer.write(
                .error(
                    requestID: requestID,
                    error: SpeechError.engineFailure("Worker is not a transcriber")))
            return
        }
        do {
            if let expected = fake?.expectSamples, request.samples.count != expected {
                throw SpeechError.engineFailure(
                    "Fake worker expected \(expected) samples, got \(request.samples.count)")
            }
            let result = try await engine.transcribe(request)
            try Task.checkCancellation()
            let frame = try SpeechWorkerFrame.result(requestID: requestID, result: result)
            try await writer.write(frame)
        } catch is CancellationError {
            try? await writer.write(SpeechWorkerFrame(kind: .end, requestID: requestID))
        } catch {
            try? await writer.write(SpeechWorkerFrame.error(requestID: requestID, error: error))
        }
    }
}

enum WorkerFiles {
    static func createMarkerIfAbsent(_ url: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { return false }
        return fm.createFile(atPath: url.path, contents: Data())
    }

    static func appendLaunch(_ url: URL) {
        let line = Data("\(getpid())\n".utf8)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
            }
        } else {
            fm.createFile(atPath: url.path, contents: line)
        }
    }
}

enum WorkerServer {
    private enum ReadEnd: Sendable {
        case eof
        case shutdown
        case failure(SpeechError)
    }

    static func run(
        synthesizer: any SpeechSynthesizer,
        fake: FakeWorkerOptions?
    ) async throws {
        let writer = SpeechWorkerPipeWriter(handle: FileHandle.standardOutput)
        writer.start()
        let session = WorkerSession(synthesizer: synthesizer, writer: writer, fake: fake)
        try await serve(writer: writer, session: session)
    }

    static func run(
        transcriber: any SpeechTranscriber,
        fake: FakeWorkerOptions?
    ) async throws {
        let writer = SpeechWorkerPipeWriter(handle: FileHandle.standardOutput)
        writer.start()
        let session = WorkerSession(transcriber: transcriber, writer: writer, fake: fake)
        try await serve(writer: writer, session: session)
    }

    private static func serve(
        writer: SpeechWorkerPipeWriter,
        session: WorkerSession
    ) async throws {
        try await writer.write(.ready())
        let end = await withCheckedContinuation {
            (continuation: CheckedContinuation<ReadEnd, Never>) in
            Thread {
                let input = FileHandle.standardInput
                var result: ReadEnd = .eof
                ParentWatch.serverStarted()
                do {
                    while let frame = try SpeechWorkerFrameCodec.readFrame(from: input) {
                        let semaphore = DispatchSemaphore(value: 0)
                        let keepGoing = WorkerFlag(false)
                        ParentWatch.setHandling(true)
                        Task {
                            let keep = await session.handle(frame)
                            keepGoing.set(keep)
                            semaphore.signal()
                        }
                        semaphore.wait()
                        ParentWatch.setHandling(false)
                        if !keepGoing.get() {
                            result = .shutdown
                            break
                        }
                    }
                } catch {
                    result = .failure(SpeechError.engineFailure(error.localizedDescription))
                }
                continuation.resume(returning: result)
            }.start()
        }
        await session.shutdown()
        switch end {
        case .eof, .shutdown:
            writer.stop()
        case .failure(let error):
            try? await writer.write(SpeechWorkerFrame.error(requestID: 0, error: error))
            writer.stop()
            exit(1)
        }
    }
}
