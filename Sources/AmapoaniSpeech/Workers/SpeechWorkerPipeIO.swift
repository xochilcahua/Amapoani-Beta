import Darwin
import Foundation
import Synchronization

final class WorkerLatch: Sendable {
    private let done = Mutex(false)

    func finish() {
        done.withLock { $0 = true }
    }

    var isFinished: Bool {
        done.withLock { $0 }
    }
}

public final class SpeechWorkerPipeWriter: Sendable {
    private struct WriteRequest: Sendable {
        let data: Data
        let continuation: CheckedContinuation<Void, Error>
    }

    private struct State: Sendable {
        var queue: [WriteRequest] = []
        var stopped = false
        var finished = false
    }

    private let handle: FileHandle
    private let state = Mutex(State())
    private let wake = DispatchSemaphore(value: 0)
    private let done = Mutex(false)

    public init(handle: FileHandle) {
        self.handle = handle
    }

    public func start() {
        Thread { [self] in
            self.run()
        }.start()
    }

    public var isFinished: Bool {
        done.withLock { $0 }
    }

    public func stop() {
        state.withLock { state in
            if !state.stopped {
                state.stopped = true
            }
        }
        wake.signal()
    }

    public func write(_ frame: SpeechWorkerFrame) async throws {
        let data = try frame.encoded()
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            let accepted = state.withLock { state -> Bool in
                guard !state.stopped, !state.finished else { return false }
                state.queue.append(WriteRequest(data: data, continuation: continuation))
                return true
            }
            if accepted {
                wake.signal()
            } else {
                continuation.resume(
                    throwing: SpeechWorkerFrameError.writeFailed("Speech worker pipe is closed"))
            }
        }
    }

    private func run() {
        let descriptor = handle.fileDescriptor
        var failure: Error?
        if descriptor < 0 {
            failure = SpeechWorkerFrameError.writeFailed("Speech worker pipe is closed")
        } else if fcntl(descriptor, F_SETNOSIGPIPE, 1) == -1 {
            failure = SpeechWorkerFrameError.writeFailed(
                String(cString: strerror(errno)))
        } else {
            let flags = fcntl(descriptor, F_GETFL)
            if flags == -1 || fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == -1 {
                failure = SpeechWorkerFrameError.writeFailed(
                    String(cString: strerror(errno)))
            }
        }

        if failure == nil {
            loop: while true {
                let stopped = state.withLock { $0.stopped || $0.finished }
                if stopped { break }
                let request = state.withLock { state -> WriteRequest? in
                    guard !state.queue.isEmpty else { return nil }
                    return state.queue.removeFirst()
                }
                if let request {
                    do {
                        try writeData(request.data, descriptor: descriptor)
                        request.continuation.resume()
                    } catch {
                        request.continuation.resume(throwing: error)
                        failure = error
                        break loop
                    }
                    continue
                }
                wake.wait()
            }
        }

        let pending = state.withLock { state -> [WriteRequest] in
            state.finished = true
            let queued = state.queue
            state.queue.removeAll()
            return queued
        }
        try? handle.close()
        done.withLock { $0 = true }
        let error = failure ?? SpeechWorkerFrameError.writeFailed("Speech worker pipe stopped")
        for request in pending {
            request.continuation.resume(throwing: error)
        }
    }

    private func writeData(_ data: Data, descriptor: Int32) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                let stopped = state.withLock { $0.stopped || $0.finished }
                if stopped {
                    throw SpeechWorkerFrameError.writeFailed("Speech worker pipe stopped")
                }
                let written = Darwin.write(
                    descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written > 0 {
                    offset += written
                    continue
                }
                if written == 0 {
                    throw SpeechWorkerFrameError.writeFailed("Speech worker write returned zero")
                }
                let code = errno
                if code == EINTR { continue }
                if code == EAGAIN || code == EWOULDBLOCK {
                    var item = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                    let result = poll(&item, 1, 10)
                    if result < 0 && errno == EINTR { continue }
                    continue
                }
                if code == EPIPE {
                    throw SpeechWorkerFrameError.writeFailed("Broken pipe")
                }
                throw SpeechWorkerFrameError.writeFailed(String(cString: strerror(code)))
            }
        }
    }
}
