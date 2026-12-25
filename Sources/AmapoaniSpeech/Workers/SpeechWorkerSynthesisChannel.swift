import Foundation

actor SpeechWorkerSynthesisChannel {
    private enum Termination: Sendable {
        case end
        case failure(SpeechError)
        case aborted(SpeechError)
        case cancelled
    }

    private let continuation: AsyncThrowingStream<SpeechAudioChunk, Error>.Continuation
    private let limitSeconds: Double
    private var queue: [SpeechAudioChunk] = []
    private var queuedDuration = 0.0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var pumpWaiter: CheckedContinuation<Void, Never>?
    private var termination: Termination?
    private var finished = false
    private var pumpStarted = false

    init(
        continuation: AsyncThrowingStream<SpeechAudioChunk, Error>.Continuation,
        limitSeconds: Double = 10
    ) {
        self.continuation = continuation
        self.limitSeconds = limitSeconds
    }

    func start() {
        guard !pumpStarted else { return }
        pumpStarted = true
        Task {
            await self.pump()
        }
    }

    func enqueue(_ chunk: SpeechAudioChunk) async -> Bool {
        while termination == nil && queuedDuration >= limitSeconds {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if termination != nil || queuedDuration < limitSeconds {
                    continuation.resume()
                } else {
                    waiters.append(continuation)
                }
            }
        }
        guard termination == nil else { return false }
        queue.append(chunk)
        queuedDuration += max(0, chunk.duration)
        signalPump()
        return true
    }

    func finish() {
        guard termination == nil else { return }
        termination = .end
        wakeAll()
    }

    func fail(_ error: SpeechError) {
        guard termination == nil else { return }
        termination = .failure(error)
        wakeAll()
    }

    func abort(_ error: SpeechError) {
        guard termination == nil else { return }
        termination = .aborted(error)
        queue.removeAll()
        queuedDuration = 0
        wakeAll()
        finishNow(throwing: error)
    }

    func cancel() {
        guard termination == nil else { return }
        termination = .cancelled
        queue.removeAll()
        queuedDuration = 0
        wakeAll()
        finishNow(throwing: CancellationError())
    }

    private func signalPump() {
        guard let waiter = pumpWaiter else { return }
        pumpWaiter = nil
        waiter.resume()
    }

    private func wakeWaiters() {
        let resumable = waiters
        waiters = []
        for waiter in resumable {
            waiter.resume()
        }
    }

    private func wakeAll() {
        signalPump()
        wakeWaiters()
    }

    private func finishNow(throwing error: Error?) {
        guard !finished else { return }
        finished = true
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }

    private func pump() async {
        while true {
            if let termination {
                switch termination {
                case .aborted, .cancelled:
                    return
                case .end:
                    if queue.isEmpty {
                        finishNow(throwing: nil)
                        return
                    }
                case .failure(let error):
                    if queue.isEmpty {
                        finishNow(throwing: error)
                        return
                    }
                }
            }
            if queue.isEmpty {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if !queue.isEmpty || termination != nil {
                        continuation.resume()
                    } else {
                        pumpWaiter = continuation
                    }
                }
                continue
            }
            let chunk = queue[0]
            switch continuation.yield(chunk) {
            case .enqueued:
                queue.removeFirst()
                queuedDuration = max(0, queuedDuration - max(0, chunk.duration))
                wakeWaiters()
            case .dropped:
                if let termination {
                    switch termination {
                    case .aborted, .cancelled:
                        return
                    case .end, .failure:
                        break
                    }
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            case .terminated:
                termination = .cancelled
                queue.removeAll()
                queuedDuration = 0
                wakeAll()
                finished = true
                return
            @unknown default:
                queue.removeFirst()
                queuedDuration = max(0, queuedDuration - max(0, chunk.duration))
                wakeWaiters()
            }
        }
    }
}
