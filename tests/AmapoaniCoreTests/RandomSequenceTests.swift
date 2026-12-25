import Foundation
import Testing
import AmapoaniCore

struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }

    mutating func bounded(_ upperBound: Int) -> Int {
        Int(next() % UInt64(upperBound))
    }

    mutating func chance(_ numerator: Int, outOf denominator: Int) -> Bool {
        bounded(denominator) < numerator
    }
}

private let randomTexts = [
    "",
    "Hello world",
    "a😀b",
    "Closing. Now!",
    "  spaced \n text ",
    "newsletter subscribe now",
    "Visible"
]

private let stableSeed: UInt64 = 0x5EED_2026_D1CE

@MainActor
private func randomEvent(_ rng: inout SplitMix64, state: InteractionState) -> InteractionEvent {
    let now = UInt64(rng.bounded(1_000_000))
    let taskID: SpeechTaskID = {
        if let active = state.activeTaskID, !rng.chance(1, outOf: 4) {
            return active
        }
        return SpeechTaskID(rawValue: UInt64(rng.bounded(20_000_000)))
    }()
    let range = TextRange(location: rng.bounded(30) - 3, length: rng.bounded(12) - 2)
    let text = randomTexts[rng.bounded(randomTexts.count)]
    let selection: Selection = switch rng.bounded(5) {
    case 0: .empty
    case 1: .unavailable
    case 2: .permissionRequired
    case 3: .protectedField
    default: .text(text)
    }
    let destination: DictationDestination = switch rng.bounded(5) {
    case 0: .none
    case 1: .draft
    case 2: .unavailable
    case 3: .unverified(label: "Chat")
    default: .verified(label: "Notes")
    }
    switch rng.bounded(43) {
    case 0: return .show(now: now)
    case 1: return .hide(now: now)
    case 2: return .tick(now: now)
    case 3: return .setPolicy(idleMilliseconds: UInt64(rng.bounded(5_000)), keepLoaded: rng.chance(1, outOf: 2), now: now)
    case 4: return .setMessage(rng.chance(1, outOf: 2) ? nil : "notice \(rng.bounded(100))")
    case 5: return .invocationCaptured(invocationID: state.invocation?.id ?? InvocationID(rawValue: UInt64(rng.bounded(1_000))), selection: selection, destination: destination)
    case 6: return .expand
    case 7: return .collapse
    case 8: return .toggleExpansion
    case 9: return .showDraft
    case 10: return .showFollowAlong
    case 11: return .clickFollowAlongText
    case 12: return .changeDraft(text: text, selection: range)
    case 13: return .selectDraft(range)
    case 14: return .pasteDraft(text: text)
    case 15: return .pasteAtCursor(text: text)
    case 16: return .clearDraft
    case 17: return .undoDraft
    case 18: return .redoDraft
    case 19: return .copyDraft
    case 20: return .startDictation(expanded: rng.chance(1, outOf: 2), destination: destination)
    case 21: return .destinationResolved(taskID: taskID, destination: destination)
    case 22: return .dictationElapsed(taskID: taskID, milliseconds: now)
    case 23: return .toggleDictationPause
    case 24: return .finishDictation
    case 25: return .cancelDictation
    case 26: return .retryDictation(taskID: taskID)
    case 27: return .discardDictation(taskID: taskID)
    case 28: return .dictationPreview(taskID: taskID, text: text)
    case 29: return .dictationSegment(taskID: taskID, text: text)
    case 30: return .dictationFinished(taskID: taskID, remainingText: text)
    case 31: return .dictationFailed(taskID: taskID, message: text, recordingKept: rng.chance(1, outOf: 2))
    case 32: return .deliveryCompleted(taskID: taskID, outcome: .confirmed)
    case 33: return .startReading(ReadingRequest(source: [.selection, .draft, .preview][rng.bounded(3)], text: text))
    case 34: return .readingPlaying(taskID: taskID)
    case 35: return .readingProgress(taskID: taskID, progress: ReadingProgress(
        elapsedMilliseconds: now,
        totalMilliseconds: now &+ UInt64(rng.bounded(10_000)),
        spokenWordRange: TextRange(location: rng.bounded(10), length: rng.bounded(5))
    ))
    case 36: return .readingFinished(taskID: taskID)
    case 37: return .readingFailed(taskID: taskID, message: text)
    case 38: return .togglePlayback
    case 39: return .seek(toMilliseconds: now)
    case 40: return .setReadingSpeed(percent: 50 + rng.bounded(151))
    case 41: return .stopReading
    default: return .tick(now: now)
    }
}

private func eventTaskID(_ event: InteractionEvent) -> SpeechTaskID? {
    switch event {
    case .destinationResolved(let taskID, _),
         .dictationElapsed(let taskID, _),
         .retryDictation(let taskID),
         .discardDictation(let taskID),
         .dictationPreview(let taskID, _),
         .dictationSegment(let taskID, _),
         .dictationFinished(let taskID, _),
         .dictationFailed(let taskID, _, _),
         .deliveryCompleted(let taskID, _),
         .readingPlaying(let taskID),
         .readingProgress(let taskID, _),
         .readingFinished(let taskID),
         .readingFailed(let taskID, _):
        return taskID
    default:
        return nil
    }
}

private func checkEffects(
    before: InteractionState,
    event: InteractionEvent,
    after: InteractionState,
    effects: [InteractionEffect]
) -> String? {
    for effect in effects {
        switch effect {
        case .captureInvocation(let id):
            guard after.invocation?.id == id, after.isVisible else {
                return "captureInvocation \(id) not recorded while visible"
            }
        case .startReading(let start):
            guard let reading = after.reading,
                  reading.taskID == start.taskID,
                  reading.source == start.request.source,
                  reading.text == start.request.text,
                  reading.phase == .loading,
                  after.activeTaskID == start.taskID else {
                return "startReading effect does not match state"
            }
        case .pauseReading(let id):
            guard let reading = after.reading, reading.taskID == id, reading.phase == .paused else {
                return "pauseReading effect does not match state"
            }
        case .resumeReading(let id):
            guard let reading = after.reading, reading.taskID == id, reading.phase == .playing else {
                return "resumeReading effect does not match state"
            }
        case .stopReading(let id):
            guard after.activity == .none else {
                return "stopReading \(id) left activity \(after.activity)"
            }
        case .seekReading(let id, let milliseconds):
            guard let reading = after.reading, reading.taskID == id, reading.elapsedMilliseconds == milliseconds else {
                return "seekReading effect does not match state"
            }
        case .setReadingSpeed(let id, let percent):
            guard let reading = after.reading, reading.taskID == id, reading.speedPercent == percent else {
                return "setReadingSpeed effect does not match state"
            }
        case .requestDraftReading:
            guard case .togglePlayback = event,
                  let reading = before.reading,
                  reading.source == .draft,
                  reading.phase == .paused else {
                return "requestDraftReading outside a changed draft reading"
            }
        case .startDictation(let start):
            guard let dictation = after.dictation,
                  dictation.taskID == start.taskID,
                  dictation.destination == start.destination,
                  dictation.phase == .recording,
                  after.activeTaskID == start.taskID else {
                return "startDictation effect does not match state"
            }
            guard after.isExpanded == start.expanded else {
                return "startDictation expanded flag does not match state"
            }
        case .pauseDictation(let id):
            guard let dictation = after.dictation, dictation.taskID == id, dictation.phase == .paused else {
                return "pauseDictation effect does not match state"
            }
        case .resumeDictation(let id):
            guard let dictation = after.dictation, dictation.taskID == id, dictation.phase == .recording else {
                return "resumeDictation effect does not match state"
            }
        case .finishDictation(let id):
            guard let dictation = after.dictation, dictation.taskID == id, dictation.phase == .finishing else {
                return "finishDictation effect does not match state"
            }
        case .cancelDictation(let id):
            guard after.activity == .none else {
                return "cancelDictation \(id) left activity \(after.activity)"
            }
        case .retryDictation(let id):
            guard let dictation = after.dictation, dictation.taskID == id, dictation.phase == .finishing else {
                return "retryDictation effect does not match state"
            }
        case .discardDictation(let id):
            guard after.activity == .none else {
                return "discardDictation \(id) left activity \(after.activity)"
            }
        case .deliverDictation(let id, _):
            guard let dictation = after.dictation, dictation.taskID == id, dictation.phase == .delivering else {
                return "deliverDictation effect does not match state"
            }
        case .copyToPasteboard(let text):
            if let selection = before.selection, selection.length > 0 {
                let range = selection.clamped(to: before.draft)
                let selected = (before.draft as NSString).substring(with: NSRange(location: range.location, length: range.length))
                guard text == before.draft || text == selected else {
                    return "copyToPasteboard copied unrelated text"
                }
            } else {
                guard text == before.draft else {
                    return "copyToPasteboard copied \(text) instead of \(before.draft)"
                }
            }
        case .unloadSpeechWorkers(let reading, let dictation):
            guard reading, dictation else {
                return "unloadSpeechWorkers did not release both pools"
            }
            guard after.activity == .none,
                  after.draft.isEmpty,
                  after.cursor == nil,
                  after.selection == nil,
                  !after.canUndoDraft,
                  !after.canRedoDraft,
                  !after.keepLoaded,
                  !after.isVisible,
                  after.hiddenSinceMilliseconds == nil else {
                return "unloadSpeechWorkers left ephemeral state behind"
            }
        }
    }
    return nil
}

private func checkStep(
    before: InteractionState,
    event: InteractionEvent,
    effects: [InteractionEffect],
    after: InteractionState
) -> String? {
    guard after.isConsistent else {
        return "state is inconsistent"
    }
    guard after.capsuleState == after.viewState.state else {
        return "view state disagrees with capsule state"
    }
    guard after.phase == after.viewState.phase else {
        return "view state disagrees with phase"
    }
    guard after.activeTaskID == (after.reading?.taskID ?? after.dictation?.taskID) else {
        return "active task does not match activity"
    }
    if let effectFailure = checkEffects(before: before, event: event, after: after, effects: effects) {
        return effectFailure
    }
    if let taskID = eventTaskID(event), taskID != before.activeTaskID {
        guard effects.isEmpty, after == before else {
            return "stale task ID \(taskID) changed state while active was \(String(describing: before.activeTaskID))"
        }
        return nil
    }
    switch event {
    case .show:
        guard after.isVisible else {
            return "show did not make the capsule visible"
        }
        if before.activity == .none {
            guard effects.count == 1, case .captureInvocation(let id) = effects[0], after.invocation?.id == id else {
                return "show from idle did not capture a fresh invocation"
            }
        }
    case .hide(let now):
        if before.activity == .none || before.dictation?.phase == .failed {
            guard !after.isVisible,
                  after.hiddenSinceMilliseconds == now,
                  !after.isExpanded,
                  after.activity == before.activity else {
                return "hide did not record visibility and clock while keeping the activity"
            }
        } else {
            guard after == before, effects.isEmpty else {
                return "hide during speech changed state"
            }
        }
    case .tick:
        if effects.isEmpty {
            break
        }
        guard let hiddenSince = before.hiddenSinceMilliseconds,
              before.activity == .none,
              !before.isVisible,
              !before.keepLoaded,
              let now = tickNow(event),
              now >= hiddenSince &+ before.idleMilliseconds else {
            return "tick unloaded outside the idle hidden deadline"
        }
    case .setPolicy(let idleMilliseconds, let keepLoaded, _):
        guard after.idleMilliseconds == idleMilliseconds, after.keepLoaded == keepLoaded else {
            return "setPolicy did not store policy"
        }
    case .setMessage(let message):
        guard after.message == (message ?? "") else {
            return "setMessage did not store message"
        }
    case .expand:
        guard after.isExpanded else {
            return "expand did not expand"
        }
    case .collapse:
        guard !after.isExpanded else {
            return "collapse did not collapse"
        }
    case .toggleExpansion:
        guard after.isExpanded != before.isExpanded else {
            return "toggleExpansion did not flip expansion"
        }
    case .clickFollowAlongText:
        if let reading = before.reading, reading.source == .draft, reading.phase == .playing, !reading.isEditingDraft {
            guard effects == [.pauseReading(taskID: reading.taskID)],
                  after.reading?.phase == .paused,
                  after.reading?.isEditingDraft == true else {
                return "click in Draft follow-along did not pause and edit"
            }
        }
    case .changeDraft(let text, _):
        guard after.draft == text else {
            return "changeDraft did not store text"
        }
    case .pasteDraft(let text):
        guard after.draft == text else {
            return "pasteDraft did not replace draft"
        }
    case .clearDraft:
        guard after.draft.isEmpty else {
            return "clearDraft left text"
        }
    case .copyDraft:
        guard after.draft == before.draft, after.activity == before.activity else {
            return "copyDraft mutated state"
        }
    case .startDictation(let expanded, _, _):
        if before.activity == .none {
            guard effects.count == 1,
                  case .startDictation(let start) = effects[0],
                  after.dictation?.taskID == start.taskID,
                  after.capsuleState == (expanded ? .expandedDictation : .compactDictation) else {
                return "startDictation from idle did not start"
            }
        } else {
            guard after == before, effects.isEmpty else {
                return "startDictation during speech was not refused"
            }
        }
    case .startReading(let request):
        if before.activity == .none, !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard effects.count == 1, case .startReading(let start) = effects[0],
                  after.reading?.taskID == start.taskID,
                  after.reading?.text == request.text else {
                return "startReading from idle did not start"
            }
        } else if before.activity != .none {
            guard after == before, effects.isEmpty else {
                return "startReading during speech was not refused"
            }
        }
    case .finishDictation:
        if let dictation = before.dictation, dictation.phase == .recording || dictation.phase == .paused {
            guard effects == [.finishDictation(taskID: dictation.taskID)],
                  after.dictation?.phase == .finishing else {
                return "finishDictation did not move to finishing"
            }
        }
    case .toggleDictationPause:
        if let dictation = before.dictation, dictation.phase == .recording {
            guard effects == [.pauseDictation(taskID: dictation.taskID)],
                  after.dictation?.phase == .paused else {
                return "toggleDictationPause did not pause"
            }
        } else if let dictation = before.dictation, dictation.phase == .paused {
            guard effects == [.resumeDictation(taskID: dictation.taskID)],
                  after.dictation?.phase == .recording else {
                return "toggleDictationPause did not resume"
            }
        }
    case .destinationResolved(let taskID, let destination):
        if let dictation = before.dictation, dictation.taskID == taskID {
            guard after.dictation?.destination == destination else {
                return "destinationResolved did not update destination"
            }
        }
    case .dictationElapsed(let taskID, let milliseconds):
        if let dictation = before.dictation, dictation.taskID == taskID,
           dictation.phase == .recording || dictation.phase == .paused {
            guard after.dictation?.elapsedMilliseconds == milliseconds,
                  after.viewState.elapsedMilliseconds == milliseconds else {
                return "dictationElapsed did not update time"
            }
        }
    case .dictationPreview(let taskID, let text):
        if let dictation = before.dictation, dictation.taskID == taskID,
           dictation.phase == .recording || dictation.phase == .paused {
            guard after.dictation?.previewText == text else {
                return "dictationPreview did not update preview"
            }
        }
    case .dictationSegment(let taskID, let text):
        if let dictation = before.dictation, dictation.taskID == taskID,
           dictation.phase == .recording || dictation.phase == .paused, before.isExpanded {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                guard after.draft.contains(trimmed) else {
                    return "dictationSegment did not append to visible draft"
                }
            }
        }
    case .dictationFinished(let taskID, let remainingText):
        if let dictation = before.dictation, dictation.taskID == taskID, dictation.phase == .finishing {
            let trimmedRemaining = remainingText.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedPending = dictation.pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
            let combinedEmpty = trimmedRemaining.isEmpty && trimmedPending.isEmpty
            let delivered = effects.contains { effect in
                if case .deliverDictation = effect { return true }
                return false
            }
            if delivered {
                guard after.dictation?.phase == .delivering else {
                    return "verified dictation finish did not enter delivering"
                }
            } else if combinedEmpty {
                guard after.activity == .none, after.phase == .idle else {
                    return "empty result was treated as failure"
                }
            } else {
                guard after.activity == .none, after.isExpanded, after.capsuleState == .expandedText else {
                    return "dictation finish did not land in expanded draft"
                }
                let expected = [trimmedPending, trimmedRemaining]
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                guard after.draft.contains(expected) else {
                    return "dictation finish text missing from draft"
                }
            }
        }
    case .dictationFailed(let taskID, let message, let recordingKept):
        if let dictation = before.dictation, dictation.taskID == taskID, dictation.phase != .delivering {
            if dictation.phase == .finishing, recordingKept, dictation.attemptCount < 2 {
                guard effects == [.retryDictation(taskID: taskID)],
                      after.dictation?.attemptCount == 2,
                      after.dictation?.phase == .finishing else {
                    return "first kept failure did not retry once automatically"
                }
            } else if recordingKept {
                guard effects.isEmpty, after.dictation?.phase == .failed, after.message == message else {
                    return "final failure did not land in failed phase"
                }
            } else {
                guard effects.isEmpty, after.activity == .none, after.message == message else {
                    return "unkept failure did not end activity with message"
                }
            }
        }
    case .retryDictation(let taskID):
        if let dictation = before.dictation, dictation.taskID == taskID, dictation.phase == .failed, dictation.attemptCount >= 2 {
            guard effects == [.retryDictation(taskID: taskID)], after.dictation?.phase == .finishing else {
                return "manual retry did not start one finishing attempt"
            }
        }
    case .discardDictation(let taskID):
        if let dictation = before.dictation, dictation.taskID == taskID, dictation.phase == .failed {
            guard effects == [.discardDictation(taskID: taskID)], after.activity == .none else {
                return "discard did not end failed dictation"
            }
        }
    case .deliveryCompleted(let taskID, _):
        if let dictation = before.dictation, dictation.taskID == taskID, dictation.phase == .delivering {
            guard after.activity == .none else {
                return "delivery completion did not settle activity"
            }
        }
    case .readingPlaying(let taskID):
        if let reading = before.reading, reading.taskID == taskID, reading.phase == .loading {
            guard after.reading?.phase == .playing else {
                return "readingPlaying did not start playback"
            }
        }
    case .readingProgress(let taskID, let progress):
        if let reading = before.reading, reading.taskID == taskID {
            guard after.reading?.elapsedMilliseconds == progress.elapsedMilliseconds,
                  after.reading?.totalMilliseconds == progress.totalMilliseconds,
                  after.reading?.spokenWordRange == progress.spokenWordRange else {
                return "readingProgress did not store progress"
            }
        }
    case .readingFinished(let taskID):
        if let reading = before.reading, reading.taskID == taskID {
            guard after.activity == .none else {
                return "readingFinished did not settle activity"
            }
        }
    case .readingFailed(let taskID, let message):
        if let reading = before.reading, reading.taskID == taskID {
            guard after.activity == .none, after.message == message else {
                return "readingFailed did not settle with message"
            }
        }
    case .togglePlayback:
        if let reading = before.reading, reading.phase == .playing {
            guard effects == [.pauseReading(taskID: reading.taskID)], after.reading?.phase == .paused else {
                return "togglePlayback did not pause playing reading"
            }
        } else if let reading = before.reading, reading.phase == .paused {
            if effects == [.resumeReading(taskID: reading.taskID)] {
                guard after.reading?.phase == .playing else {
                    return "togglePlayback resume did not enter playing"
                }
            } else if effects.contains(.requestDraftReading) {
                guard after.activity == .none else {
                    return "togglePlayback request did not leave the draft view"
                }
            } else {
                guard reading.source == .draft,
                      before.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      after.activity == .none,
                      !after.message.isEmpty else {
                    return "togglePlayback on changed paused draft did not resume, request reading or report empty"
                }
            }
        }
    case .seek(let milliseconds):
        if let reading = before.reading {
            guard effects == [.seekReading(taskID: reading.taskID, toMilliseconds: milliseconds)],
                  after.reading?.elapsedMilliseconds == milliseconds else {
                return "seek did not update reading time"
            }
        }
    case .setReadingSpeed(let percent):
        if let reading = before.reading {
            guard effects == [.setReadingSpeed(taskID: reading.taskID, percent: percent)],
                  after.reading?.speedPercent == percent else {
                return "setReadingSpeed did not update speed"
            }
        }
    case .stopReading:
        if let reading = before.reading {
            guard effects == [.stopReading(taskID: reading.taskID)], after.activity == .none else {
                return "stopReading did not stop reading"
            }
        }
    case .invocationCaptured(let invocationID, let selection, let destination):
        if let invocation = before.invocation, invocation.id == invocationID {
            guard after.invocation?.selection == selection,
                  after.invocation?.destination == destination else {
                return "invocationCaptured did not store selection and destination"
            }
        }
    default:
        break
    }
    return nil
}

private func tickNow(_ event: InteractionEvent) -> UInt64? {
    if case .tick(let now) = event {
        return now
    }
    return nil
}

@MainActor
@Test func tenThousandRandomSequencesNeverReachInvalidState() {
    let seed = stableSeed
    var rng = SplitMix64(seed: seed)
    var shortestFailure: String?
    var shortestLength = Int.max
    var failingSequences = 0
    let sequenceCount = 10_000
    let stepsPerSequence = 60
    for _ in 0..<sequenceCount {
        let store = InteractionStore()
        var trace: [String] = []
        var sequenceFailed = false
        for _ in 0..<stepsPerSequence {
            let before = store.state
            let event = randomEvent(&rng, state: before)
            trace.append(String(describing: event))
            let effects = store.apply(event)
            let after = store.state
            if let reason = checkStep(before: before, event: event, effects: effects, after: after) {
                sequenceFailed = true
                if trace.count < shortestLength {
                    shortestLength = trace.count
                    shortestFailure = "seed=\(seed) prefix=\(trace.joined(separator: " | ")) reason=\(reason)"
                }
                break
            }
        }
        if sequenceFailed {
            failingSequences += 1
        }
    }
    if let shortestFailure {
        print(shortestFailure)
    }
    #expect(shortestFailure == nil, "\(shortestFailure ?? "") failingSequences=\(failingSequences)")
}

@MainActor
@Test func randomSequencesWithOnlyIdleAndDraftEventsStayConsistent() {
    var rng = SplitMix64(seed: 0xA11CE)
    for _ in 0..<10_000 {
        let store = InteractionStore()
        let text = randomTexts[rng.bounded(randomTexts.count)]
        let range = TextRange(location: rng.bounded(20) - 2, length: rng.bounded(8) - 1)
        let events: [InteractionEvent] = [
            .show(now: UInt64(rng.bounded(1_000))),
            .changeDraft(text: text, selection: range),
            .selectDraft(range),
            .pasteAtCursor(text: randomTexts[rng.bounded(randomTexts.count)]),
            .pasteDraft(text: text),
            .clearDraft,
            .undoDraft,
            .redoDraft,
            .copyDraft,
            .expand,
            .toggleExpansion,
            .collapse,
            .hide(now: UInt64(rng.bounded(1_000))),
            .tick(now: UInt64(rng.bounded(1_000_000))),
            .setMessage(rng.chance(1, outOf: 2) ? nil : "done")
        ]
        var failure: String?
        for event in events {
            let before = store.state
            let effects = store.apply(event)
            let after = store.state
            if let reason = checkStep(before: before, event: event, effects: effects, after: after) {
                failure = "seed=0xA11CE prefix=\(event) reason=\(reason)"
                break
            }
            #expect(after.isConsistent)
        }
        if let failure {
            print(failure)
            #expect(Bool(false))
            return
        }
    }
}
