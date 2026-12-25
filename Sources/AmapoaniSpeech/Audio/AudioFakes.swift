import Foundation

@MainActor
public final class FakeAudioInputDevice: AudioInputDevice {
    public var format: AudioFormat?
    public var onConfigurationChange: (() -> Void)?
    public var onStart: (() -> Void)?
    public var startError: AudioError?
    public private(set) var startCount = 0
    public private(set) var stopCount = 0
    public private(set) var isRunning = false
    public private(set) var lastEmittedFormat: AudioFormat?
    private var handler: AudioInputHandler?

    public init(format: AudioFormat? = AudioFormat(sampleRate: 48_000, channels: 1)) {
        self.format = format
    }

    public func start(_ handler: @escaping AudioInputHandler) throws {
        startCount += 1
        if let startError { throw startError }
        guard let format, format.isValid else { throw AudioError.noInputDevice }
        self.handler = handler
        isRunning = true
        onStart?()
    }

    public func stop() {
        stopCount += 1
        isRunning = false
        handler = nil
    }

    public func emit(_ samples: [Float], format: AudioFormat? = nil) {
        guard !samples.isEmpty else { return }
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            emitUnsafe(base, count: buffer.count, format: format)
        }
    }

    public func emitUnsafe(_ pointer: UnsafePointer<Float>, count: Int, format: AudioFormat? = nil) {
        guard count > 0, let handler else { return }
        guard let format = format ?? self.format else { return }
        lastEmittedFormat = format
        handler(pointer, count, format)
    }

    public func changeFormat(_ newFormat: AudioFormat?) {
        format = newFormat
        isRunning = false
        handler = nil
        onConfigurationChange?()
    }
}

@MainActor
public final class FakeAudioOutputDevice: AudioOutputDevice {
    private struct QueuedItem {
        let slice: PlaybackSlice
        let completion: AudioPlaybackCompletion
    }

    public var onConfigurationChange: (() -> Void)?
    public var onConfigure: (() -> Void)?
    public var onPlay: (() -> Void)?
    public var configureError: AudioError?
    public var playError: AudioError?
    public private(set) var isRunning = false
    public private(set) var position: Int64 = 0
    public private(set) var configuredSampleRate: Int?
    public private(set) var configureCount = 0
    public private(set) var playCount = 0
    public private(set) var pauseCount = 0
    public private(set) var stopCount = 0
    public private(set) var resetFrames: [Int64] = []
    public private(set) var scheduledSlices: [PlaybackSlice] = []
    public private(set) var peakQueuedCount = 0
    public private(set) var speed: Float = 1
    public private(set) var lastCompletion: AudioPlaybackCompletion?
    private var items: [QueuedItem] = []

    public init() {}

    public var queuedCount: Int {
        items.count
    }

    public func configure(sampleRate: Int) throws {
        configureCount += 1
        if let configureError { throw configureError }
        configuredSampleRate = sampleRate
        onConfigure?()
    }

    public func schedule(_ slice: PlaybackSlice, completion: @escaping AudioPlaybackCompletion) {
        items.append(QueuedItem(slice: slice, completion: completion))
        scheduledSlices.append(slice)
        lastCompletion = completion
        peakQueuedCount = max(peakQueuedCount, items.count)
    }

    public func play() throws {
        if let playError { throw playError }
        playCount += 1
        isRunning = true
        onPlay?()
    }

    public func pause() {
        pauseCount += 1
        isRunning = false
    }

    public func stop() {
        stopCount += 1
        isRunning = false
        items.removeAll()
        position = 0
        configuredSampleRate = nil
    }

    public func reset(toFrame frame: Int64) {
        items.removeAll()
        position = max(0, frame)
        isRunning = false
        resetFrames.append(frame)
    }

    public func setSpeed(_ rate: Float) {
        speed = rate
    }

    public func advance(frames: Int64) {
        guard isRunning, frames > 0 else { return }
        let limit = items.last?.slice.endFrame ?? position
        let target = min(position + frames, max(position, limit))
        position = target
        while let first = items.first, first.slice.endFrame <= position {
            items.removeFirst()
            first.completion()
        }
        if items.isEmpty {
            isRunning = false
        }
    }

    public func simulateConfigurationChange() {
        isRunning = false
        items.removeAll()
        onConfigurationChange?()
    }
}
