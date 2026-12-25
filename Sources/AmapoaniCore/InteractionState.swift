import Foundation

public enum CapsuleState: String, CaseIterable, Equatable, Sendable {
    case idle
    case compactDictation
    case expandedDictation
    case compactPlayback
    case expandedText
}

public enum CapsulePhase: String, CaseIterable, Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case recording
    case finishing
    case delivering
    case failed
}

public enum ReadingPhase: String, CaseIterable, Equatable, Sendable {
    case loading
    case playing
    case paused
}

public enum DictationPhase: String, CaseIterable, Equatable, Sendable {
    case recording
    case paused
    case finishing
    case delivering
    case failed
}

public enum ExpandedTextMode: String, Equatable, Sendable {
    case followAlong
    case draft
}

public enum ReadingSource: Equatable, Sendable {
    case selection
    case draft
    case preview
}

public struct ReadingRequest: Equatable, Sendable {
    public var source: ReadingSource
    public var text: String
    public var language: SpeechLanguage
    public var voice: ReadingVoice?
    public var speedPercent: Int
    public var maxDurationMilliseconds: UInt64?
    public var resumeFromUTF16: Int?
    public var resumeElapsedMilliseconds: UInt64

    public init(
        source: ReadingSource,
        text: String,
        language: SpeechLanguage = .automatic,
        voice: ReadingVoice? = nil,
        speedPercent: Int = 100,
        maxDurationMilliseconds: UInt64? = nil,
        resumeFromUTF16: Int? = nil,
        resumeElapsedMilliseconds: UInt64 = 0
    ) {
        self.source = source
        self.text = text
        self.language = language
        self.voice = voice
        self.speedPercent = speedPercent
        self.maxDurationMilliseconds = maxDurationMilliseconds
        self.resumeFromUTF16 = resumeFromUTF16
        self.resumeElapsedMilliseconds = resumeElapsedMilliseconds
    }
}

public struct ReadingProgress: Equatable, Sendable {
    public var elapsedMilliseconds: UInt64
    public var totalMilliseconds: UInt64
    public var spokenWordRange: TextRange?

    public init(
        elapsedMilliseconds: UInt64 = 0,
        totalMilliseconds: UInt64 = 0,
        spokenWordRange: TextRange? = nil
    ) {
        self.elapsedMilliseconds = elapsedMilliseconds
        self.totalMilliseconds = totalMilliseconds
        self.spokenWordRange = spokenWordRange
    }
}

public struct ReadingState: Equatable, Sendable {
    public var phase: ReadingPhase
    public let taskID: SpeechTaskID
    public var source: ReadingSource
    public var text: String
    public var language: SpeechLanguage
    public var elapsedMilliseconds: UInt64
    public var totalMilliseconds: UInt64
    public var spokenWordRange: TextRange?
    public var draftRevisionAtStart: UInt64
    public var draftTextAtStart: String
    public var speedPercent: Int
    public var voice: ReadingVoice?
    public var maxDurationMilliseconds: UInt64?
    public var startedExpanded: Bool
    public var isEditingDraft: Bool
    public var draftRevisionAtEditStart: UInt64?

    public init(
        phase: ReadingPhase = .loading,
        taskID: SpeechTaskID,
        source: ReadingSource,
        text: String,
        language: SpeechLanguage = .automatic,
        elapsedMilliseconds: UInt64 = 0,
        totalMilliseconds: UInt64 = 0,
        spokenWordRange: TextRange? = nil,
        draftRevisionAtStart: UInt64 = 0,
        draftTextAtStart: String = "",
        speedPercent: Int = 100,
        voice: ReadingVoice? = nil,
        maxDurationMilliseconds: UInt64? = nil,
        startedExpanded: Bool = false,
        isEditingDraft: Bool? = nil,
        draftRevisionAtEditStart: UInt64? = nil
    ) {
        self.phase = phase
        self.taskID = taskID
        self.source = source
        self.text = text
        self.language = language
        self.elapsedMilliseconds = elapsedMilliseconds
        self.totalMilliseconds = totalMilliseconds
        self.spokenWordRange = spokenWordRange
        self.draftRevisionAtStart = draftRevisionAtStart
        self.draftTextAtStart = draftTextAtStart
        self.speedPercent = speedPercent
        self.voice = voice
        self.maxDurationMilliseconds = maxDurationMilliseconds
        self.startedExpanded = startedExpanded
        self.isEditingDraft = isEditingDraft ?? (source == .selection)
        self.draftRevisionAtEditStart = draftRevisionAtEditStart
    }

    public static func == (lhs: ReadingState, rhs: ReadingState) -> Bool {
        lhs.phase == rhs.phase
            && lhs.taskID == rhs.taskID
            && lhs.source == rhs.source
            && lhs.text == rhs.text
            && lhs.language == rhs.language
            && lhs.elapsedMilliseconds == rhs.elapsedMilliseconds
            && lhs.totalMilliseconds == rhs.totalMilliseconds
            && lhs.spokenWordRange == rhs.spokenWordRange
            && lhs.draftRevisionAtStart == rhs.draftRevisionAtStart
            && lhs.draftTextAtStart == rhs.draftTextAtStart
            && lhs.speedPercent == rhs.speedPercent
            && lhs.voice == rhs.voice
            && lhs.maxDurationMilliseconds == rhs.maxDurationMilliseconds
            && lhs.startedExpanded == rhs.startedExpanded
    }
}

public struct DictationState: Equatable, Sendable {
    public var phase: DictationPhase
    public let taskID: SpeechTaskID
    public var destination: DictationDestination
    public var staysInDraft: Bool
    public var hadInlineEdit: Bool
    public var previewText: String
    public var pendingText: String
    public var lockedPrefixLength: Int?
    public var elapsedMilliseconds: UInt64
    public var startedExpanded: Bool
    public var attemptCount: Int
    internal var hasKeptRecording: Bool = false
    internal var draftBeforeDelivery: DraftBeforeDelivery?

    public init(
        phase: DictationPhase = .recording,
        taskID: SpeechTaskID,
        destination: DictationDestination = .none,
        staysInDraft: Bool = false,
        hadInlineEdit: Bool = false,
        previewText: String = "",
        pendingText: String = "",
        lockedPrefixLength: Int? = nil,
        elapsedMilliseconds: UInt64 = 0,
        startedExpanded: Bool = false,
        attemptCount: Int = 1
    ) {
        self.phase = phase
        self.taskID = taskID
        self.destination = destination
        self.staysInDraft = staysInDraft
        self.hadInlineEdit = hadInlineEdit
        self.previewText = previewText
        self.pendingText = pendingText
        self.lockedPrefixLength = lockedPrefixLength
        self.elapsedMilliseconds = elapsedMilliseconds
        self.startedExpanded = startedExpanded
        self.attemptCount = attemptCount
    }
}

public enum Activity: Equatable, Sendable {
    case none
    case dictation(DictationState)
    case reading(ReadingState)
}

public struct Invocation: Equatable, Sendable {
    public let id: InvocationID
    public var selection: Selection?
    public var destination: DictationDestination?

    public init(
        id: InvocationID,
        selection: Selection? = nil,
        destination: DictationDestination? = nil
    ) {
        self.id = id
        self.selection = selection
        self.destination = destination
    }
}

internal struct DraftEditOp: Equatable, Sendable {
    var location: Int
    var removed: String
    var inserted: String
    var removedUTF16: Int
    var insertedUTF16: Int

    init(location: Int, removed: String, inserted: String) {
        self.location = location
        self.removed = removed
        self.inserted = inserted
        self.removedUTF16 = removed.utf16.count
        self.insertedUTF16 = inserted.utf16.count
    }

    var inverse: DraftEditOp {
        DraftEditOp(location: location, removed: inserted, inserted: removed)
    }

    var utf16Cost: Int {
        removedUTF16 + insertedUTF16
    }

    var lengthDelta: Int {
        insertedUTF16 - removedUTF16
    }

    func movedPlace(_ place: Int) -> Int {
        if place < location { return place }
        if place >= location + removedUTF16 { return place + lengthDelta }
        return location + insertedUTF16
    }
}

internal struct DraftUndoStep: Equatable, Sendable {
    enum CursorRule: Equatable, Sendable {
        case restored
        case atTheEdit
        case onItsText
    }

    var ops: [DraftEditOp]
    var utf16Cost: Int
    var beforeCursor: Int?
    var beforeSelection: TextRange?
    var afterCursor: Int?
    var afterSelection: TextRange?
    var cursorRule: CursorRule

    init(
        ops: [DraftEditOp],
        beforeCursor: Int? = nil,
        beforeSelection: TextRange? = nil,
        afterCursor: Int? = nil,
        afterSelection: TextRange? = nil,
        cursorRule: CursorRule = .restored
    ) {
        self.cursorRule = cursorRule
        self.ops = ops
        self.utf16Cost = ops.reduce(0) { $0 + $1.utf16Cost }
        self.beforeCursor = beforeCursor
        self.beforeSelection = beforeSelection
        self.afterCursor = afterCursor
        self.afterSelection = afterSelection
    }
}

internal struct DictatedSpan: Equatable, Sendable {
    var location: Int
    var text: String
    var utf16Length: Int

    init(location: Int, text: String) {
        self.location = location
        self.text = text
        self.utf16Length = text.utf16.count
    }

    var end: Int {
        location + utf16Length
    }
}

internal struct DraftBeforeDelivery: Equatable, Sendable {
    var draft: String
    var draftUTF16Length: Int
    var cursor: Int?
    var selection: TextRange?
    var place: Int?
    var session: DictationUndoSession
    var undoStack: [DraftUndoStep]
    var undoStackUTF16Count: Int
    var revisionAfterwards: UInt64
}

internal struct DictationSessionEntry: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case user
        case dictation
    }

    var kind: Kind
    var op: DraftEditOp
    var placeBefore: Int?
    var spansBefore: [DictatedSpan] = []
    var wordsBefore: TextRange?
    var isInsideWords: Bool = false
    var undone: Bool = false
}

internal struct DictationUndoSession: Equatable, Sendable {
    var entries: [DictationSessionEntry] = []
    var redoIndices: [Int] = []
    var spans: [DictatedSpan] = []
    var words: TextRange?
    var utf16Cost: Int = 0
}

public struct InteractionState: Equatable, Sendable {
    public internal(set) var activity: Activity = .none
    public internal(set) var isExpanded: Bool = false
    public internal(set) var isVisible: Bool = false
    public internal(set) var draft: String = ""
    public internal(set) var cursor: Int?
    public internal(set) var selection: TextRange?
    public internal(set) var draftRevision: UInt64 = 0
    public internal(set) var invocation: Invocation?
    public internal(set) var hiddenSinceMilliseconds: UInt64?
    public internal(set) var idleMilliseconds: UInt64 = 300_000
    public internal(set) var keepLoaded: Bool = false
    public internal(set) var message: String = ""
    public internal(set) var destination: DictationDestination = .none
    public internal(set) var draftResumePoint: ReadingResumePoint?
    internal var undoStack: [DraftUndoStep] = []
    internal var redoStack: [DraftUndoStep] = []
    internal var undoStackUTF16Count: Int = 0
    internal var redoStackUTF16Count: Int = 0
    internal var dictationSession: DictationUndoSession?
    internal var lastEditWasTyping: Bool = false
    internal var lastEditWasDictation: Bool = false
    internal var draftUTF16Length: Int = 0
    internal var nextTaskNumber: UInt64 = 0
    internal var nextInvocationNumber: UInt64 = 0

    public init() {}

    public var capsuleState: CapsuleState {
        switch activity {
        case .none:
            return isExpanded ? .expandedText : .idle
        case .dictation:
            return isExpanded ? .expandedDictation : .compactDictation
        case .reading:
            return isExpanded ? .expandedText : .compactPlayback
        }
    }

    public var phase: CapsulePhase {
        switch activity {
        case .none:
            return .idle
        case .reading(let reading):
            switch reading.phase {
            case .loading: return .loading
            case .playing: return .playing
            case .paused: return .paused
            }
        case .dictation(let dictation):
            switch dictation.phase {
            case .recording: return .recording
            case .paused: return .paused
            case .finishing: return .finishing
            case .delivering: return .delivering
            case .failed: return .failed
            }
        }
    }

    public var expandedTextMode: ExpandedTextMode? {
        guard capsuleState == .expandedText else { return nil }
        switch activity {
        case .none:
            return .draft
        case .reading(let reading):
            return reading.isEditingDraft ? .draft : .followAlong
        case .dictation:
            return nil
        }
    }

    public var reading: ReadingState? {
        if case .reading(let value) = activity { return value }
        return nil
    }

    public var dictation: DictationState? {
        if case .dictation(let value) = activity { return value }
        return nil
    }

    public var activeTaskID: SpeechTaskID? {
        switch activity {
        case .none: return nil
        case .reading(let reading): return reading.taskID
        case .dictation(let dictation): return dictation.taskID
        }
    }

    public var snapshot: String? {
        reading?.text
    }

    public var canUndoDraft: Bool {
        if let session = dictationSession {
            return session.entries.contains { $0.kind == .user && !$0.undone }
        }
        return !undoStack.isEmpty
    }

    public var canRedoDraft: Bool {
        if let session = dictationSession {
            return !session.redoIndices.isEmpty
        }
        return !redoStack.isEmpty
    }

    public var isConsistent: Bool {
        let draftLength = draft.utf16.count
        if let selection, !Self.rangeInBounds(selection, count: draftLength) { return false }
        if let cursor, !Self.isValidBoundary(cursor, in: draft) { return false }
        if let locked = dictation?.lockedPrefixLength, !(0...draftLength).contains(locked) { return false }
        return true
    }

    func differsForObservers(from other: InteractionState) -> Bool {
        if self != other { return true }
        guard let lhs = reading, let rhs = other.reading else { return false }
        return lhs.isEditingDraft != rhs.isEditingDraft
            || lhs.draftRevisionAtEditStart != rhs.draftRevisionAtEditStart
    }

    public var viewState: CapsuleViewState {
        let shownText: String
        if let reading, capsuleState == .expandedText, expandedTextMode == .followAlong {
            shownText = reading.text
        } else {
            shownText = draft
        }
        let elapsed: UInt64
        if let reading {
            elapsed = reading.elapsedMilliseconds
        } else if let dictation {
            elapsed = dictation.elapsedMilliseconds
        } else {
            elapsed = 0
        }
        let previewLocation: Int?
        if let dictation {
            let raw = dictation.lockedPrefixLength ?? draftUTF16Length
            previewLocation = min(max(0, raw), draftUTF16Length)
        } else {
            previewLocation = nil
        }
        return CapsuleViewState(
            state: capsuleState,
            phase: phase,
            expandedTextMode: expandedTextMode,
            isVisible: isVisible,
            elapsedMilliseconds: elapsed,
            totalMilliseconds: reading?.totalMilliseconds ?? 0,
            text: shownText,
            spokenWordRange: reading?.spokenWordRange,
            cursor: cursor,
            selection: selection,
            message: message,
            enabledControls: enabledControls,
            canUndo: canUndoDraft,
            canRedo: canRedoDraft,
            destinationLabel: destination.label.isEmpty ? nil : destination.label,
            previewText: dictation?.previewText ?? "",
            previewLocation: previewLocation,
            readingSource: reading?.source
        )
    }

    private var enabledControls: Set<CapsuleControl> {
        switch activity {
        case .none:
            if isExpanded {
                var controls: Set<CapsuleControl> = [.expandCollapse, .textEditor]
                if !draft.isEmpty {
                    controls.formUnion([.copy, .clear, .playPause])
                }
                return controls
            }
            var controls: Set<CapsuleControl> = [.microphone, .paste, .speaker]
            if !draft.isEmpty {
                controls.formUnion([.copy, .clear])
            }
            return controls
        case .reading(let reading):
            var controls: Set<CapsuleControl> = [.expandCollapse, .stop]
            if reading.phase == .playing || reading.phase == .paused {
                controls.insert(.playPause)
            }
            if reading.totalMilliseconds > 0, reading.phase == .playing || reading.phase == .paused {
                controls.insert(.seek)
            }
            if isExpanded, expandedTextMode == .draft {
                controls.insert(.textEditor)
            }
            if !draft.isEmpty {
                controls.formUnion([.copy, .clear])
            }
            return controls
        case .dictation(let dictation):
            var controls: Set<CapsuleControl> = []
            switch dictation.phase {
            case .recording, .paused:
                controls.formUnion([.playPause, .stop, .cancel, .expandCollapse])
                if isExpanded { controls.insert(.textEditor) }
            case .finishing:
                controls.formUnion([.stop, .expandCollapse])
                if isExpanded { controls.insert(.textEditor) }
            case .delivering:
                controls.formUnion([.stop, .expandCollapse])
            case .failed:
                controls.formUnion([.expandCollapse, .discard])
                if isExpanded { controls.insert(.textEditor) }
                if dictation.attemptCount >= 2 || dictation.hasKeptRecording { controls.insert(.retry) }
            }
            if !draft.isEmpty {
                controls.insert(.copy)
            }
            return controls
        }
    }

    private static func rangeInBounds(_ range: TextRange, count: Int) -> Bool {
        guard range.location >= 0, range.length >= 0, range.location <= count else { return false }
        return range.length <= count - range.location
    }

    private static func isValidBoundary(_ offset: Int, in text: String) -> Bool {
        TextEditing.clampedOffset(offset, in: text) == offset
    }
}
