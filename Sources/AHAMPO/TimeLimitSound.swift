import AppKit
import AmapoaniFeatures

@MainActor
final class SystemDictationTimeLimitSound: DictationSoundPlaying {
    static let soundName = NSSound.Name("Tink")
    static let volume: Float = 0.25

    func playTimeLimitSound() {
        guard let sound = NSSound(named: Self.soundName) else { return }
        let copy = (sound.copy() as? NSSound) ?? sound
        copy.volume = Self.volume
        copy.play()
    }
}
