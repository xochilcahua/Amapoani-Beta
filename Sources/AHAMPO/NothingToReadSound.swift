import AppKit
import AmapoaniFeatures

@MainActor
final class SystemNothingToReadSound: ReadingSoundPlaying {
    static let soundName = NSSound.Name("Pop")
    static let volume: Float = 0.15

    func playNothingToReadSound() {
        guard let sound = NSSound(named: Self.soundName) else { return }
        let copy = (sound.copy() as? NSSound) ?? sound
        copy.volume = Self.volume
        copy.play()
    }
}
