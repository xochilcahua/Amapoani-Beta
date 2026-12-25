import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Speech worker process", .serialized)
struct SpeechWorkerProcessTests {
    @Test("fake-reading serves framed synthesis")
    func fakeReadingServesSynthesis() async throws {
        let worker = try RunningWorker(arguments: [
            "fake-reading", "--chunk-count", "3", "--samples-per-chunk", "400",
            "--first-chunk-delay-ms", "2", "--chunk-delay-ms", "2",
        ])
        let ready = try #require(try await worker.readFrame())
        #expect(ready.kind == .ready)
        #expect(ready.requestID == 0)

        let text = "Hello framed world."
        try worker.send(try SpeechWorkerFrame.synthesize(
            requestID: 7, request: SynthesisRequest(text: text)))
        var chunks: [SpeechAudioChunk] = []
        var sawEnd = false
        while let frame = try await worker.readFrame() {
            if frame.kind == .chunk {
                #expect(frame.requestID == 7)
                chunks.append(try frame.decodedChunk())
            } else if frame.kind == .end {
                #expect(frame.requestID == 7)
                sawEnd = true
                break
            } else {
                Issue.record("unexpected frame \(frame.kind)")
                break
            }
        }
        #expect(sawEnd)
        #expect(chunks.count == 3)
        #expect(chunks.allSatisfy { $0.sampleRate == 24_000 && $0.samples.count == 400 })
        #expect(chunks.flatMap(\.words).contains { $0.range.substring(in: text) == "Hello" })
        #expect(chunks[0].startTime == 0)
        #expect(chunks[1].startTime > chunks[0].startTime)

        try worker.send(try SpeechWorkerFrame.synthesize(
            requestID: 8, request: SynthesisRequest(text: "Second request.")))
        var secondEnd = false
        while let frame = try await worker.readFrame() {
            if frame.kind == .chunk {
                #expect(frame.requestID == 8)
            } else if frame.kind == .end {
                #expect(frame.requestID == 8)
                secondEnd = true
                break
            } else if frame.kind == .error {
                Issue.record("unexpected error \(try frame.decodedError())")
                break
            }
        }
        #expect(secondEnd)
        worker.closeInput()
        #expect(try await worker.waitForExit() == 0)
    }

    @Test("fake-dictation serves framed transcription")
    func fakeDictationServesTranscription() async throws {
        let worker = try RunningWorker(arguments: ["fake-dictation", "--transcription-delay-ms", "2"])
        let ready = try #require(try await worker.readFrame())
        #expect(ready.kind == .ready)
        let samples = (0..<1600).map { Float(sin(Double($0) * 0.01)) * 0.2 }
        let request = TranscriptionRequest(samples: samples, sampleRate: 16_000, language: .english)
        for frame in try SpeechWorkerFrame.transcriptionFrames(requestID: 11, request: request) {
            try worker.send(frame)
        }
        let frame = try #require(try await worker.readFrame())
        #expect(frame.kind == .result)
        #expect(frame.requestID == 11)
        #expect(try frame.decodedResult() == FakeSpeechTranscriber.defaultResult)
        worker.closeInput()
        #expect(try await worker.waitForExit() == 0)
    }

    @Test("worker exits by itself when its input closes")
    func exitsOnInputClose() async throws {
        for mode in ["fake-reading", "fake-dictation"] {
            let worker = try RunningWorker(arguments: [mode])
            let ready = try #require(try await worker.readFrame())
            #expect(ready.kind == .ready)
            worker.closeInput()
            let status = try await worker.waitForExit(timeoutSeconds: 2)
            #expect(status == 0)
        }
    }

    @Test("truncated messages end in an error and exit, never a hang")
    func truncatedMessage() async throws {
        let worker = try RunningWorker(arguments: ["fake-reading"])
        #expect(try #require(try await worker.readFrame()).kind == .ready)
        var header: [UInt8] = [1, SpeechWorkerFrameKind.synthesize.rawValue, 0, 0]
        header.append(contentsOf: [1, 0, 0, 0, 0, 0, 0, 0])
        header.append(contentsOf: [100, 0, 0, 0])
        header.append(contentsOf: [1, 2, 3])
        try worker.sendRaw(Data(header))
        worker.closeInput()
        let frame = try #require(try await worker.readFrame(timeoutSeconds: 2))
        #expect(frame.kind == .error)
        #expect((try? frame.decodedError()) != nil)
        let status = try await worker.waitForExit(timeoutSeconds: 2)
        #expect(status != 0)

        let shortHeader = try RunningWorker(arguments: ["fake-reading"])
        #expect(try #require(try await shortHeader.readFrame()).kind == .ready)
        try shortHeader.sendRaw(Data([1, 2, 3, 4, 5]))
        shortHeader.closeInput()
        let shortFrame = try #require(try await shortHeader.readFrame(timeoutSeconds: 2))
        #expect(shortFrame.kind == .error)
        #expect(try await shortHeader.waitForExit(timeoutSeconds: 2) != 0)
    }

    @Test("oversized messages end in an error without allocating the payload")
    func oversizedMessage() async throws {
        let worker = try RunningWorker(arguments: ["fake-reading"])
        #expect(try #require(try await worker.readFrame()).kind == .ready)
        let tooBig = UInt32(SpeechWorkerFrame.maximumPayloadByteCount + 1)
        var header: [UInt8] = [1, SpeechWorkerFrameKind.synthesize.rawValue, 0, 0]
        header.append(contentsOf: [1, 0, 0, 0, 0, 0, 0, 0])
        header.append(contentsOf: [
            UInt8(tooBig & 0xFF), UInt8((tooBig >> 8) & 0xFF),
            UInt8((tooBig >> 16) & 0xFF), UInt8((tooBig >> 24) & 0xFF),
        ])
        try worker.sendRaw(Data(header))
        let frame = try #require(try await worker.readFrame(timeoutSeconds: 2))
        #expect(frame.kind == .error)
        #expect(try await worker.waitForExit(timeoutSeconds: 2) != 0)
    }

    @Test("random messages end in an error and exit")
    func randomMessage() async throws {
        let worker = try RunningWorker(arguments: ["fake-reading"])
        #expect(try #require(try await worker.readFrame()).kind == .ready)
        let random: [UInt8] = [
            0xDE, 0xAD, 0xBE, 0xEF, 0x11, 0x22, 0x33, 0x44,
            0x55, 0x66, 0x77, 0x88, 0x99, 0x00, 0xAB, 0xCD,
        ]
        try worker.sendRaw(Data(random))
        let frame = try #require(try await worker.readFrame(timeoutSeconds: 2))
        #expect(frame.kind == .error)
        #expect(try await worker.waitForExit(timeoutSeconds: 2) != 0)
    }

    @Test("malformed request payloads return an error and keep serving")
    func malformedRequestPayload() async throws {
        let worker = try RunningWorker(arguments: ["fake-reading"])
        #expect(try #require(try await worker.readFrame()).kind == .ready)
        let bad = SpeechWorkerFrame(
            kind: .synthesize, requestID: 4, payload: Data("{\"text\":".utf8))
        try worker.send(bad)
        let error = try #require(try await worker.readFrame(timeoutSeconds: 2))
        #expect(error.kind == .error)
        #expect(error.requestID == 4)
        #expect(try error.decodedError().errorDescription?.isEmpty == false)
        try worker.send(try SpeechWorkerFrame.synthesize(
            requestID: 5, request: SynthesisRequest(text: "Still alive.")))
        var sawEnd = false
        while let frame = try await worker.readFrame() {
            if frame.kind == .end, frame.requestID == 5 {
                sawEnd = true
                break
            }
        }
        #expect(sawEnd)
        worker.closeInput()
        #expect(try await worker.waitForExit() == 0)
    }

    @Test("fake startup failure sends an error and exits")
    func startupFailure() async throws {
        let worker = try RunningWorker(arguments: ["fake-reading", "--fail-start"])
        let frame = try #require(try await worker.readFrame(timeoutSeconds: 2))
        #expect(frame.kind == .error)
        #expect(frame.requestID == 0)
        #expect(try await worker.waitForExit(timeoutSeconds: 2) != 0)
    }

    @Test("unknown mode is refused")
    func unknownMode() async throws {
        let worker = try RunningWorker(arguments: ["nonsense"])
        let status = try await worker.waitForExit(timeoutSeconds: 2)
        #expect(status != 0)
    }

    @Test("missing model folder is refused")
    func missingModelFolder() async throws {
        let worker = try RunningWorker(arguments: ["reading"])
        let status = try await worker.waitForExit(timeoutSeconds: 2)
        #expect(status != 0)
    }

    @Test("shutdown frame ends the worker cleanly")
    func shutdownFrame() async throws {
        let worker = try RunningWorker(arguments: ["fake-reading"])
        #expect(try #require(try await worker.readFrame()).kind == .ready)
        try worker.send(.shutdown())
        let status = try await worker.waitForExit(timeoutSeconds: 2)
        #expect(status == 0)
    }

    @Test("unexpected client frame returns an error and keeps serving")
    func unexpectedClientFrame() async throws {
        let worker = try RunningWorker(arguments: ["fake-reading"])
        #expect(try #require(try await worker.readFrame()).kind == .ready)
        try worker.send(SpeechWorkerFrame(kind: .ready, requestID: 3))
        let error = try #require(try await worker.readFrame(timeoutSeconds: 2))
        #expect(error.kind == .error)
        #expect(error.requestID == 3)
        try worker.send(try SpeechWorkerFrame.synthesize(
            requestID: 6, request: SynthesisRequest(text: "Still serving.")))
        var sawEnd = false
        while let frame = try await worker.readFrame() {
            if frame.kind == .end, frame.requestID == 6 {
                sawEnd = true
                break
            }
        }
        #expect(sawEnd)
        worker.closeInput()
        #expect(try await worker.waitForExit() == 0)
    }
}
