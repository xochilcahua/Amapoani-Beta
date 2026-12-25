import Foundation

public enum CapsuleAction: Equatable, Sendable {
    case showCapsule
    case hide
    case openSettings
    case quit
    case startDictation
    case stopReadingAndStartDictation
    case finishDictation
    case cancelDictation
    case cancelSpeechTask
    case toggleDictationPause
    case retryDictation
    case discardDictation
    case readAloud
    case togglePlayback
    case stopPlayback
    case seek(toMilliseconds: UInt64)
    case expand
    case collapse
    case toggleDraft
    case editDraft
    case showFollowAlong
    case showDraft
    case clickFollowAlongText
    case pasteDraft
    case pasteAtCursor
    case copyDraft
    case clearDraft
    case undoDraft
    case redoDraft
    case changeDraft(text: String, selection: TextRange)
    case selectDraft(TextRange)
    case selectVoice(ReadingVoice)
    case setSpeed(percent: Int)
    case setLanguage(SpeechLanguage)
    case passCommandKeyToFront(key: String, keyCode: UInt16, modifiers: CapsuleModifiers)

    public static func passCommandKeyToFront(
        key: String,
        modifiers: CapsuleModifiers
    ) -> CapsuleAction {
        .passCommandKeyToFront(key: key, keyCode: 0, modifiers: modifiers)
    }
}
