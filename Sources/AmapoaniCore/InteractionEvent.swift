import Foundation

public enum InteractionEvent: Equatable, Sendable {
    case show(now: UInt64)
    case hide(now: UInt64)
    case tick(now: UInt64)
    case setPolicy(idleMilliseconds: UInt64, keepLoaded: Bool, now: UInt64)
    case setMessage(String?)
    case invocationCaptured(invocationID: InvocationID, selection: Selection, destination: DictationDestination)
    case expand
    case collapse
    case toggleExpansion
    case showDraft
    case showFollowAlong
    case clickFollowAlongText
    case changeDraft(text: String, selection: TextRange)
    case selectDraft(TextRange)
    case pasteDraft(text: String)
    case pasteAtCursor(text: String)
    case clearDraft
    case undoDraft
    case redoDraft
    case copyDraft
    case startDictation(expanded: Bool, destination: DictationDestination, staysInDraft: Bool? = nil)
    case destinationResolved(taskID: SpeechTaskID, destination: DictationDestination)
    case dictationElapsed(taskID: SpeechTaskID, milliseconds: UInt64)
    case toggleDictationPause
    case finishDictation
    case cancelDictation
    case retryDictation(taskID: SpeechTaskID)
    case discardDictation(taskID: SpeechTaskID)
    case dictationPreview(taskID: SpeechTaskID, text: String)
    case dictationSegment(taskID: SpeechTaskID, text: String)
    case dictationFinished(taskID: SpeechTaskID, remainingText: String)
    case dictationFailed(taskID: SpeechTaskID, message: String, recordingKept: Bool)
    case deliveryCompleted(taskID: SpeechTaskID, outcome: DeliveryOutcome)
    case startReading(ReadingRequest)
    case readingPlaying(taskID: SpeechTaskID)
    case readingProgress(taskID: SpeechTaskID, progress: ReadingProgress)
    case readingFinished(taskID: SpeechTaskID)
    case readingFailed(taskID: SpeechTaskID, message: String)
    case togglePlayback
    case seek(toMilliseconds: UInt64)
    case setReadingSpeed(percent: Int)
    case stopReading
}
