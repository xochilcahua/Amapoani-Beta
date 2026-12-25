import Darwin
import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Speech worker framing and clock")
struct SpeechWorkerFrameTests {
    @Test("Header is versioned and fields round-trip in little endian")
    func headerFormat() throws {
        let frame = SpeechWorkerFrame(
            kind: .synthesize, requestID: 0x0102030405060708, payload: Data([0xAA, 0xBB, 0xCC]))
        let encoded = try frame.encoded()
        #expect(encoded.count == SpeechWorkerFrame.headerByteCount + 3)
        #expect(encoded[0] == 1)
        #expect(encoded[1] == SpeechWorkerFrameKind.synthesize.rawValue)
        #expect(encoded[2] == 0)
        #expect(encoded[3] == 0)
        #expect(Array(encoded[4..<12]) == [8, 7, 6, 5, 4, 3, 2, 1])
        #expect(Array(encoded[12..<16]) == [3, 0, 0, 0])
        #expect(Array(encoded[16...]) == [0xAA, 0xBB, 0xCC])
    }

    @Test("Chunk audio travels as raw little-endian samples, not JSON numbers")
    func rawAudioSamples() throws {
        let samples: [Float] = [0.25, -0.5, 0.125, 0]
        let words = [
            SpeechWord(
                text: "Hello", range: UTF16Range(location: 0, length: 5), startTime: 0,
                endTime: 0.5)
        ]
        let chunk = SpeechAudioChunk(
            samples: samples, sampleRate: 24_000, startTime: 1.25, words: words)
        let frame = try SpeechWorkerFrame.chunk(requestID: 9, chunk: chunk)
        let metadataLength = frame.payload.withUnsafeBytes { bytes -> Int in
            let b0 = UInt32(bytes[0])
            let b1 = UInt32(bytes[1])
            let b2 = UInt32(bytes[2])
            let b3 = UInt32(bytes[3])
            return Int(b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
        }
        #expect(frame.payload.count == 4 + metadataLength + samples.count * 4)
        let audio = frame.payload.suffix(samples.count * 4)
        var expected = Data()
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { expected.append(contentsOf: $0) }
        }
        #expect(Data(audio) == expected)
        let decoded = try frame.decodedChunk()
        #expect(decoded == chunk)
    }

    @Test("Synthesis and transcription requests round-trip")
    func requestRoundTrip() throws {
        let synthesis = SynthesisRequest(
            text: "Hello world.", voices: [.english: "af_heart"], language: .english, speed: 1.25)
        let synthFrame = try SpeechWorkerFrame.synthesize(requestID: 3, request: synthesis)
        #expect(try synthFrame.decodedSynthesisRequest() == synthesis)
        let samples: [Float] = [0.1, -0.2, 0.3, -0.4, 0.5]
        let request = TranscriptionRequest(samples: samples, sampleRate: 16_000, language: .spanish)
        let frames = try SpeechWorkerFrame.transcriptionFrames(requestID: 4, request: request)
        #expect(frames.map(\.kind) == [.transcribe, .audio, .end])
        let metadata = try frames[0].decodedTranscriptionMetadata()
        #expect(metadata.sampleRate == request.sampleRate)
        #expect(metadata.language == request.language)
        #expect(metadata.sampleCount == samples.count)
        #expect(try frames[1].decodedAudioSamples() == samples)
        #expect(frames[2].requestID == 4)
        let result = FakeSpeechTranscriber.defaultResult
        let resultFrame = try SpeechWorkerFrame.result(requestID: 4, result: result)
        #expect(try resultFrame.decodedResult() == result)
        let errorFrame = SpeechWorkerFrame.error(
            requestID: 5, error: SpeechError.unsupportedLanguage("de"))
        #expect(try errorFrame.decodedError() == .unsupportedLanguage("de"))
    }

    @Test("Malformed payloads are rejected")
    func malformedPayloads() {
        let synth = SpeechWorkerFrame(kind: .synthesize, requestID: 1, payload: Data("{}".utf8))
        #expect(throws: SpeechWorkerFrameError.self) {
            _ = try synth.decodedSynthesisRequest()
        }
        let transcribe = SpeechWorkerFrame(kind: .transcribe, requestID: 2, payload: Data([1, 2]))
        #expect(throws: SpeechWorkerFrameError.self) {
            _ = try transcribe.decodedTranscriptionMetadata()
        }
        let audio = SpeechWorkerFrame(kind: .audio, requestID: 3, payload: Data([1, 2, 3]))
        #expect(throws: SpeechWorkerFrameError.self) {
            _ = try audio.decodedAudioSamples()
        }
    }

    @Test("Reader rejects bad versions, kinds, flags, truncation and oversize")
    func frameReaderErrors() throws {
        func read(_ bytes: [UInt8]) throws -> SpeechWorkerFrame? {
            let pipe = Pipe()
            try pipe.fileHandleForWriting.write(contentsOf: Data(bytes))
            try pipe.fileHandleForWriting.close()
            return try SpeechWorkerFrameCodec.readFrame(from: pipe.fileHandleForReading)
        }
        #expect(try read([]) == nil)
        #expect(throws: SpeechWorkerFrameError.truncatedHeader(expected: 16, actual: 5)) {
            _ = try read([1, 2, 3, 4, 5])
        }
        #expect(throws: SpeechWorkerFrameError.invalidVersion(9)) {
            _ = try read([9, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        }
        #expect(throws: SpeechWorkerFrameError.unknownKind(99)) {
            _ = try read([1, 99, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        }
        #expect(throws: SpeechWorkerFrameError.reservedFlags(1)) {
            _ = try read([1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        }
        var oversized: [UInt8] = [1, 4, 0, 0]
        oversized.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0])
        let tooBig = UInt32(SpeechWorkerFrame.maximumPayloadByteCount + 1)
        oversized.append(contentsOf: [
            UInt8(tooBig & 0xFF), UInt8((tooBig >> 8) & 0xFF),
            UInt8((tooBig >> 16) & 0xFF), UInt8((tooBig >> 24) & 0xFF),
        ])
        #expect(
            throws: SpeechWorkerFrameError.oversizedPayload(
                SpeechWorkerFrame.maximumPayloadByteCount + 1)
        ) {
            _ = try read(oversized)
        }
        var truncatedPayload: [UInt8] = [1, 4, 0, 0]
        truncatedPayload.append(contentsOf: [1, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0, 0])
        truncatedPayload.append(contentsOf: [1, 2, 3])
        #expect(throws: SpeechWorkerFrameError.truncatedPayload(expected: 20, actual: 3)) {
            _ = try read(truncatedPayload)
        }
    }

    @Test("Encoder refuses payloads above the maximum frame size")
    func encoderOversize() {
        let frame = SpeechWorkerFrame(
            kind: .chunk, requestID: 1,
            payload: Data(count: SpeechWorkerFrame.maximumPayloadByteCount + 1))
        #expect(
            throws: SpeechWorkerFrameError.oversizedPayload(
                SpeechWorkerFrame.maximumPayloadByteCount + 1)
        ) {
            _ = try frame.encoded()
        }
    }

    @Test("System monotonic clock counts sleep using CLOCK_MONOTONIC_RAW")
    func systemClockUsesMonotonicRaw() async throws {
        let clock = SystemMonotonicClock()
        let before = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000
        let now = clock.nowMilliseconds()
        let after = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000
        #expect(now >= before)
        #expect(now <= after)
        try await Task.sleep(nanoseconds: 20_000_000)
        let later = clock.nowMilliseconds()
        #expect(later >= now + 10)
    }

    @Test("Injected clock only advances when told")
    func injectedClock() {
        let clock = TestMonotonicClock(1_000)
        #expect(clock.nowMilliseconds() == 1_000)
        clock.advance(by: 300_000)
        #expect(clock.nowMilliseconds() == 301_000)
    }
}
