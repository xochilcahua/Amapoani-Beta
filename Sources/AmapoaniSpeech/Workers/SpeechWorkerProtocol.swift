import Darwin
import Foundation

public enum SpeechWorkerRole: String, Codable, Sendable, CaseIterable {
    case reading
    case dictation
}

public enum SpeechEngineStatus: String, Sendable, Equatable, CaseIterable {
    case unloaded
    case loading
    case ready
    case failed
}

public protocol MonotonicClock: Sendable {
    func nowMilliseconds() -> UInt64
}

public struct SystemMonotonicClock: MonotonicClock, Sendable {
    public init() {}

    public func nowMilliseconds() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000
    }
}

public struct SpeechWorkerLaunch: Sendable {
    public var executableURL: URL
    public var arguments: [String]
    public var preparation: @Sendable () async throws -> Void

    public init(
        executableURL: URL,
        arguments: [String],
        preparation: @escaping @Sendable () async throws -> Void = {}
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.preparation = preparation
    }

    public static func reading(executableURL: URL, modelsDirectory: URL) -> SpeechWorkerLaunch {
        SpeechWorkerLaunch(
            executableURL: executableURL,
            arguments: ["reading", modelsDirectory.path])
    }

    public static func dictation(executableURL: URL, modelsDirectory: URL) -> SpeechWorkerLaunch {
        SpeechWorkerLaunch(
            executableURL: executableURL,
            arguments: ["dictation", modelsDirectory.path])
    }
}

public enum SpeechWorkerFrameKind: UInt8, Sendable, CaseIterable {
    case ready = 1
    case synthesize = 2
    case transcribe = 3
    case chunk = 4
    case result = 5
    case end = 6
    case error = 7
    case cancel = 8
    case shutdown = 9
    case audio = 10
}

public enum SpeechWorkerFrameError: Error, Equatable, Sendable, LocalizedError {
    case invalidVersion(UInt8)
    case unknownKind(UInt8)
    case reservedFlags(UInt16)
    case oversizedPayload(Int)
    case truncatedHeader(expected: Int, actual: Int)
    case truncatedPayload(expected: Int, actual: Int)
    case malformedPayload(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidVersion(let version):
            return "Unsupported speech worker frame version \(version)"
        case .unknownKind(let raw):
            return "Unknown speech worker frame kind \(raw)"
        case .reservedFlags(let flags):
            return "Unsupported speech worker frame flags \(flags)"
        case .oversizedPayload(let bytes):
            return "Speech worker frame of \(bytes) bytes exceeds the limit"
        case .truncatedHeader(let expected, let actual):
            return "Truncated speech worker frame header: expected \(expected), got \(actual)"
        case .truncatedPayload(let expected, let actual):
            return "Truncated speech worker frame payload: expected \(expected), got \(actual)"
        case .malformedPayload(let message):
            return "Malformed speech worker frame payload: \(message)"
        case .writeFailed(let message):
            return "Speech worker write failed: \(message)"
        }
    }
}

public struct SpeechWorkerFrame: Equatable, Sendable {
    public static let version: UInt8 = 1
    public static let headerByteCount = 16
    public static let maximumPayloadByteCount = 64 * 1024 * 1024
    public static let maximumAudioFrameSampleCount = 1_048_576

    public var kind: SpeechWorkerFrameKind
    public var requestID: UInt64
    public var payload: Data

    public init(kind: SpeechWorkerFrameKind, requestID: UInt64 = 0, payload: Data = Data()) {
        self.kind = kind
        self.requestID = requestID
        self.payload = payload
    }

    public func encoded() throws -> Data {
        guard payload.count <= Self.maximumPayloadByteCount else {
            throw SpeechWorkerFrameError.oversizedPayload(payload.count)
        }
        guard let length = UInt32(exactly: payload.count) else {
            throw SpeechWorkerFrameError.oversizedPayload(payload.count)
        }
        var data = Data(capacity: Self.headerByteCount + payload.count)
        data.append(Self.version)
        data.append(kind.rawValue)
        data.append(0)
        data.append(0)
        appendLittleEndian(requestID, to: &data)
        appendLittleEndian(length, to: &data)
        data.append(payload)
        return data
    }

    public static func ready() -> SpeechWorkerFrame {
        SpeechWorkerFrame(kind: .ready)
    }

    public static func shutdown() -> SpeechWorkerFrame {
        SpeechWorkerFrame(kind: .shutdown)
    }

    public static func cancel(requestID: UInt64) -> SpeechWorkerFrame {
        SpeechWorkerFrame(kind: .cancel, requestID: requestID)
    }

    public static func synthesize(requestID: UInt64, request: SynthesisRequest) throws -> SpeechWorkerFrame {
        let payload = try JSONEncoder().encode(request)
        return SpeechWorkerFrame(kind: .synthesize, requestID: requestID, payload: payload)
    }

    public static func transcribeMetadata(
        requestID: UInt64,
        request: TranscriptionRequest
    ) throws -> SpeechWorkerFrame {
        let metadata = TranscriptionMetadata(
            sampleRate: request.sampleRate,
            language: request.language,
            sampleCount: request.samples.count)
        let payload = try JSONEncoder().encode(metadata)
        return SpeechWorkerFrame(kind: .transcribe, requestID: requestID, payload: payload)
    }

    public static func audio(
        requestID: UInt64,
        samples: ArraySlice<Float>
    ) throws -> SpeechWorkerFrame {
        var payload = Data()
        appendSamples(Array(samples), to: &payload)
        return SpeechWorkerFrame(kind: .audio, requestID: requestID, payload: payload)
    }

    public static func audioFrames(
        requestID: UInt64,
        samples: [Float]
    ) throws -> [SpeechWorkerFrame] {
        var frames: [SpeechWorkerFrame] = []
        var index = 0
        while index < samples.count {
            let end = min(index + maximumAudioFrameSampleCount, samples.count)
            frames.append(try audio(requestID: requestID, samples: samples[index..<end]))
            index = end
        }
        return frames
    }

    public static func transcriptionFrames(
        requestID: UInt64,
        request: TranscriptionRequest
    ) throws -> [SpeechWorkerFrame] {
        var frames = [try transcribeMetadata(requestID: requestID, request: request)]
        frames.append(contentsOf: try audioFrames(requestID: requestID, samples: request.samples))
        frames.append(SpeechWorkerFrame(kind: .end, requestID: requestID))
        return frames
    }

    public static func chunk(
        requestID: UInt64,
        chunk: SpeechAudioChunk
    ) throws -> SpeechWorkerFrame {
        let metadata = ChunkMetadata(
            sampleRate: chunk.sampleRate,
            startTime: chunk.startTime,
            words: chunk.words)
        let json = try JSONEncoder().encode(metadata)
        var payload = Data()
        appendLittleEndian(UInt32(json.count), to: &payload)
        payload.append(json)
        appendSamples(chunk.samples, to: &payload)
        return SpeechWorkerFrame(kind: .chunk, requestID: requestID, payload: payload)
    }

    public static func result(
        requestID: UInt64,
        result: TranscriptionResult
    ) throws -> SpeechWorkerFrame {
        let payload = try JSONEncoder().encode(result)
        return SpeechWorkerFrame(kind: .result, requestID: requestID, payload: payload)
    }

    public static func error(requestID: UInt64, error: Error) -> SpeechWorkerFrame {
        let speech: SpeechError
        if let existing = error as? SpeechError {
            speech = existing
        } else if error is CancellationError {
            speech = .engineFailure("Cancelled")
        } else {
            speech = .engineFailure(error.localizedDescription)
        }
        let payload = SpeechErrorPayload(
            error: speech, message: speech.errorDescription ?? "Speech worker failed")
        let encoded = (try? JSONEncoder().encode(payload)) ?? Data()
        return SpeechWorkerFrame(kind: .error, requestID: requestID, payload: encoded)
    }

    public func decodedSynthesisRequest() throws -> SynthesisRequest {
        try decode(SynthesisRequest.self, from: payload)
    }

    public func decodedTranscriptionMetadata() throws -> (
        sampleRate: Int, language: SpeechLanguage?, sampleCount: Int
    ) {
        let decoded = try decode(TranscriptionMetadata.self, from: payload)
        return (decoded.sampleRate, decoded.language, decoded.sampleCount)
    }

    public func decodedAudioSamples() throws -> [Float] {
        try Self.decodeSamples(payload)
    }

    public func decodedChunk() throws -> SpeechAudioChunk {
        let (metadata, audio) = try splitEnvelope(payload)
        let decoded = try decode(ChunkMetadata.self, from: metadata)
        let samples = try Self.decodeSamples(audio)
        return SpeechAudioChunk(
            samples: samples,
            sampleRate: decoded.sampleRate,
            startTime: decoded.startTime,
            words: decoded.words)
    }

    public func decodedResult() throws -> TranscriptionResult {
        try decode(TranscriptionResult.self, from: payload)
    }

    public func decodedError() throws -> SpeechError {
        let payload = try decode(SpeechErrorPayload.self, from: payload)
        return payload.error ?? .engineFailure(payload.message)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw SpeechWorkerFrameError.malformedPayload(error.localizedDescription)
        }
    }

    private func splitEnvelope(_ data: Data) throws -> (Data, Data) {
        guard data.count >= 4 else {
            throw SpeechWorkerFrameError.malformedPayload("missing metadata length")
        }
        let length = readLittleEndianUInt32(data, at: 0)
        guard Int(length) <= data.count - 4 else {
            throw SpeechWorkerFrameError.malformedPayload("metadata exceeds payload")
        }
        let body = data.startIndex + 4
        let metadata = data.subdata(in: body..<(body + Int(length)))
        let audio = data.subdata(in: (body + Int(length))..<data.endIndex)
        return (metadata, audio)
    }

    private static func decodeSamples(_ data: Data) throws -> [Float] {
        guard data.count % MemoryLayout<Float>.size == 0 else {
            throw SpeechWorkerFrameError.malformedPayload("audio byte count is not a multiple of 4")
        }
        let count = data.count / MemoryLayout<Float>.size
        var samples = [Float](repeating: 0, count: count)
        _ = samples.withUnsafeMutableBytes { destination in
            data.copyBytes(to: destination)
        }
        return samples
    }
}

public enum SpeechWorkerFrameCodec {
    public static func readFrame(from handle: FileHandle) throws -> SpeechWorkerFrame? {
        guard let header = try read(handle, count: SpeechWorkerFrame.headerByteCount) else {
            return nil
        }
        guard header.count == SpeechWorkerFrame.headerByteCount else {
            throw SpeechWorkerFrameError.truncatedHeader(
                expected: SpeechWorkerFrame.headerByteCount, actual: header.count)
        }
        let version = header[header.startIndex]
        guard version == SpeechWorkerFrame.version else {
            throw SpeechWorkerFrameError.invalidVersion(version)
        }
        let kindRaw = header[header.startIndex + 1]
        guard let kind = SpeechWorkerFrameKind(rawValue: kindRaw) else {
            throw SpeechWorkerFrameError.unknownKind(kindRaw)
        }
        let flags = UInt16(header[header.startIndex + 2])
            | (UInt16(header[header.startIndex + 3]) << 8)
        guard flags == 0 else {
            throw SpeechWorkerFrameError.reservedFlags(flags)
        }
        let requestID = readLittleEndianUInt64(header, at: 4)
        let length = Int(readLittleEndianUInt32(header, at: 12))
        guard length <= SpeechWorkerFrame.maximumPayloadByteCount else {
            throw SpeechWorkerFrameError.oversizedPayload(length)
        }
        var payload = Data()
        if length > 0 {
            guard let body = try read(handle, count: length) else {
                throw SpeechWorkerFrameError.truncatedPayload(expected: length, actual: 0)
            }
            guard body.count == length else {
                throw SpeechWorkerFrameError.truncatedPayload(expected: length, actual: body.count)
            }
            payload = body
        }
        return SpeechWorkerFrame(kind: kind, requestID: requestID, payload: payload)
    }

    public static func writeFrame(_ frame: SpeechWorkerFrame, to handle: FileHandle) throws {
        let descriptor = handle.fileDescriptor
        if descriptor >= 0, fcntl(descriptor, F_SETNOSIGPIPE, 1) == -1 {
            throw SpeechWorkerFrameError.writeFailed(String(cString: strerror(errno)))
        }
        do {
            try handle.write(contentsOf: frame.encoded())
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == EPIPE {
            throw SpeechWorkerFrameError.writeFailed("Broken pipe")
        } catch {
            throw SpeechWorkerFrameError.writeFailed(error.localizedDescription)
        }
    }

    private static func read(_ handle: FileHandle, count: Int) throws -> Data? {
        var data = Data()
        while data.count < count {
            let ended: Bool = try autoreleasepool {
                let chunk = try handle.read(upToCount: count - data.count) ?? Data()
                if chunk.isEmpty {
                    return true
                }
                data.append(chunk)
                return false
            }
            if ended {
                if data.isEmpty {
                    return nil
                }
                return data
            }
        }
        return data
    }
}

private struct SpeechErrorPayload: Codable, Sendable {
    var error: SpeechError?
    var message: String
}

private struct ChunkMetadata: Codable, Sendable {
    var sampleRate: Int
    var startTime: Double
    var words: [SpeechWord]
}

private struct TranscriptionMetadata: Codable, Sendable {
    var sampleRate: Int
    var language: SpeechLanguage?
    var sampleCount: Int
}

private func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
    var little = value.littleEndian
    withUnsafeBytes(of: &little) { bytes in
        data.append(contentsOf: bytes)
    }
}

private func appendSamples(_ samples: [Float], to data: inout Data) {
    let byteCount = samples.count * MemoryLayout<Float>.size
    guard byteCount > 0 else { return }
    let start = data.count
    data.count = start + byteCount
    data.withUnsafeMutableBytes { destination in
        let target = destination.baseAddress!.advanced(by: start)
        samples.withUnsafeBytes { source in
            target.copyMemory(from: source.baseAddress!, byteCount: byteCount)
        }
    }
}

private func readLittleEndianUInt32(_ data: Data, at offset: Int) -> UInt32 {
    let start = data.startIndex + offset
    let b0 = UInt32(data[start])
    let b1 = UInt32(data[start + 1])
    let b2 = UInt32(data[start + 2])
    let b3 = UInt32(data[start + 3])
    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

private func readLittleEndianUInt64(_ data: Data, at offset: Int) -> UInt64 {
    let lower = UInt64(readLittleEndianUInt32(data, at: offset))
    let upper = UInt64(readLittleEndianUInt32(data, at: offset + 4))
    return lower | (upper << 32)
}
