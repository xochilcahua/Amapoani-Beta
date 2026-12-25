import Darwin
import Foundation
import os

final class RealtimeSampleRing: Sendable {
    private struct State: Sendable {
        var base: UInt
        var capacity: Int
        var head = 0
        var tail = 0
        var count = 0
        var dropped = 0
    }

    private let lock: OSAllocatedUnfairLock<State>

    init(capacity: Int) {
        let size = max(1, capacity)
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: size)
        buffer.initialize(repeating: 0, count: size)
        lock = OSAllocatedUnfairLock(
            initialState: State(base: UInt(bitPattern: buffer), capacity: size))
    }

    deinit {
        let base = lock.withLock { $0.base }
        if let pointer = UnsafeMutablePointer<Float>(bitPattern: base) {
            pointer.deallocate()
        }
    }

    func write(_ samples: UnsafePointer<Float>, count: Int) {
        let sourceAddress = UInt(bitPattern: samples)
        lock.withLock { state in
            guard state.capacity > 0, state.base != 0,
                  let source = UnsafePointer<Float>(bitPattern: sourceAddress) else { return }
            let free = state.capacity - state.count
            let amount = min(count, free)
            if amount > 0, let buffer = UnsafeMutablePointer<Float>(bitPattern: state.base) {
                let first = min(amount, state.capacity - state.tail)
                memcpy(buffer.advanced(by: state.tail), source, first * MemoryLayout<Float>.stride)
                if amount > first {
                    memcpy(
                        buffer,
                        source.advanced(by: first),
                        (amount - first) * MemoryLayout<Float>.stride)
                }
                state.tail = (state.tail + amount) % state.capacity
                state.count += amount
            }
            if amount < count {
                state.dropped += count - amount
            }
        }
    }

    func read(into destination: UnsafeMutablePointer<Float>, maxCount: Int) -> Int {
        let destinationAddress = UInt(bitPattern: destination)
        return lock.withLock { state in
            guard state.capacity > 0, state.base != 0, state.count > 0,
                  let target = UnsafeMutablePointer<Float>(bitPattern: destinationAddress) else {
                return 0
            }
            let amount = min(maxCount, state.count)
            if let buffer = UnsafeMutablePointer<Float>(bitPattern: state.base) {
                let first = min(amount, state.capacity - state.head)
                memcpy(target, buffer.advanced(by: state.head), first * MemoryLayout<Float>.stride)
                if amount > first {
                    memcpy(
                        target.advanced(by: first),
                        buffer,
                        (amount - first) * MemoryLayout<Float>.stride)
                }
                state.head = (state.head + amount) % state.capacity
                state.count -= amount
            }
            return amount
        }
    }

    func clear() {
        lock.withLock { state in
            state.head = 0
            state.tail = 0
            state.count = 0
            state.dropped = 0
        }
    }

    var count: Int {
        lock.withLock { $0.count }
    }

    var dropped: Int {
        lock.withLock { $0.dropped }
    }
}

final class SampleChunk: @unchecked Sendable {
    let storage: UnsafeMutablePointer<Float>

    init() {
        storage = UnsafeMutablePointer<Float>.allocate(capacity: AudioSampleStore.chunkSize)
        storage.initialize(repeating: 0, count: AudioSampleStore.chunkSize)
    }

    deinit {
        storage.deallocate()
    }
}

final class AudioSampleStore: Sendable {
    static let chunkSize = 16_000

    private struct State: Sendable {
        var chunks: [SampleChunk] = []
        var count = 0
        var limit = 0
        var level: Float = 0
    }

    private struct Snapshot: Sendable {
        let chunks: [SampleChunk]
        let firstChunk: Int
        let start: Int
        let end: Int
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    func setLimit(_ frames: Int) {
        lock.withLock { $0.limit = max(0, frames) }
    }

    func setLevel(_ value: Float) {
        lock.withLock { $0.level = value }
    }

    var level: Float {
        lock.withLock { $0.level }
    }

    var count: Int {
        lock.withLock { $0.count }
    }

    var frameLimit: Int {
        lock.withLock { $0.limit }
    }

    func samplesWithTiming(in range: Range<Int>?) -> (samples: [Float], lockNanoseconds: UInt64) {
        let taken = takeSnapshot(in: range)
        guard let snapshot = taken.snapshot else {
            return ([], taken.lockNanoseconds)
        }
        return (copy(snapshot), taken.lockNanoseconds)
    }

    func append(_ samples: [Float]) -> Int {
        appendAndCheckLimit(samples).appended
    }

    func appendAndCheckLimit(_ samples: [Float]) -> (appended: Int, reachedLimit: Bool) {
        guard !samples.isEmpty else { return (0, false) }
        return lock.withLock { state in
            let remaining = max(0, state.limit - state.count)
            let amount = min(samples.count, remaining)
            var written = 0
            while written < amount {
                let offset = state.count % Self.chunkSize
                if offset == 0 {
                    state.chunks.append(SampleChunk())
                }
                let part = min(Self.chunkSize - offset, amount - written)
                let index = state.chunks.count - 1
                let destination = state.chunks[index].storage.advanced(by: offset)
                samples[written..<(written + part)].withUnsafeBufferPointer { source in
                    guard let sourceBase = source.baseAddress else { return }
                    destination.update(from: sourceBase, count: part)
                }
                state.count += part
                written += part
            }
            let reached = state.limit > 0 && state.count >= state.limit
            return (amount, reached)
        }
    }

    func samples(in range: Range<Int>?) -> [Float] {
        let taken = takeSnapshot(in: range)
        guard let snapshot = taken.snapshot else { return [] }
        return copy(snapshot)
    }

    private func takeSnapshot(
        in range: Range<Int>?
    ) -> (snapshot: Snapshot?, lockNanoseconds: UInt64) {
        let startTime = DispatchTime.now().uptimeNanoseconds
        let snapshot = lock.withLock { state -> Snapshot? in
            let start = max(0, range?.lowerBound ?? 0)
            let upper = range?.upperBound ?? state.count
            let end = min(state.count, max(start, upper))
            guard start < end else { return nil }
            let firstChunk = start / Self.chunkSize
            let lastChunk = (end - 1) / Self.chunkSize
            guard firstChunk < state.chunks.count, lastChunk < state.chunks.count else {
                return nil
            }
            let references = Array(state.chunks[firstChunk...lastChunk])
            return Snapshot(
                chunks: references, firstChunk: firstChunk, start: start, end: end)
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - startTime
        return (snapshot, elapsed)
    }

    private func copy(_ snapshot: Snapshot) -> [Float] {
        let count = snapshot.end - snapshot.start
        var result = [Float](repeating: 0, count: count)
        let chunks = snapshot.chunks
        let firstChunk = snapshot.firstChunk
        result.withUnsafeMutableBufferPointer { destination in
            guard let base = destination.baseAddress else { return }
            var position = snapshot.start
            var outputIndex = 0
            while position < snapshot.end {
                let chunkIndex = position / Self.chunkSize
                let localIndex = chunkIndex - firstChunk
                guard localIndex >= 0, localIndex < chunks.count else { break }
                let offset = position % Self.chunkSize
                let part = min(Self.chunkSize - offset, snapshot.end - position)
                base.advanced(by: outputIndex).update(
                    from: chunks[localIndex].storage.advanced(by: offset), count: part)
                position += part
                outputIndex += part
            }
        }
        return result
    }

    func reset() {
        lock.withLock { state in
            state.chunks.removeAll(keepingCapacity: false)
            state.count = 0
            state.level = 0
        }
    }
}

final class CapturePipeline: @unchecked Sendable {
    static let defaultRingCapacity = max(2 * 96_000 * 2, 1 << 19)

    private enum Command: Sendable {
        case activate(AudioFormat, UInt64)
        case deactivate
        case reset
        case synchronize
        case shutdown
    }

    private struct ControlState: Sendable {
        var pending: Command?
        var result: Result<Void, AudioError>?
    }

    private let ring: RealtimeSampleRing
    private let store = AudioSampleStore()
    private let wake = DispatchSemaphore(value: 0)
    private let ack = DispatchSemaphore(value: 0)
    private let controlLock = OSAllocatedUnfairLock(initialState: ControlState())
    private var resampler: AudioResampler?
    private var drainBuffer: UnsafeMutablePointer<Float>
    private let drainCapacity = 4_096
    private var onLoss: (@Sendable (Int, UInt64) -> Void)?
    private var onLimitReached: (@Sendable (UInt64) -> Void)?
    private var currentRecordingID: UInt64 = 0
    private var lossReported = false
    private var limitReached = false
    private var threadStarted = false

    init(maximumFrames: Int, ringCapacity: Int = CapturePipeline.defaultRingCapacity) {
        ring = RealtimeSampleRing(capacity: ringCapacity)
        store.setLimit(maximumFrames)
        drainBuffer = UnsafeMutablePointer<Float>.allocate(capacity: drainCapacity)
    }

    func start(
        onLoss: @escaping @Sendable (Int, UInt64) -> Void,
        onLimitReached: @escaping @Sendable (UInt64) -> Void
    ) {
        self.onLoss = onLoss
        self.onLimitReached = onLimitReached
        guard !threadStarted else { return }
        threadStarted = true
        let thread = Thread { [weak self] in
            self?.runLoop()
        }
        thread.name = "local.amapoani.capture"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    var droppedFrames: Int {
        ring.dropped
    }

    var frameLimit: Int {
        store.frameLimit
    }

    func write(_ samples: UnsafePointer<Float>, count: Int) {
        ring.write(samples, count: count)
        wake.signal()
    }

    func activate(_ format: AudioFormat, recordingID: UInt64) -> Result<Void, AudioError> {
        send(.activate(format, recordingID))
    }

    func deactivate() -> Result<Void, AudioError> {
        send(.deactivate)
    }

    func reset() -> Result<Void, AudioError> {
        send(.reset)
    }

    func synchronize() -> Result<Void, AudioError> {
        send(.synchronize)
    }

    func setLimit(_ frames: Int) {
        store.setLimit(frames)
    }

    func samples(in range: Range<Int>?) -> [Float] {
        store.samples(in: range)
    }

    var frameCount: Int {
        store.count
    }

    var level: Float {
        store.level
    }

    func shutdown() {
        let result = send(.shutdown)
        _ = result
    }

    private func send(_ command: Command) -> Result<Void, AudioError> {
        controlLock.withLock { state in
            state.pending = command
            state.result = nil
        }
        wake.signal()
        ack.wait()
        return controlLock.withLock { $0.result } ?? .failure(.deviceFailure("Capture worker stopped."))
    }

    private func runLoop() {
        defer { drainBuffer.deallocate() }
        while true {
            wake.wait()
            let command = controlLock.withLock { state -> Command? in
                let next = state.pending
                state.pending = nil
                return next
            }
            if let command {
                let result = execute(command)
                controlLock.withLock { state in
                    state.result = result
                }
                ack.signal()
                if case .shutdown = command {
                    return
                }
                continue
            }
            drain()
        }
    }

    private func execute(_ command: Command) -> Result<Void, AudioError> {
        switch command {
        case .activate(let format, let recordingID):
            currentRecordingID = recordingID
            drain()
            _ = resampler?.finish()
            do {
                resampler = try AudioResampler(inputFormat: format)
            } catch let error as AudioError {
                resampler = nil
                return .failure(error)
            } catch {
                resampler = nil
                return .failure(.deviceFailure(error.localizedDescription))
            }
            drain()
            return .success(())
        case .deactivate:
            drain()
            _ = resampler?.finish()
            resampler = nil
            return .success(())
        case .reset:
            drain()
            _ = resampler?.finish()
            resampler = nil
            ring.clear()
            store.reset()
            lossReported = false
            limitReached = false
            return .success(())
        case .synchronize:
            drain()
            return .success(())
        case .shutdown:
            drain()
            _ = resampler?.finish()
            resampler = nil
            ring.clear()
            return .success(())
        }
    }

    private func checkLoss() {
        let dropped = ring.dropped
        guard dropped > 0, !lossReported else { return }
        lossReported = true
        onLoss?(dropped, currentRecordingID)
    }

    private func drain() {
        checkLoss()
        guard !limitReached else {
            ring.clear()
            return
        }
        guard let resampler else {
            ring.clear()
            return
        }
        while true {
            checkLoss()
            let count = ring.read(into: drainBuffer, maxCount: drainCapacity)
            guard count > 0 else { break }
            let raw = Array(UnsafeBufferPointer(start: drainBuffer, count: count))
            let converted = resampler.process(raw)
            guard !converted.isEmpty else { continue }
            let result = store.appendAndCheckLimit(converted)
            let sum = converted.reduce(0.0) { $0 + Double($1) * Double($1) }
            store.setLevel(Float(sqrt(sum / Double(converted.count))))
            if result.reachedLimit {
                limitReached = true
                onLimitReached?(currentRecordingID)
                ring.clear()
                return
            }
            if result.appended < converted.count {
                ring.clear()
                break
            }
        }
    }
}
