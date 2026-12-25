import Foundation

public struct ReadingStart: Equatable, Sendable {
    public let taskID: SpeechTaskID
    public let request: ReadingRequest

    public init(taskID: SpeechTaskID, request: ReadingRequest) {
        self.taskID = taskID
        self.request = request
    }
}

public struct DictationStart: Equatable, Sendable {
    public let taskID: SpeechTaskID
    public let expanded: Bool
    public let destination: DictationDestination
    public let staysInDraft: Bool

    public init(
        taskID: SpeechTaskID,
        expanded: Bool,
        destination: DictationDestination,
        staysInDraft: Bool? = nil
    ) {
        self.taskID = taskID
        self.expanded = expanded
        self.destination = destination
        self.staysInDraft = staysInDraft ?? expanded
    }
}

public enum InteractionEffect: Equatable, Sendable {
    case captureInvocation(InvocationID)
    case startReading(ReadingStart)
    case pauseReading(taskID: SpeechTaskID)
    case resumeReading(taskID: SpeechTaskID)
    case stopReading(taskID: SpeechTaskID)
    case seekReading(taskID: SpeechTaskID, toMilliseconds: UInt64)
    case setReadingSpeed(taskID: SpeechTaskID, percent: Int)
    case requestDraftReading
    case startDictation(DictationStart)
    case pauseDictation(taskID: SpeechTaskID)
    case resumeDictation(taskID: SpeechTaskID)
    case finishDictation(taskID: SpeechTaskID)
    case cancelDictation(taskID: SpeechTaskID)
    case retryDictation(taskID: SpeechTaskID)
    case discardDictation(taskID: SpeechTaskID)
    case deliverDictation(taskID: SpeechTaskID, text: String)
    case copyToPasteboard(text: String)
    case unloadSpeechWorkers(reading: Bool, dictation: Bool)
}
