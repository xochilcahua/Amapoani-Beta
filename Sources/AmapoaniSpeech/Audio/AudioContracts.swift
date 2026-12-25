import Foundation

public struct AudioFormat: Equatable, Hashable, Sendable, Codable {
    public var sampleRate: Double
    public var channels: Int

    public init(sampleRate: Double, channels: Int = 1) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    public var isValid: Bool {
        sampleRate.isFinite && sampleRate > 0 && channels > 0
    }
}

public enum AudioError: Error, Equatable, Sendable, LocalizedError {
    case noInputDevice
    case deviceFailure(String)
    case unsupportedSampleRate(Int)
    case sampleRateMismatch(expected: Int, actual: Int)
    case playbackFinished
    case invalidSeek(Double)

    public var errorDescription: String? {
        switch self {
        case .noInputDevice:
            return "No microphone is available."
        case .deviceFailure(let message):
            return message
        case .unsupportedSampleRate(let rate):
            return "Unsupported sample rate: \(rate) Hz"
        case .sampleRateMismatch(let expected, let actual):
            return "Expected \(expected) Hz audio, got \(actual) Hz"
        case .playbackFinished:
            return "Audio playback has already finished receiving audio."
        case .invalidSeek(let time):
            return "Invalid seek position: \(time)"
        }
    }
}

public enum AudioCaptureState: Equatable, Sendable {
    case idle
    case recording
    case paused
    case inputUnavailable
}

public struct PlaybackSlice: Equatable, Sendable {
    public let samples: [Int16]
    public let offset: Int
    public let count: Int
    public let startFrame: Int64
    public let sampleRate: Int

    public init(
        samples: [Int16],
        offset: Int,
        count: Int,
        startFrame: Int64,
        sampleRate: Int
    ) {
        self.samples = samples
        self.offset = offset
        self.count = count
        self.startFrame = startFrame
        self.sampleRate = sampleRate
    }

    public var endFrame: Int64 {
        startFrame + Int64(count)
    }

    public var duration: Double {
        guard sampleRate > 0 else { return 0 }
        return Double(count) / Double(sampleRate)
    }
}

public typealias AudioInputHandler = @Sendable (UnsafePointer<Float>, Int, AudioFormat) -> Void
public typealias AudioPlaybackCompletion = @MainActor @Sendable () -> Void

@MainActor
public protocol AudioInputDevice: AnyObject {
    var format: AudioFormat? { get }
    var onConfigurationChange: (() -> Void)? { get set }
    func start(_ handler: @escaping AudioInputHandler) throws
    func stop()
}

@MainActor
public protocol AudioOutputDevice: AnyObject {
    var onConfigurationChange: (() -> Void)? { get set }
    var isRunning: Bool { get }
    var position: Int64 { get }
    func configure(sampleRate: Int) throws
    func schedule(_ slice: PlaybackSlice, completion: @escaping AudioPlaybackCompletion)
    func play() throws
    func pause()
    func stop()
    func reset(toFrame frame: Int64)
    func setSpeed(_ rate: Float)
}

public enum SpeechAudioGate {
    public static let sampleRate = 16_000
    public static let minimumDuration: TimeInterval = 0.3

    public static func shouldTranscribe(samples: [Float], sampleRate: Int = SpeechAudioGate.sampleRate) -> Bool {
        samples.withUnsafeBufferPointer { buffer in
            shouldTranscribe(samples: buffer, sampleRate: sampleRate)
        }
    }

    public static func shouldTranscribe(
        samples: UnsafeBufferPointer<Float>,
        sampleRate: Int = SpeechAudioGate.sampleRate
    ) -> Bool {
        guard sampleRate > 0, !samples.isEmpty else { return false }
        guard samples.count * 10 >= sampleRate * 3 else { return false }
        return samples.contains { $0 != 0 }
    }
}
