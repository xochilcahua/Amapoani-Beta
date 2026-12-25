import Foundation

@MainActor
public protocol DictationSoundPlaying: AnyObject {
    func playTimeLimitSound()
}

public enum DictationEnding: Equatable, Sendable {
    case timeLimit
    case stop
    case cancel
    case failure
}

@MainActor
public final class DictationTimeLimitNotifier {
    public static let message = "Time is up. Your words are kept."

    private let sound: any DictationSoundPlaying
    private var announced = false

    public init(sound: any DictationSoundPlaying) {
        self.sound = sound
    }

    @discardableResult
    public func recordingEnded(_ ending: DictationEnding, captureStopped: Bool) -> String? {
        guard ending == .timeLimit, captureStopped, !announced else {
            return nil
        }
        announced = true
        sound.playTimeLimitSound()
        return Self.message
    }
}
