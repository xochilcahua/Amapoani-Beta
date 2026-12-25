import Foundation
import Testing
import AmapoaniCore

enum FixtureKind: String, CaseIterable {
    case idle
    case idleExpanded
    case compactDictRecording
    case compactDictPaused
    case compactDictFinishing
    case compactDictDelivering
    case compactDictFailedKept
    case compactDictFailedNoRecording
    case expandedDictRecording
    case expandedDictPaused
    case expandedDictFinishing
    case expandedDictDelivering
    case expandedDictFailedKept
    case compactPlaybackLoading
    case compactPlaybackPlaying
    case compactPlaybackPaused
    case expandedFollowAlongLoading
    case expandedFollowAlongPlaying
    case expandedFollowAlongPaused
    case expandedDraftEditingPaused
    case expandedSelectionLoading
    case expandedSelectionPlaying
    case expandedSelectionPaused
    case expandedSelectionFollowAlongPlaying
}

struct Fixture {
    let kind: FixtureKind
    let store: InteractionStore
    let before: InteractionState
}

@MainActor
func makeFixture(_ kind: FixtureKind) throws -> Fixture {
    let store = InteractionStore()
    switch kind {
    case .idle:
        break
    case .idleExpanded:
        store.apply(.expand)
    case .compactDictRecording:
        store.apply(.startDictation(expanded: false, destination: .none))
    case .compactDictPaused:
        store.apply(.startDictation(expanded: false, destination: .none))
        store.apply(.toggleDictationPause)
    case .compactDictFinishing:
        store.apply(.startDictation(expanded: false, destination: .none))
        store.apply(.finishDictation)
    case .compactDictDelivering:
        store.apply(.startDictation(expanded: false, destination: .verified(label: "Target")))
        store.apply(.finishDictation)
        store.apply(.dictationFinished(taskID: try currentTask(store), remainingText: "Deliver"))
    case .compactDictFailedKept:
        store.apply(.startDictation(expanded: false, destination: .none))
        store.apply(.finishDictation)
        let taskID = try currentTask(store)
        store.apply(.dictationFailed(taskID: taskID, message: "one", recordingKept: true))
        store.apply(.dictationFailed(taskID: taskID, message: "two", recordingKept: true))
    case .compactDictFailedNoRecording:
        store.apply(.startDictation(expanded: false, destination: .none))
        store.apply(.finishDictation)
        store.apply(.dictationFailed(taskID: try currentTask(store), message: "none", recordingKept: false))
    case .expandedDictRecording:
        store.apply(.startDictation(expanded: true, destination: .none))
    case .expandedDictPaused:
        store.apply(.startDictation(expanded: true, destination: .none))
        store.apply(.toggleDictationPause)
    case .expandedDictFinishing:
        store.apply(.startDictation(expanded: true, destination: .none))
        store.apply(.finishDictation)
    case .expandedDictDelivering:
        store.apply(.startDictation(expanded: false, destination: .verified(label: "Target")))
        store.apply(.finishDictation)
        store.apply(.dictationFinished(taskID: try currentTask(store), remainingText: "Deliver"))
        store.apply(.expand)
    case .expandedDictFailedKept:
        store.apply(.startDictation(expanded: true, destination: .none))
        store.apply(.finishDictation)
        let taskID = try currentTask(store)
        store.apply(.dictationFailed(taskID: taskID, message: "one", recordingKept: true))
        store.apply(.dictationFailed(taskID: taskID, message: "two", recordingKept: true))
    case .compactPlaybackLoading:
        store.apply(.startReading(ReadingRequest(source: .draft, text: "Script")))
    case .compactPlaybackPlaying:
        store.apply(.startReading(ReadingRequest(source: .draft, text: "Script")))
        store.apply(.readingPlaying(taskID: try currentTask(store)))
    case .compactPlaybackPaused:
        store.apply(.startReading(ReadingRequest(source: .draft, text: "Script")))
        store.apply(.readingPlaying(taskID: try currentTask(store)))
        store.apply(.togglePlayback)
    case .expandedFollowAlongLoading:
        store.apply(.changeDraft(text: "Draft text", selection: TextRange(location: 10, length: 0)))
        store.apply(.expand)
        store.apply(.startReading(ReadingRequest(source: .draft, text: "Draft text")))
    case .expandedFollowAlongPlaying:
        store.apply(.changeDraft(text: "Draft text", selection: TextRange(location: 10, length: 0)))
        store.apply(.expand)
        store.apply(.startReading(ReadingRequest(source: .draft, text: "Draft text")))
        store.apply(.readingPlaying(taskID: try currentTask(store)))
    case .expandedFollowAlongPaused:
        store.apply(.changeDraft(text: "Draft text", selection: TextRange(location: 10, length: 0)))
        store.apply(.expand)
        store.apply(.startReading(ReadingRequest(source: .draft, text: "Draft text")))
        store.apply(.readingPlaying(taskID: try currentTask(store)))
        store.apply(.togglePlayback)
    case .expandedDraftEditingPaused:
        store.apply(.changeDraft(text: "Draft text", selection: TextRange(location: 10, length: 0)))
        store.apply(.expand)
        store.apply(.startReading(ReadingRequest(source: .draft, text: "Draft text")))
        store.apply(.readingPlaying(taskID: try currentTask(store)))
        store.apply(.clickFollowAlongText)
    case .expandedSelectionLoading:
        store.apply(.changeDraft(text: "Notes", selection: TextRange(location: 5, length: 0)))
        store.apply(.expand)
        store.apply(.startReading(ReadingRequest(source: .selection, text: "Selected text")))
    case .expandedSelectionPlaying:
        store.apply(.changeDraft(text: "Notes", selection: TextRange(location: 5, length: 0)))
        store.apply(.expand)
        store.apply(.startReading(ReadingRequest(source: .selection, text: "Selected text")))
        store.apply(.readingPlaying(taskID: try currentTask(store)))
    case .expandedSelectionPaused:
        store.apply(.changeDraft(text: "Notes", selection: TextRange(location: 5, length: 0)))
        store.apply(.expand)
        store.apply(.startReading(ReadingRequest(source: .selection, text: "Selected text")))
        store.apply(.readingPlaying(taskID: try currentTask(store)))
        store.apply(.togglePlayback)
    case .expandedSelectionFollowAlongPlaying:
        store.apply(.changeDraft(text: "Notes", selection: TextRange(location: 5, length: 0)))
        store.apply(.expand)
        store.apply(.startReading(ReadingRequest(source: .selection, text: "Selected text")))
        store.apply(.readingPlaying(taskID: try currentTask(store)))
        store.apply(.showFollowAlong)
    }
    return Fixture(kind: kind, store: store, before: store.state)
}

@MainActor
func currentTask(_ store: InteractionStore) throws -> SpeechTaskID {
    try #require(store.state.activeTaskID)
}

enum EventKind: String, CaseIterable {
    case show
    case hide
    case tick
    case setPolicy
    case setMessage
    case invocationCaptured
    case expand
    case collapse
    case toggleExpansion
    case showDraft
    case showFollowAlong
    case clickFollowAlongText
    case changeDraft
    case selectDraft
    case pasteDraft
    case pasteAtCursor
    case clearDraft
    case undoDraft
    case redoDraft
    case copyDraft
    case startDictation
    case destinationResolved
    case dictationElapsed
    case toggleDictationPause
    case finishDictation
    case cancelDictation
    case retryDictation
    case discardDictation
    case dictationPreview
    case dictationSegment
    case dictationFinished
    case dictationFailed
    case deliveryCompleted
    case startReading
    case readingPlaying
    case readingProgress
    case readingFinished
    case readingFailed
    case togglePlayback
    case seek
    case setReadingSpeed
    case stopReading
}

func tableEvent(_ kind: EventKind, taskID: SpeechTaskID) -> InteractionEvent {
    switch kind {
    case .show: return .show(now: 100)
    case .hide: return .hide(now: 200)
    case .tick: return .tick(now: 500_000)
    case .setPolicy: return .setPolicy(idleMilliseconds: 1_000, keepLoaded: false, now: 300)
    case .setMessage: return .setMessage("hello")
    case .invocationCaptured:
        return .invocationCaptured(invocationID: InvocationID(rawValue: 987_654), selection: .text("Ext"), destination: .verified(label: "Ext"))
    case .expand: return .expand
    case .collapse: return .collapse
    case .toggleExpansion: return .toggleExpansion
    case .showDraft: return .showDraft
    case .showFollowAlong: return .showFollowAlong
    case .clickFollowAlongText: return .clickFollowAlongText
    case .changeDraft: return .changeDraft(text: "changed text", selection: TextRange(location: 0, length: 0))
    case .selectDraft: return .selectDraft(TextRange(location: 0, length: 0))
    case .pasteDraft: return .pasteDraft(text: "pasted")
    case .pasteAtCursor: return .pasteAtCursor(text: "pasted")
    case .clearDraft: return .clearDraft
    case .undoDraft: return .undoDraft
    case .redoDraft: return .redoDraft
    case .copyDraft: return .copyDraft
    case .startDictation: return .startDictation(expanded: false, destination: .none)
    case .destinationResolved: return .destinationResolved(taskID: taskID, destination: .verified(label: "Resolved"))
    case .dictationElapsed: return .dictationElapsed(taskID: taskID, milliseconds: 1_234)
    case .toggleDictationPause: return .toggleDictationPause
    case .finishDictation: return .finishDictation
    case .cancelDictation: return .cancelDictation
    case .retryDictation: return .retryDictation(taskID: taskID)
    case .discardDictation: return .discardDictation(taskID: taskID)
    case .dictationPreview: return .dictationPreview(taskID: taskID, text: "preview")
    case .dictationSegment: return .dictationSegment(taskID: taskID, text: "segment")
    case .dictationFinished: return .dictationFinished(taskID: taskID, remainingText: "Final words")
    case .dictationFailed: return .dictationFailed(taskID: taskID, message: "failure", recordingKept: true)
    case .deliveryCompleted: return .deliveryCompleted(taskID: taskID, outcome: .confirmed)
    case .startReading: return .startReading(ReadingRequest(source: .draft, text: "New reading"))
    case .readingPlaying: return .readingPlaying(taskID: taskID)
    case .readingProgress:
        return .readingProgress(taskID: taskID, progress: ReadingProgress(elapsedMilliseconds: 321, totalMilliseconds: 654, spokenWordRange: TextRange(location: 0, length: 4)))
    case .readingFinished: return .readingFinished(taskID: taskID)
    case .readingFailed: return .readingFailed(taskID: taskID, message: "read failed")
    case .togglePlayback: return .togglePlayback
    case .seek: return .seek(toMilliseconds: 777)
    case .setReadingSpeed: return .setReadingSpeed(percent: 150)
    case .stopReading: return .stopReading
    }
}

func refusal(_ name: String, _ before: InteractionState, _ after: InteractionState, _ effects: [InteractionEffect]) {
    #expect(after == before, "\(name)")
    #expect(effects.isEmpty, "\(name)")
}

func verifyTransition(
    kind: EventKind,
    fixture: Fixture,
    after: InteractionState,
    effects: [InteractionEffect],
    before: InteractionState
) {
    let name = "\(fixture.kind.rawValue).\(kind.rawValue)"
    let taskID = before.activeTaskID ?? SpeechTaskID(rawValue: 1)
    let isReading: Bool
    if case .reading = before.activity { isReading = true } else { isReading = false }
    let isDictating: Bool
    if case .dictation = before.activity { isDictating = true } else { isDictating = false }
    let dictationPhase = before.dictation?.phase
    let reading = before.reading
    switch kind {
    case .show:
        #expect(after.isVisible, "\(name)")
        #expect(after.hiddenSinceMilliseconds == nil, "\(name)")
        #expect(after.activity == before.activity, "\(name)")
        #expect(after.draft == before.draft, "\(name)")
        #expect(after.isExpanded == before.isExpanded, "\(name)")
        if isReading || isDictating {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.invocation == before.invocation, "\(name)")
        } else {
            #expect(effects.count == 1, "\(name)")
            if case .captureInvocation(let id) = effects.first {
                #expect(after.invocation?.id == id, "\(name)")
                #expect(after.invocation?.selection == nil, "\(name)")
                #expect(after.invocation?.destination == nil, "\(name)")
            } else {
                #expect(Bool(false), "\(name)")
            }
        }
    case .hide:
        let failedDictation = before.dictation?.phase == .failed
        if isReading || (isDictating && !failedDictation) {
            refusal(name, before, after, effects)
        } else {
            #expect(effects.isEmpty, "\(name)")
            #expect(!after.isVisible, "\(name)")
            #expect(after.hiddenSinceMilliseconds == 200, "\(name)")
            #expect(!after.isExpanded, "\(name)")
            #expect(after.draft == before.draft, "\(name)")
            #expect(after.activity == before.activity, "\(name)")
        }
    case .tick:
        refusal(name, before, after, effects)
    case .setPolicy:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.idleMilliseconds == 1_000, "\(name)")
        #expect(!after.keepLoaded, "\(name)")
        #expect(after.draft == before.draft, "\(name)")
        #expect(after.activity == before.activity, "\(name)")
    case .setMessage:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.message == "hello", "\(name)")
        #expect(after.activity == before.activity, "\(name)")
    case .invocationCaptured:
        refusal(name, before, after, effects)
    case .expand:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.isExpanded, "\(name)")
        if isDictating {
            #expect(after.dictation?.staysInDraft == before.dictation?.staysInDraft, "\(name)")
        }
        #expect(after.activity != .none || before.activity == .none, "\(name)")
    case .collapse:
        #expect(effects.isEmpty, "\(name)")
        #expect(!after.isExpanded, "\(name)")
        if isDictating {
            #expect(after.dictation?.staysInDraft == before.dictation?.staysInDraft, "\(name)")
        }
    case .toggleExpansion:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.isExpanded == !before.isExpanded, "\(name)")
        if isDictating && !before.isExpanded {
            #expect(after.dictation?.staysInDraft == before.dictation?.staysInDraft, "\(name)")
        }
    case .showDraft:
        if let reading {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.reading?.isEditingDraft == true, "\(name)")
            #expect(after.reading?.taskID == reading.taskID, "\(name)")
            #expect(after.reading?.text == reading.text, "\(name)")
            #expect(after.reading?.phase == reading.phase, "\(name)")
            if after.capsuleState == .expandedText {
                #expect(after.expandedTextMode == .draft, "\(name)")
            }
        } else {
            refusal(name, before, after, effects)
        }
    case .showFollowAlong:
        if let reading {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.reading?.isEditingDraft == false, "\(name)")
            #expect(after.reading?.taskID == reading.taskID, "\(name)")
            #expect(after.reading?.text == reading.text, "\(name)")
            #expect(after.reading?.phase == reading.phase, "\(name)")
            if after.capsuleState == .expandedText {
                #expect(after.expandedTextMode == .followAlong, "\(name)")
            }
        } else {
            refusal(name, before, after, effects)
        }
    case .clickFollowAlongText:
        if let reading, reading.source == .draft, !reading.isEditingDraft {
            #expect(after.reading?.isEditingDraft == true, "\(name)")
            #expect(after.reading?.taskID == reading.taskID, "\(name)")
            #expect(after.reading?.text == reading.text, "\(name)")
            #expect(after.draft == before.draft, "\(name)")
            if reading.phase == .playing {
                #expect(effects == [.pauseReading(taskID: reading.taskID)], "\(name)")
                #expect(after.phase == .paused, "\(name)")
            } else {
                #expect(effects.isEmpty, "\(name)")
                #expect(after.reading?.phase == reading.phase, "\(name)")
            }
        } else {
            refusal(name, before, after, effects)
        }
    case .changeDraft:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.draft == "changed text", "\(name)")
        #expect(after.isConsistent, "\(name)")
        if let reading {
            #expect(after.reading?.taskID == reading.taskID, "\(name)")
            #expect(after.reading?.phase == reading.phase, "\(name)")
            #expect(after.reading?.text == reading.text, "\(name)")
            #expect(after.reading?.elapsedMilliseconds == reading.elapsedMilliseconds, "\(name)")
        }
        if isDictating && before.isExpanded {
            #expect(after.dictation?.hadInlineEdit == true, "\(name)")
        }
        if !isReading && !isDictating {
            #expect(after.capsuleState == before.capsuleState, "\(name)")
            #expect(after.phase == before.phase, "\(name)")
        }
    case .selectDraft, .undoDraft, .redoDraft:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.isConsistent, "\(name)")
        #expect(after.activity == before.activity || after.phase == before.phase, "\(name)")
    case .pasteDraft:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.draft == "pasted", "\(name)")
        #expect(after.isConsistent, "\(name)")
    case .pasteAtCursor:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.draft.contains("pasted"), "\(name)")
        #expect(after.isConsistent, "\(name)")
    case .clearDraft:
        #expect(effects.isEmpty, "\(name)")
        #expect(after.draft.isEmpty, "\(name)")
        #expect(after.isConsistent, "\(name)")
    case .copyDraft:
        #expect(effects == [.copyToPasteboard(text: before.draft)], "\(name)")
        #expect(after.draft == before.draft, "\(name)")
        #expect(after.activity == before.activity, "\(name)")
    case .startDictation:
        if isReading || isDictating {
            refusal(name, before, after, effects)
        } else {
            #expect(effects.count == 1, "\(name)")
            if case .startDictation(let start) = effects.first {
                #expect(start.expanded == false, "\(name)")
                #expect(start.destination == .none, "\(name)")
                #expect(after.activeTaskID == start.taskID, "\(name)")
                #expect(after.phase == .recording, "\(name)")
                #expect(after.capsuleState == .compactDictation, "\(name)")
                #expect(after.dictation?.startedExpanded == false, "\(name)")
                #expect(after.dictation?.staysInDraft == false, "\(name)")
            } else {
                #expect(Bool(false), "\(name)")
            }
            #expect(after.draft == before.draft, "\(name)")
        }
    case .destinationResolved:
        if isDictating && before.activeTaskID == taskID {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.dictation?.destination == .verified(label: "Resolved"), "\(name)")
            #expect(after.viewState.destinationLabel == "Resolved", "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .dictationElapsed:
        if isDictating, before.activeTaskID == taskID, dictationPhase == .recording || dictationPhase == .paused {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.dictation?.elapsedMilliseconds == 1_234, "\(name)")
            #expect(after.viewState.elapsedMilliseconds == 1_234, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .toggleDictationPause:
        if isDictating, let dictation = before.dictation, dictationPhase == .recording {
            #expect(effects == [.pauseDictation(taskID: dictation.taskID)], "\(name)")
            #expect(after.phase == .paused, "\(name)")
        } else if isDictating, let dictation = before.dictation, dictationPhase == .paused {
            #expect(effects == [.resumeDictation(taskID: dictation.taskID)], "\(name)")
            #expect(after.phase == .recording, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .finishDictation:
        if isDictating, let dictation = before.dictation, dictationPhase == .recording || dictationPhase == .paused {
            #expect(effects == [.finishDictation(taskID: dictation.taskID)], "\(name)")
            #expect(after.phase == .finishing, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .cancelDictation:
        if isDictating, let dictation = before.dictation,
           dictation.phase == .recording || dictation.phase == .paused {
            #expect(effects == [.cancelDictation(taskID: dictation.taskID)], "\(name)")
            #expect(after.activity == .none, "\(name)")
            #expect(after.phase == .idle, "\(name)")
            #expect(after.draft == before.draft, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .retryDictation:
        if isDictating, let dictation = before.dictation, dictation.phase == .failed, dictation.attemptCount >= 2 {
            #expect(effects == [.retryDictation(taskID: dictation.taskID)], "\(name)")
            #expect(after.phase == .finishing, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .discardDictation:
        if isDictating, let dictation = before.dictation, dictation.phase == .failed {
            #expect(effects == [.discardDictation(taskID: dictation.taskID)], "\(name)")
            #expect(after.activity == .none, "\(name)")
            #expect(after.phase == .idle, "\(name)")
            #expect(after.draft == before.draft, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .dictationPreview:
        if isDictating, before.activeTaskID == taskID, dictationPhase == .recording || dictationPhase == .paused {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.dictation?.previewText == "preview", "\(name)")
            #expect(after.draft == before.draft, "\(name)")
            #expect(after.phase == before.phase, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .dictationSegment:
        if isDictating, before.activeTaskID == taskID, dictationPhase == .recording || dictationPhase == .paused {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.isConsistent, "\(name)")
            #expect(after.phase == before.phase, "\(name)")
            if before.isExpanded {
                #expect(after.draft.contains("segment"), "\(name)")
            } else {
                #expect(after.draft == before.draft, "\(name)")
            }
        } else {
            refusal(name, before, after, effects)
        }
    case .dictationFinished:
        if isDictating, before.activeTaskID == taskID, dictationPhase == .finishing {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.activity == .none, "\(name)")
            #expect(after.isExpanded, "\(name)")
            #expect(after.phase == .idle, "\(name)")
            #expect(after.draft.contains("Final words"), "\(name)")
            #expect(after.isConsistent, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .dictationFailed:
        if isDictating, let dictation = before.dictation {
            if dictation.phase == .delivering {
                refusal(name, before, after, effects)
            } else if dictation.phase == .finishing, dictation.attemptCount < 2 {
                #expect(effects == [.retryDictation(taskID: dictation.taskID)], "\(name)")
                #expect(after.phase == .finishing, "\(name)")
                #expect(after.dictation?.attemptCount == 2, "\(name)")
                #expect(after.message == before.message, "\(name)")
            } else {
                #expect(effects.isEmpty, "\(name)")
                #expect(after.phase == .failed, "\(name)")
                #expect(after.message == "failure", "\(name)")
                #expect(after.viewState.isEnabled(.retry), "\(name)")
                #expect(after.viewState.isEnabled(.discard), "\(name)")
            }
        } else {
            refusal(name, before, after, effects)
        }
    case .deliveryCompleted:
        if isDictating, dictationPhase == .delivering {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.activity == .none, "\(name)")
            #expect(after.phase == .idle, "\(name)")
            #expect(after.draft == before.draft, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .startReading:
        if isReading || isDictating {
            refusal(name, before, after, effects)
        } else {
            #expect(effects.count == 1, "\(name)")
            if case .startReading(let start) = effects.first {
                #expect(start.request == ReadingRequest(source: .draft, text: "New reading"), "\(name)")
                #expect(after.activeTaskID == start.taskID, "\(name)")
                #expect(after.phase == .loading, "\(name)")
                #expect(after.capsuleState == (before.isExpanded ? .expandedText : .compactPlayback), "\(name)")
            } else {
                #expect(Bool(false), "\(name)")
            }
            #expect(after.draft == before.draft, "\(name)")
        }
    case .readingPlaying:
        if let reading, reading.taskID == taskID, reading.phase == .loading {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.phase == .playing, "\(name)")
            #expect(after.reading?.taskID == reading.taskID, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .readingProgress:
        if let reading, reading.taskID == taskID {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.reading?.elapsedMilliseconds == 321, "\(name)")
            #expect(after.reading?.totalMilliseconds == 654, "\(name)")
            #expect(after.reading?.spokenWordRange == TextRange(location: 0, length: 4), "\(name)")
            #expect(after.isConsistent, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .readingFinished:
        if let reading, reading.taskID == taskID {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.activity == .none, "\(name)")
            #expect(after.phase == .idle, "\(name)")
            #expect(after.draft == before.draft, "\(name)")
            #expect(after.isExpanded == before.isExpanded, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .readingFailed:
        if let reading, reading.taskID == taskID {
            #expect(effects.isEmpty, "\(name)")
            #expect(after.activity == .none, "\(name)")
            #expect(after.phase == .idle, "\(name)")
            #expect(after.message == "read failed", "\(name)")
            #expect(after.draft == before.draft, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .togglePlayback:
        if let reading, let current = before.reading {
            if reading.phase == .playing {
                #expect(effects == [.pauseReading(taskID: current.taskID)], "\(name)")
                #expect(after.phase == .paused, "\(name)")
            } else if reading.phase == .paused {
                #expect(effects == [.resumeReading(taskID: current.taskID)], "\(name)")
                #expect(after.phase == .playing, "\(name)")
                #expect(after.reading?.elapsedMilliseconds == reading.elapsedMilliseconds, "\(name)")
            } else {
                refusal(name, before, after, effects)
            }
        } else {
            refusal(name, before, after, effects)
        }
    case .seek:
        if let reading {
            #expect(effects == [.seekReading(taskID: reading.taskID, toMilliseconds: 777)], "\(name)")
            #expect(after.reading?.elapsedMilliseconds == 777, "\(name)")
            #expect(after.reading?.taskID == reading.taskID, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .setReadingSpeed:
        if let reading {
            #expect(effects == [.setReadingSpeed(taskID: reading.taskID, percent: 150)], "\(name)")
            #expect(after.reading?.speedPercent == 150, "\(name)")
            #expect(after.reading?.taskID == reading.taskID, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    case .stopReading:
        if let reading {
            #expect(effects == [.stopReading(taskID: reading.taskID)], "\(name)")
            #expect(after.activity == .none, "\(name)")
            #expect(after.phase == .idle, "\(name)")
            #expect(after.draft == before.draft, "\(name)")
        } else {
            refusal(name, before, after, effects)
        }
    }
}

@Test @MainActor
func transitionTableCoversEveryStatePhaseAndEvent() throws {
    for fixtureKind in FixtureKind.allCases {
        let fixture = try makeFixture(fixtureKind)
        let taskID = fixture.before.activeTaskID ?? SpeechTaskID(rawValue: 1)
        for eventKind in EventKind.allCases {
            let store = try makeFixture(fixtureKind).store
            let before = store.state
            let effects = store.apply(tableEvent(eventKind, taskID: taskID))
            let after = store.state
            verifyTransition(kind: eventKind, fixture: fixture, after: after, effects: effects, before: before)
            #expect(after.isConsistent, "\(fixtureKind.rawValue).\(eventKind.rawValue) consistent")
            let stateAfterConsistency = store.state
            #expect(stateAfterConsistency == after, "\(fixtureKind.rawValue).\(eventKind.rawValue) state")
        }
    }
}

func staleTaskEvents(_ taskID: SpeechTaskID) -> [(String, InteractionEvent)] {
    let old = SpeechTaskID(rawValue: taskID.rawValue &+ 99_991)
    return [
        ("destinationResolved", .destinationResolved(taskID: old, destination: .verified(label: "Old"))),
        ("dictationElapsed", .dictationElapsed(taskID: old, milliseconds: 9_999)),
        ("retryDictation", .retryDictation(taskID: old)),
        ("discardDictation", .discardDictation(taskID: old)),
        ("dictationPreview", .dictationPreview(taskID: old, text: "old")),
        ("dictationSegment", .dictationSegment(taskID: old, text: "old")),
        ("dictationResult", .dictationFinished(taskID: old, remainingText: "old")),
        ("dictationFailed", .dictationFailed(taskID: old, message: "old", recordingKept: true)),
        ("deliveryCompleted", .deliveryCompleted(taskID: old, outcome: .confirmed)),
        ("readingPlaying", .readingPlaying(taskID: old)),
        ("readingProgress", .readingProgress(taskID: old, progress: ReadingProgress(elapsedMilliseconds: 99, totalMilliseconds: 99))),
        ("readingFinished", .readingFinished(taskID: old)),
        ("readingFailed", .readingFailed(taskID: old, message: "old"))
    ]
}

@Test @MainActor
func staleAndWrongTaskIDsAreRefusedInEveryState() throws {
    for fixtureKind in FixtureKind.allCases {
        let fixture = try makeFixture(fixtureKind)
        let taskID = fixture.before.activeTaskID ?? SpeechTaskID(rawValue: 5)
        for (label, event) in staleTaskEvents(taskID) {
            let store = try makeFixture(fixtureKind).store
            let before = store.state
            let effects = store.apply(event)
            refusal("\(fixtureKind.rawValue).stale.\(label)", before, store.state, effects)
        }
    }
}

@Test @MainActor
func matchingInvocationCapturedUpdatesSelectionAndDestination() throws {
    let store = InteractionStore()
    let showEffects = store.apply(.show(now: 0))
    let invocationID = try #require(showEffects.compactMap { effect -> InvocationID? in
        if case .captureInvocation(let id) = effect { return id }
        return nil
    }.first)
    let effects = store.apply(.invocationCaptured(
        invocationID: invocationID,
        selection: .text("Selected"),
        destination: .verified(label: "Field")
    ))
    #expect(effects.isEmpty)
    #expect(store.state.invocation?.id == invocationID)
    #expect(store.state.invocation?.selection == .text("Selected"))
    #expect(store.state.invocation?.destination == .verified(label: "Field"))
    let stale = store.apply(.invocationCaptured(
        invocationID: InvocationID(rawValue: invocationID.rawValue &+ 5_000),
        selection: .empty,
        destination: .unavailable
    ))
    #expect(stale.isEmpty)
    #expect(store.state.invocation?.selection == .text("Selected"))
}

@Test @MainActor
func repeatedShowsProduceDistinctInvocationIDs() throws {
    let store = InteractionStore()
    let first = store.apply(.show(now: 0)).compactMap { effect -> InvocationID? in
        if case .captureInvocation(let id) = effect { return id }
        return nil
    }
    let second = store.apply(.show(now: 10)).compactMap { effect -> InvocationID? in
        if case .captureInvocation(let id) = effect { return id }
        return nil
    }
    let firstID = try #require(first.first)
    let secondID = try #require(second.first)
    #expect(firstID != secondID)
    #expect(store.state.invocation?.id == secondID)
}

@MainActor
@Test func setMessageClearsWithNil() {
    let store = InteractionStore()
    store.apply(.setMessage("notice"))
    #expect(store.state.message == "notice")
    store.apply(.setMessage(nil))
    #expect(store.state.message.isEmpty)
}

@MainActor
@Test func storeNotifiesObserversAndStopsAfterRemoval() {
    let store = InteractionStore()
    var observed: [String] = []
    let token = store.addObserver { state in
        observed.append(state.message)
    }
    store.apply(.setMessage("first"))
    #expect(observed == ["first"])
    store.removeObserver(token)
    store.apply(.setMessage("second"))
    #expect(observed == ["first"])
    #expect(store.state.message == "second")
}
