import CryptoKit
import Darwin
import Foundation
import os
@testable import AmapoaniSpeech

struct HTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
}

enum HTTPReply: Sendable {
    case data(Data, status: Int, honorRange: Bool)
    case status(Int, String)
    case response(status: Int, headers: [String: String], body: Data)
    case drop(Data, after: Int)
    case stream(Data, chunkSize: Int, delayMilliseconds: UInt64, honorRange: Bool)

    static func ok(_ data: Data) -> HTTPReply {
        .data(data, status: 200, honorRange: true)
    }

    static func ok(_ text: String) -> HTTPReply {
        .data(Data(text.utf8), status: 200, honorRange: true)
    }
}

final class TestHTTPServer: @unchecked Sendable {
    typealias Handler = @Sendable (HTTPRequest) -> HTTPReply

    private let listenerFD: Int32
    private let handler: Handler
    private let requestStore = OSAllocatedUnfairLock(initialState: [HTTPRequest]())
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    private let clients = DispatchQueue(label: "test-http-server.clients", attributes: .concurrent)
    let port: UInt16

    init(handler: @escaping Handler) throws {
        self.handler = handler
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw ModelLibraryError.ioFailed("socket failed")
        }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            throw ModelLibraryError.ioFailed("bind failed")
        }
        guard listen(fd, 16) == 0 else {
            close(fd)
            throw ModelLibraryError.ioFailed("listen failed")
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(fd, sockaddrPointer, &length)
            }
        }
        guard nameResult == 0 else {
            close(fd)
            throw ModelLibraryError.ioFailed("getsockname failed")
        }
        self.listenerFD = fd
        self.port = UInt16(bigEndian: actual.sin_port)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            acceptLoop()
        }
    }

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    func requests() -> [HTTPRequest] {
        requestStore.withLock { $0 }
    }

    func clearRequests() {
        requestStore.withLock { $0.removeAll() }
    }

    func stop() {
        let alreadyStopped = stopped.withLock { value -> Bool in
            if value { return true }
            value = true
            return false
        }
        if alreadyStopped { return }
        shutdown(listenerFD, SHUT_RDWR)
        close(listenerFD)
    }

    deinit {
        stop()
    }

    private func acceptLoop() {
        while !stopped.withLock({ $0 }) {
            let client = accept(listenerFD, nil, nil)
            if client < 0 {
                if stopped.withLock({ $0 }) { return }
                continue
            }
            var noSignal: Int32 = 1
            setsockopt(
                client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal,
                socklen_t(MemoryLayout<Int32>.size))
            clients.async { [self] in
                handle(client)
            }
        }
    }

    private func handle(_ client: Int32) {
        defer { close(client) }
        guard let request = readRequest(client) else { return }
        requestStore.withLock { $0.append(request) }
        let reply = handler(request)
        switch reply {
        case .data(let body, let requestedStatus, let honorRange):
            let resolved = rangeReply(
                body: body, request: request, status: requestedStatus, honorRange: honorRange)
            sendResponse(
                client,
                status: resolved.status,
                headers: resolved.headers,
                body: resolved.body,
                dropAfter: nil,
                chunkSize: nil,
                delayMilliseconds: 0)
        case .status(let code, let text):
            let body = Data(text.utf8)
            sendResponse(
                client, status: code, headers: ["Content-Type": "text/plain"], body: body,
                dropAfter: nil, chunkSize: nil, delayMilliseconds: 0)
        case .response(let status, let headers, let body):
            sendResponse(
                client, status: status, headers: headers, body: body,
                dropAfter: nil, chunkSize: nil, delayMilliseconds: 0)
        case .drop(let body, let after):
            sendResponse(
                client,
                status: 200,
                headers: ["Accept-Ranges": "bytes"],
                body: body,
                dropAfter: after,
                chunkSize: nil,
                delayMilliseconds: 0)
        case .stream(let body, let chunkSize, let delayMilliseconds, let honorRange):
            let resolved = rangeReply(
                body: body, request: request, status: 200, honorRange: honorRange)
            sendResponse(
                client,
                status: resolved.status,
                headers: resolved.headers,
                body: resolved.body,
                dropAfter: nil,
                chunkSize: chunkSize,
                delayMilliseconds: delayMilliseconds)
        }
    }

    private func readRequest(_ client: Int32) -> HTTPRequest? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 65_536 {
            let count = buffer.withUnsafeMutableBytes { raw in
                recv(client, raw.baseAddress, raw.count, 0)
            }
            if count <= 0 { break }
            data.append(contentsOf: buffer[0..<count])
            if let headerRange = data.range(of: Data("\r\n\r\n".utf8)) {
                data = data.subdata(in: 0..<headerRange.lowerBound)
                break
            }
        }
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            return nil
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ").map(String.init)
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return HTTPRequest(method: parts[0], path: parts[1], headers: headers)
    }

    private func rangeReply(
        body: Data,
        request: HTTPRequest,
        status: Int,
        honorRange: Bool
    ) -> (status: Int, headers: [String: String], body: Data) {
        var headers = [
            "Accept-Ranges": "bytes",
            "Content-Type": "application/octet-stream",
        ]
        guard honorRange, status == 200, let range = request.headers["range"] else {
            headers["Content-Length"] = "\(body.count)"
            return (status, headers, body)
        }
        let prefix = "bytes="
        guard range.hasPrefix(prefix) else {
            headers["Content-Length"] = "\(body.count)"
            return (status, headers, body)
        }
        let spec = String(range.dropFirst(prefix.count))
        let pieces = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard let startText = pieces.first, let start = Int(startText) else {
            headers["Content-Length"] = "\(body.count)"
            return (status, headers, body)
        }
        if start >= body.count {
            headers["Content-Range"] = "bytes */\(body.count)"
            headers["Content-Length"] = "0"
            return (416, headers, Data())
        }
        let end: Int
        if pieces.count > 1, let explicitEnd = Int(pieces[1]) {
            end = min(explicitEnd, body.count - 1)
        } else {
            end = body.count - 1
        }
        let slice = body.subdata(in: start..<(end + 1))
        headers["Content-Range"] = "bytes \(start)-\(end)/\(body.count)"
        headers["Content-Length"] = "\(slice.count)"
        return (206, headers, slice)
    }

    private func sendResponse(
        _ client: Int32,
        status: Int,
        headers: [String: String],
        body: Data,
        dropAfter: Int?,
        chunkSize: Int?,
        delayMilliseconds: UInt64
    ) {
        var responseHeaders = headers
        if responseHeaders["Content-Length"] == nil {
            responseHeaders["Content-Length"] = "\(body.count)"
        }
        responseHeaders["Connection"] = "close"
        let reason = status == 200 ? "OK" : status == 206 ? "Partial Content" : status == 416 ? "Range Not Satisfiable" : "Error"
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        for key in responseHeaders.keys.sorted() {
            head += "\(key): \(responseHeaders[key]!)\r\n"
        }
        head += "\r\n"
        let headData = Data(head.utf8)
        if !sendAll(client, headData) { return }
        if let dropAfter {
            let prefix = body.prefix(max(0, min(dropAfter, body.count)))
            _ = sendAll(client, Data(prefix))
            usleep(30_000)
            return
        }
        if let chunkSize, chunkSize > 0 {
            var offset = 0
            while offset < body.count {
                let end = min(offset + chunkSize, body.count)
                let chunk = body.subdata(in: offset..<end)
                if !sendAll(client, chunk) { return }
                offset = end
                if offset < body.count, delayMilliseconds > 0 {
                    usleep(UInt32(delayMilliseconds * 1000))
                }
            }
        } else {
            _ = sendAll(client, body)
        }
    }

    private func sendAll(_ client: Int32, _ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        var sent = 0
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            while sent < raw.count {
                let result = send(client, base.advanced(by: sent), raw.count - sent, 0)
                if result <= 0 { return false }
                sent += result
            }
            return true
        }
    }
}

func makeTempDirectory(_ name: String = "model-library") throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func sha256Hex(fileAt url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

func makeAssetSet(
    capability: ModelCapability,
    repository: String = "Test/models",
    files: [(path: String, data: Data, revision: String)]
) -> ModelAssetSet {
    ModelAssetSet(
        capability: capability,
        repository: repository,
        files: files.sorted { $0.path < $1.path }.map { file in
            ModelFile(
                remotePath: file.path,
                localPath: file.path,
                revision: file.revision,
                size: Int64(file.data.count),
                hashKind: .sha256,
                hashValue: sha256Hex(file.data),
                gitObjectID: "")
        })
}

func makeCatalogFile(
    remotePath: String,
    localPath: String? = nil,
    data: Data,
    revision: String,
    hashKind: ModelHashKind = .sha256,
    gitObjectID: String = "",
    lfsObjectID: String? = nil
) -> ModelFile {
    let resolvedLocal = localPath ?? remotePath
    let hashValue: String
    switch hashKind {
    case .sha256:
        hashValue = sha256Hex(data)
    case .gitBlobOid:
        hashValue = gitBlobOID(data)
    }
    return ModelFile(
        remotePath: remotePath,
        localPath: resolvedLocal,
        revision: revision,
        size: Int64(data.count),
        hashKind: hashKind,
        hashValue: hashValue,
        gitObjectID: gitObjectID,
        lfsObjectID: lfsObjectID)
}

func gitBlobOID(_ data: Data) -> String {
    var payload = Data("blob \(data.count)\u{0}".utf8)
    payload.append(data)
    return Insecure.SHA1.hash(data: payload).map { String(format: "%02x", $0) }.joined()
}

func writeFile(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

func snapshotFiles(in root: URL) throws -> [String: String] {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(
        at: root,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [])
    else { return [:] }
    var result: [String: String] = [:]
    let prefix = root.standardizedFileURL.path + "/"
    for case let url as URL in enumerator {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey])
        guard values.isRegularFile == true else { continue }
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(prefix) else { continue }
        result[String(path.dropFirst(prefix.count))] = try sha256Hex(fileAt: url)
    }
    return result
}

func relativeFiles(in root: URL) throws -> Set<String> {
    Set(try snapshotFiles(in: root).keys)
}

func totalFileSize(in root: URL) throws -> Int64 {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(
        at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
    else { return 0 }
    var total: Int64 = 0
    for case let url as URL in enumerator {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { continue }
        total += Int64(values.fileSize ?? 0)
    }
    return total
}

func waitUntil(
    timeout: TimeInterval = 5,
    intervalNanoseconds: UInt64 = 10_000_000,
    _ condition: @escaping @Sendable () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: intervalNanoseconds)
    }
    return await condition()
}

func makeLibrary(
    root: URL,
    catalogs: [ModelCapability: ModelAssetSet],
    baseURL: URL = URL(string: "http://127.0.0.1:9")!,
    searchLocations: [URL] = [],
    fluidAudioCaches: [URL] = [],
    huggingFaceCaches: [URL] = [],
    environment: ModelLibraryEnvironment = ModelLibraryEnvironment(),
    hashCache: ModelHashCache = ModelHashCache()
) -> ModelLibrary {
    let configuration = ModelLibraryConfiguration(
        modelRoot: root,
        searchLocations: searchLocations,
        baseURL: baseURL,
        fluidAudioCaches: fluidAudioCaches,
        huggingFaceCaches: huggingFaceCaches)
    return ModelLibrary(
        configuration: configuration,
        catalogs: catalogs,
        environment: environment,
        hashCache: hashCache)
}

actor AsyncGate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if open { return }
        await withCheckedContinuation { continuation in
            if open {
                continuation.resume()
            } else {
                waiters.append(continuation)
            }
        }
    }

    func release() {
        open = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

final class MutableBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func get() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

func reasonContains(_ state: ModelState, _ fragments: [String]) -> Bool {
    guard case .failed(let reason) = state else { return false }
    return fragments.allSatisfy { reason.localizedCaseInsensitiveContains($0) }
}
