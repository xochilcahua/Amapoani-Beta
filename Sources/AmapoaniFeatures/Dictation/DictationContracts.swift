import AVFoundation
import Foundation
import AmapoaniCore
import AmapoaniSpeech

@MainActor
public protocol DictationClock: AnyObject {
    var nowMilliseconds: UInt64 { get }
    func sleep(milliseconds: UInt64) async
}

@MainActor
public final class SystemDictationClock: DictationClock {
    public init() {}

    public var nowMilliseconds: UInt64 {
        UInt64(ProcessInfo.processInfo.systemUptime * 1_000)
    }

    public func sleep(milliseconds: UInt64) async {
        do {
            try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
        } catch {
            return
        }
    }
}

@MainActor
public protocol DictationCapturing: AnyObject {
    var frameCount: Int { get }
    var droppedFrames: Int { get }
    var onFramesLost: ((Int) -> Void)? { get set }
    var onTimeLimitReached: (() -> Void)? { get set }
    var onStateChange: ((AudioCaptureState) -> Void)? { get set }
    func resume() throws
    func pause()
    func reset()
    func samples(in range: Range<Int>?) -> [Float]
}

extension AudioCapture: DictationCapturing {}

public enum DictationMicrophonePermission {
    @MainActor
    public static func request() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { @Sendable granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }
}
