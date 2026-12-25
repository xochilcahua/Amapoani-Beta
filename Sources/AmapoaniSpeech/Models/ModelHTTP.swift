import Foundation
import Synchronization

enum ModelHTTP {
    static let maxAttempts = 3
    static let maxRetryAfterSeconds: TimeInterval = 5

    struct RetryableStatus: Error {
        let status: Int
        let retryAfter: TimeInterval?
    }

    static func download(
        url: URL,
        partialURL: URL,
        rootDirectory: URL,
        existingBytes: Int64,
        expectedSize: Int64,
        displayPath: String,
        sessionInvalidator: @escaping @Sendable () -> Void,
        onProgress: @escaping @Sendable (Int64) -> Void,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void
    ) async throws -> Int64 {
        var attempt = 0
        while true {
            attempt += 1
            do {
                return try await downloadOnce(
                    url: url,
                    partialURL: partialURL,
                    rootDirectory: rootDirectory,
                    existingBytes: existingBytes,
                    expectedSize: expectedSize,
                    displayPath: displayPath,
                    onProgress: onProgress,
                    onInvalidated: sessionInvalidator)
            } catch let error as RetryableStatus {
                guard attempt < maxAttempts else {
                    throw ModelLibraryError.downloadFailed(
                        path: displayPath, detail: "HTTP \(error.status) after \(attempt) attempts")
                }
                let delay = min(max(0, error.retryAfter ?? 1), maxRetryAfterSeconds)
                try await sleep(delay)
            }
        }
    }

    private static func downloadOnce(
        url: URL,
        partialURL: URL,
        rootDirectory: URL,
        existingBytes: Int64,
        expectedSize: Int64,
        displayPath: String,
        onProgress: @escaping @Sendable (Int64) -> Void,
        onInvalidated: @escaping @Sendable () -> Void
    ) async throws -> Int64 {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if existingBytes > 0 {
            request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
        }
        let delegate = ModelDownloadDelegate(
            partialURL: partialURL,
            rootDirectory: rootDirectory,
            initialBytes: existingBytes,
            expectedSize: expectedSize,
            displayPath: displayPath,
            onProgress: onProgress,
            onInvalidated: onInvalidated)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 60
        let queue = OperationQueue()
        queue.name = "amapoani.model-download"
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: queue)
        let task = session.dataTask(with: request)
        delegate.attach(task: task, session: session)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                delegate.setContinuation(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

final class ModelDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct State {
        var handle: FileHandle?
        var written: Int64 = 0
        var continuation: CheckedContinuation<Int64, Error>?
        var result: Result<Int64, Error>?
        var responseStatus = 0
        var task: URLSessionDataTask?
        var session: URLSession?
    }

    private let partialURL: URL
    private let rootDirectory: URL
    private let initialBytes: Int64
    private let expectedSize: Int64
    private let displayPath: String
    private let onProgress: @Sendable (Int64) -> Void
    private let onInvalidated: @Sendable () -> Void
    private let state = Mutex(State())

    init(
        partialURL: URL,
        rootDirectory: URL,
        initialBytes: Int64,
        expectedSize: Int64,
        displayPath: String,
        onProgress: @escaping @Sendable (Int64) -> Void,
        onInvalidated: @escaping @Sendable () -> Void
    ) {
        self.partialURL = partialURL
        self.rootDirectory = rootDirectory
        self.initialBytes = initialBytes
        self.expectedSize = expectedSize
        self.displayPath = displayPath
        self.onProgress = onProgress
        self.onInvalidated = onInvalidated
    }

    func attach(task: URLSessionDataTask, session: URLSession) {
        state.withLock { state in
            state.task = task
            state.session = session
        }
    }

    func setContinuation(_ continuation: CheckedContinuation<Int64, Error>) {
        let early = state.withLock { state -> Result<Int64, Error>? in
            if let result = state.result { return result }
            state.continuation = continuation
            return nil
        }
        if let early {
            continuation.resume(with: early)
        }
    }

    private func finish(_ result: Result<Int64, Error>) {
        let continuation = state.withLock {
            state -> CheckedContinuation<Int64, Error>? in
            guard state.result == nil else { return nil }
            state.result = result
            if let handle = state.handle {
                try? handle.close()
                state.handle = nil
            }
            let waiting = state.continuation
            state.continuation = nil
            return waiting
        }
        continuation?.resume(with: result)
    }

    private func openHandle(offset: Int64) throws {
        let fm = FileManager.default
        try ModelPathSafety.ensureNoSymlink(path: partialURL, root: rootDirectory)
        try fm.createDirectory(
            at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ModelPathSafety.ensureNoSymlink(path: partialURL, root: rootDirectory)
        if offset == 0 {
            if fm.fileExists(atPath: partialURL.path) {
                try fm.removeItem(at: partialURL)
            }
            guard fm.createFile(atPath: partialURL.path, contents: nil) else {
                throw ModelLibraryError.ioFailed("Could not create \(partialURL.path)")
            }
            let handle = try FileHandle(forWritingTo: partialURL)
            try handle.truncate(atOffset: 0)
            try handle.seekToEnd()
            state.withLock { state in
                state.handle = handle
                state.written = 0
            }
            return
        }
        if !fm.fileExists(atPath: partialURL.path) {
            guard fm.createFile(atPath: partialURL.path, contents: nil) else {
                throw ModelLibraryError.ioFailed("Could not create \(partialURL.path)")
            }
        }
        let handle = try FileHandle(forWritingTo: partialURL)
        let current = try handle.seekToEnd()
        guard Int64(current) == offset else {
            try? handle.close()
            throw ModelLibraryError.downloadFailed(
                path: displayPath, detail: "partial file size changed")
        }
        state.withLock { state in
            state.handle = handle
            state.written = offset
        }
    }

    private func contentRangeStarts(at offset: Int64, header: String) -> Bool {
        let prefix = "bytes "
        guard header.hasPrefix(prefix) else { return false }
        let rest = header.dropFirst(prefix.count)
        guard let dash = rest.firstIndex(of: "-") else { return false }
        return Int64(rest[..<dash]) == offset
    }

    private func parseRetryAfter(_ header: String?) -> TimeInterval? {
        guard let header = header?.trimmingCharacters(in: .whitespacesAndNewlines),
            !header.isEmpty
        else { return nil }
        if let seconds = Double(header) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: header) else { return nil }
        return max(0, date.timeIntervalSinceNow)
    }

    private func looksLikeHTML(_ data: Data, written: Int64) -> Bool {
        guard written == 0 else { return false }
        let prefix = String(data: data.prefix(64), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return prefix.hasPrefix("<!doctype html") || prefix.hasPrefix("<html")
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            finish(.failure(ModelLibraryError.unexpectedPage(path: displayPath)))
            completionHandler(.cancel)
            return
        }
        state.withLock { $0.responseStatus = http.statusCode }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        let isHTML =
            contentType.contains("text/html") || contentType.contains("application/xhtml")
        switch http.statusCode {
        case 200, 206:
            if isHTML {
                finish(.failure(ModelLibraryError.unexpectedPage(path: displayPath)))
                completionHandler(.cancel)
                return
            }
        default:
            break
        }
        switch http.statusCode {
        case 200:
            do {
                try openHandle(offset: 0)
                completionHandler(.allow)
            } catch {
                finish(.failure(error))
                completionHandler(.cancel)
            }
        case 206:
            let offset = initialBytes
            if offset > 0, let range = http.value(forHTTPHeaderField: "Content-Range"),
                !contentRangeStarts(at: offset, header: range)
            {
                finish(.failure(ModelLibraryError.downloadFailed(path: displayPath, detail: "unexpected range")))
                completionHandler(.cancel)
                return
            }
            do {
                try openHandle(offset: offset)
                completionHandler(.allow)
            } catch {
                finish(.failure(error))
                completionHandler(.cancel)
            }
        case 404:
            finish(.failure(ModelLibraryError.notFound(path: displayPath)))
            completionHandler(.cancel)
        case 416:
            finish(.failure(ModelLibraryError.rangeNotSatisfiable(path: displayPath)))
            completionHandler(.cancel)
        case 429, 500...599:
            finish(
                .failure(
                    ModelHTTP.RetryableStatus(
                        status: http.statusCode,
                        retryAfter: parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After")))))
            completionHandler(.cancel)
        default:
            finish(
                .failure(
                    ModelLibraryError.downloadFailed(
                        path: displayPath, detail: "HTTP \(http.statusCode)")))
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var progress: Int64?
        var failure: Error?
        state.withLock { state in
            guard state.result == nil else { return }
            do {
                if looksLikeHTML(data, written: state.written) {
                    throw ModelLibraryError.unexpectedPage(path: displayPath)
                }
                try ModelPathSafety.ensureNoSymlink(path: partialURL, root: rootDirectory)
                guard let handle = state.handle else {
                    throw ModelLibraryError.ioFailed("Download file handle was closed")
                }
                try handle.write(contentsOf: data)
                state.written += Int64(data.count)
                if expectedSize > 0, state.written > expectedSize {
                    throw ModelLibraryError.downloadFailed(
                        path: displayPath, detail: "received more bytes than expected")
                }
                progress = state.written
            } catch {
                if ModelReceipt.isDiskFull(error) {
                    failure = ModelLibraryError.diskFull(path: displayPath)
                } else {
                    failure = error
                }
            }
        }
        if let failure {
            finish(.failure(failure))
            dataTask.cancel()
        }
        if let progress {
            onProgress(progress)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let snapshot = state.withLock { state in
            (finished: state.result != nil, written: state.written, status: state.responseStatus)
        }
        if snapshot.finished { return }
        if let error {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                finish(.failure(CancellationError()))
            } else if error is URLError {
                finish(.failure(ModelLibraryError.noConnection(path: displayPath)))
            } else {
                finish(
                    .failure(
                        ModelLibraryError.downloadFailed(
                            path: displayPath, detail: error.localizedDescription)))
            }
            return
        }
        if snapshot.status == 200 || snapshot.status == 206 {
            finish(.success(snapshot.written))
        } else {
            finish(
                .failure(
                    ModelLibraryError.downloadFailed(
                        path: displayPath, detail: "HTTP \(snapshot.status)")))
        }
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        onInvalidated()
    }
}
