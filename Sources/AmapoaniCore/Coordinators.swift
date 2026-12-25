import Foundation

public enum ReadingCoordinatorEvent: Equatable, Sendable {
    case playing(taskID: SpeechTaskID)
    case progress(taskID: SpeechTaskID, progress: ReadingProgress)
    case finished(taskID: SpeechTaskID)
    case failed(taskID: SpeechTaskID, message: String)
}

public enum DictationCoordinatorEvent: Equatable, Sendable {
    case microphoneAnswered(taskID: SpeechTaskID)
    case recordingStarted(taskID: SpeechTaskID)
    case destinationResolved(taskID: SpeechTaskID, destination: DictationDestination)
    case elapsed(taskID: SpeechTaskID, milliseconds: UInt64)
    case preview(taskID: SpeechTaskID, text: String)
    case segment(taskID: SpeechTaskID, text: String)
    case dictationFinished(taskID: SpeechTaskID, remainingText: String)
    case failed(taskID: SpeechTaskID, message: String, recordingKept: Bool)
    case deliveryCompleted(taskID: SpeechTaskID, outcome: DeliveryOutcome)
}

@MainActor
public protocol ReadingCoordinating: AnyObject {
    var onEvent: ((ReadingCoordinatorEvent) -> Void)? { get set }
    func start(_ start: ReadingStart)
    func pause(taskID: SpeechTaskID)
    func resume(taskID: SpeechTaskID)
    func stop(taskID: SpeechTaskID)
    func seek(taskID: SpeechTaskID, toMilliseconds: UInt64)
    func setSpeed(taskID: SpeechTaskID, percent: Int)
}

@MainActor
public protocol DictationCoordinating: AnyObject {
    var onEvent: ((DictationCoordinatorEvent) -> Void)? { get set }
    var isAwaitingStart: Bool { get }
    func start(_ start: DictationStart)
    func pause(taskID: SpeechTaskID)
    func resume(taskID: SpeechTaskID)
    func finish(taskID: SpeechTaskID)
    func cancel(taskID: SpeechTaskID)
    func retry(taskID: SpeechTaskID)
    func discard(taskID: SpeechTaskID)
    func deliver(taskID: SpeechTaskID, text: String)
}

extension DictationCoordinating {
    public var isAwaitingStart: Bool { false }
}
