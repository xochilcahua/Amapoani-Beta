import Foundation
import Testing
@testable import AmapoaniSpeech

@Suite("Model download cancellation", .serialized)
struct ModelDownloadCancellationTests {
    static func makeDelegate(in root: URL) -> ModelDownloadDelegate {
        ModelDownloadDelegate(
            partialURL: root.appendingPathComponent("partial.bin"),
            rootDirectory: root,
            initialBytes: 0,
            expectedSize: 0,
            displayPath: "partial.bin",
            onProgress: { _ in },
            onInvalidated: {})
    }

    static func awaitResume(
        _ delegate: ModelDownloadDelegate,
        timeoutSeconds: Double = 2
    ) async -> Result<Int64, Error>? {
        let box = MutableBox<Result<Int64, Error>?>(nil)
        let task = Task {
            do {
                let value = try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<Int64, Error>) in
                    delegate.setContinuation(continuation)
                }
                box.set(.success(value))
            } catch {
                box.set(.failure(error))
            }
        }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let result = box.get() {
                task.cancel()
                return result
            }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        task.cancel()
        return nil
    }

    @Test("A download that ends before its continuation exists still resumes")
    func earlyResultIsDelivered() async throws {
        let root = try makeTempDirectory("http-early")
        defer { try? FileManager.default.removeItem(at: root) }
        let delegate = Self.makeDelegate(in: root)
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "http://127.0.0.1:1/never")!)
        delegate.urlSession(session, task: task, didCompleteWithError: URLError(.cancelled))
        let result = await Self.awaitResume(delegate)
        let resolved = try #require(result)
        switch resolved {
        case .success:
            Issue.record("a cancelled download must not succeed")
        case .failure(let error):
            #expect(error is CancellationError)
        }
        session.invalidateAndCancel()
    }

    @Test("A download that succeeds before its continuation exists delivers the byte count")
    func earlySuccessIsDelivered() async throws {
        let root = try makeTempDirectory("http-early-success")
        defer { try? FileManager.default.removeItem(at: root) }
        let delegate = Self.makeDelegate(in: root)
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "http://127.0.0.1:1/never")!)
        let response = HTTPURLResponse(
            url: URL(string: "http://127.0.0.1:1/never")!,
            statusCode: 200, httpVersion: nil, headerFields: nil)!
        delegate.urlSession(session, dataTask: task, didReceive: response) { _ in }
        delegate.urlSession(session, task: task, didCompleteWithError: nil)
        let result = await Self.awaitResume(delegate)
        let resolved = try #require(result)
        #expect(try resolved.get() == 0)
        session.invalidateAndCancel()
    }

    @Test("One thousand cancels at random moments all end")
    func thousandRandomCancels() async throws {
        let root = try makeTempDirectory("http-random-cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data((0..<65_536).map { UInt8($0 % 251) })
        let server = try TestHTTPServer { _ in
            .stream(data, chunkSize: 1_024, delayMilliseconds: 1, honorRange: true)
        }
        defer { server.stop() }
        var generator = SystemRandomNumberGenerator()
        var unfinished = 0
        for index in 0..<1_000 {
            let partial = root.appendingPathComponent("partial-\(index).bin")
            let box = MutableBox<Result<Int64, Error>?>(nil)
            let task = Task {
                do {
                    let value = try await ModelHTTP.download(
                        url: server.baseURL.appendingPathComponent("model.bin"),
                        partialURL: partial,
                        rootDirectory: root,
                        existingBytes: 0,
                        expectedSize: Int64(data.count),
                        displayPath: "model.bin",
                        sessionInvalidator: {},
                        onProgress: { _ in },
                        sleep: { _ in })
                    box.set(.success(value))
                } catch {
                    box.set(.failure(error))
                }
            }
            let delayMicroseconds = UInt64.random(in: 0...4_000, using: &generator)
            try? await Task.sleep(nanoseconds: delayMicroseconds * 1_000)
            task.cancel()
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline, box.get() == nil {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
            if box.get() == nil {
                unfinished += 1
                task.cancel()
            }
        }
        #expect(unfinished == 0)
    }
}
