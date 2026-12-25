import Foundation

private let maxUndoUTF16 = 4_000_000
private let maxUndoEntries = 200

public func reduce(
    _ state: InteractionState,
    _ event: InteractionEvent
) -> (state: InteractionState, effects: [InteractionEffect]) {
    var next = state
    var effects: [InteractionEffect] = []

    switch event {
    case .show:
        next.isVisible = true
        next.hiddenSinceMilliseconds = nil
        if next.activity == .none {
            next.nextInvocationNumber &+= 1
            let id = InvocationID(rawValue: next.nextInvocationNumber)
            next.invocation = Invocation(id: id)
            effects = [.captureInvocation(id)]
        }

    case .hide(let now):
        if case .dictation(let dictation) = next.activity {
            guard dictation.phase == .failed else { break }
        } else {
            guard next.activity == .none else { break }
        }
        next.isVisible = false
        next.hiddenSinceMilliseconds = now
        next.isExpanded = false
        next.invocation = nil
        next.message = ""

    case .tick(let now):
        guard !next.isVisible,
              next.activity == .none,
              !next.keepLoaded,
              let hiddenSince = next.hiddenSinceMilliseconds,
              now >= hiddenSince,
              now - hiddenSince >= next.idleMilliseconds else { break }
        clearDraftForUnload(&next)
        next.hiddenSinceMilliseconds = nil
        next.message = ""
        next.destination = .none
        next.invocation = nil
        effects = [.unloadSpeechWorkers(reading: true, dictation: true)]

    case .setPolicy(let idleMilliseconds, let keepLoaded, let now):
        if next.keepLoaded && !keepLoaded && !next.isVisible {
            next.hiddenSinceMilliseconds = now
        }
        next.idleMilliseconds = idleMilliseconds
        next.keepLoaded = keepLoaded

    case .setMessage(let message):
        next.message = message ?? ""

    case .invocationCaptured(let invocationID, let selection, let destination):
        guard var invocation = next.invocation, invocation.id == invocationID else { break }
        invocation.selection = selection
        invocation.destination = destination
        next.invocation = invocation

    case .expand:
        next.isExpanded = true
        migratePendingDictation(&next)

    case .collapse:
        next.isExpanded = false

    case .toggleExpansion:
        next.isExpanded.toggle()
        if next.isExpanded {
            migratePendingDictation(&next)
        }

    case .showDraft:
        guard var reading = next.reading else { break }
        reading.isEditingDraft = true
        reading.draftRevisionAtEditStart = next.draftRevision
        next.activity = .reading(reading)

    case .showFollowAlong:
        guard var reading = next.reading else { break }
        reading.isEditingDraft = false
        next.activity = .reading(reading)

    case .clickFollowAlongText:
        guard var reading = next.reading, reading.source == .draft, !reading.isEditingDraft else { break }
        reading.isEditingDraft = true
        reading.draftRevisionAtEditStart = next.draftRevision
        if reading.phase == .playing {
            reading.phase = .paused
            effects = [.pauseReading(taskID: reading.taskID)]
        }
        next.activity = .reading(reading)

    case .changeDraft(let text, let range):
        let count = text.utf16.count
        let selection = TextEditing.clampedRange(range, in: text, utf16Count: count)
        let cursor = selection.length == 0 ? selection.location : selection.location + selection.length
        if text != next.draft {
            let op = draftEditOp(in: next, to: text, cursor: cursor)
            recordEditOp(
                &next,
                op: op,
                coalescing: true,
                beforeCursor: next.cursor,
                beforeSelection: next.selection,
                afterCursor: cursor,
                afterSelection: selection
            )
            next.draft = text
            next.draftUTF16Length = count
            next.draftRevision &+= 1
            moveDictationPlace(&next, by: op)
        } else {
            next.lastEditWasTyping = false
        }
        next.selection = TextEditing.clampedRange(selection, in: next.draft, utf16Count: next.draftUTF16Length)
        next.cursor = TextEditing.clampedOffset(cursor, in: next.draft, utf16Count: next.draftUTF16Length)

    case .selectDraft(let range):
        let selection = TextEditing.clampedRange(range, in: next.draft, utf16Count: next.draftUTF16Length)
        next.selection = selection
        next.cursor = selection.length == 0 ? selection.location : selection.location + selection.length
        next.lastEditWasTyping = false

    case .pasteDraft(let text):
        let count = text.utf16.count
        if text != next.draft {
            let op = DraftEditOp(location: 0, removed: next.draft, inserted: text)
            recordEditOp(
                &next,
                op: op,
                coalescing: false,
                beforeCursor: next.cursor,
                beforeSelection: next.selection,
                afterCursor: count,
                afterSelection: TextRange(location: count, length: 0)
            )
            next.draft = text
            next.draftUTF16Length = count
            next.draftRevision &+= 1
            moveDictationPlace(&next, by: op)
        }
        next.cursor = count
        next.selection = TextRange(location: count, length: 0)
        if next.activity == .none {
            next.isExpanded = true
        }

    case .pasteAtCursor(let text):
        let baseSelection = next.selection ?? next.cursor.map { TextRange(location: $0, length: 0) }
        let normalized = baseSelection.map {
            TextEditing.clampedRange($0, in: next.draft, utf16Count: next.draftUTF16Length)
        } ?? TextRange(location: next.draftUTF16Length, length: 0)
        let ns = next.draft as NSString
        let removed = ns.substring(with: NSRange(location: normalized.location, length: normalized.length))
        let newText = ns.replacingCharacters(in: NSRange(location: normalized.location, length: normalized.length), with: text)
        let newCursor = normalized.location + text.utf16.count
        let newSelection = TextRange(location: newCursor, length: 0)
        if newText != next.draft {
            let op = DraftEditOp(location: normalized.location, removed: removed, inserted: text)
            recordEditOp(
                &next,
                op: op,
                coalescing: false,
                beforeCursor: next.cursor,
                beforeSelection: next.selection,
                afterCursor: newCursor,
                afterSelection: newSelection
            )
            next.draft = newText
            next.draftUTF16Length = newText.utf16.count
            next.draftRevision &+= 1
            moveDictationPlace(&next, by: op)
        }
        let safeCursor = TextEditing.clampedOffset(newCursor, in: next.draft, utf16Count: next.draftUTF16Length)
        next.cursor = safeCursor
        next.selection = TextRange(location: safeCursor, length: 0)

    case .clearDraft:
        if !next.draft.isEmpty {
            let op = DraftEditOp(location: 0, removed: next.draft, inserted: "")
            recordEditOp(
                &next,
                op: op,
                coalescing: false,
                beforeCursor: next.cursor,
                beforeSelection: next.selection,
                afterCursor: 0,
                afterSelection: TextRange(location: 0, length: 0)
            )
            next.draft = ""
            next.draftUTF16Length = 0
            next.draftRevision &+= 1
            moveDictationPlace(&next, by: op)
        }
        next.cursor = 0
        next.selection = TextRange(location: 0, length: 0)

    case .undoDraft:
        if next.dictationSession != nil {
            undoDuringDictation(&next)
        } else {
            undoOutsideDictation(&next)
        }

    case .redoDraft:
        if next.dictationSession != nil {
            redoDuringDictation(&next)
        } else {
            redoOutsideDictation(&next)
        }

    case .copyDraft:
        effects = [.copyToPasteboard(text: next.draft)]

    case .startDictation(let expanded, let destination, let staysInDraft):
        guard next.activity == .none else { break }
        let taskID = allocateTaskID(&next)
        let staysInDraft = staysInDraft ?? expanded
        let lock = next.cursor.map { min(max(0, $0), next.draftUTF16Length) }
        if let lock {
            next.cursor = lock
            next.selection = TextRange(location: lock, length: 0)
        }
        next.isExpanded = expanded
        next.destination = destination
        next.message = ""
        next.lastEditWasTyping = false
        next.lastEditWasDictation = false
        next.dictationSession = DictationUndoSession()
        next.activity = .dictation(DictationState(
            phase: .recording,
            taskID: taskID,
            destination: destination,
            staysInDraft: staysInDraft,
            previewText: "",
            pendingText: "",
            lockedPrefixLength: lock,
            elapsedMilliseconds: 0,
            startedExpanded: expanded,
            attemptCount: 1
        ))
        effects = [.startDictation(DictationStart(
            taskID: taskID,
            expanded: expanded,
            destination: destination,
            staysInDraft: staysInDraft
        ))]

    case .destinationResolved(let taskID, let destination):
        guard case .dictation(var dictation) = next.activity, dictation.taskID == taskID else { break }
        dictation.destination = destination
        next.destination = destination
        next.activity = .dictation(dictation)

    case .dictationElapsed(let taskID, let milliseconds):
        guard case .dictation(var dictation) = next.activity,
              dictation.taskID == taskID,
              dictation.phase == .recording || dictation.phase == .paused else { break }
        dictation.elapsedMilliseconds = milliseconds
        next.activity = .dictation(dictation)

    case .toggleDictationPause:
        guard case .dictation(var dictation) = next.activity else { break }
        switch dictation.phase {
        case .recording:
            dictation.phase = .paused
            next.activity = .dictation(dictation)
            effects = [.pauseDictation(taskID: dictation.taskID)]
        case .paused:
            dictation.phase = .recording
            next.activity = .dictation(dictation)
            effects = [.resumeDictation(taskID: dictation.taskID)]
        default:
            break
        }

    case .finishDictation:
        guard case .dictation(var dictation) = next.activity,
              dictation.phase == .recording || dictation.phase == .paused else { break }
        dictation.phase = .finishing
        next.activity = .dictation(dictation)
        effects = [.finishDictation(taskID: dictation.taskID)]

    case .cancelDictation:
        guard case .dictation(let dictation) = next.activity,
              dictation.phase == .recording || dictation.phase == .paused else { break }
        effects = [.cancelDictation(taskID: dictation.taskID)]
        next.activity = .none
        next.destination = .none
        next.message = ""
        finalizeDictationSession(&next)

    case .retryDictation(let taskID):
        guard case .dictation(var dictation) = next.activity,
              dictation.taskID == taskID,
              dictation.phase == .failed,
              dictation.attemptCount >= 2 || dictation.hasKeptRecording else { break }
        dictation.phase = .finishing
        dictation.attemptCount &+= 1
        next.activity = .dictation(dictation)
        next.message = ""
        effects = [.retryDictation(taskID: taskID)]

    case .discardDictation(let taskID):
        guard case .dictation(let dictation) = next.activity,
              dictation.taskID == taskID,
              dictation.phase == .failed else { break }
        next.activity = .none
        next.destination = .none
        next.message = ""
        finalizeDictationSession(&next)
        effects = [.discardDictation(taskID: taskID)]

    case .dictationPreview(let taskID, let text):
        guard case .dictation(var dictation) = next.activity,
              dictation.taskID == taskID,
              dictation.phase == .recording || dictation.phase == .paused else { break }
        dictation.previewText = text
        next.activity = .dictation(dictation)

    case .dictationSegment(let taskID, let text):
        guard case .dictation(var dictation) = next.activity,
              dictation.taskID == taskID,
              dictation.phase == .recording || dictation.phase == .paused else { break }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { break }
        if next.isExpanded {
            dictation.previewText = ""
            next.activity = .dictation(dictation)
            insertDictationIntoTarget(&next, text: trimmed, useLockedPrefix: true)
        } else {
            dictation.pendingText = TextEditing.joinDictation(dictation.pendingText, trimmed)
            dictation.previewText = ""
            next.activity = .dictation(dictation)
        }

    case .dictationFinished(let taskID, let remainingText):
        guard case .dictation(let dictation) = next.activity,
              dictation.taskID == taskID,
              dictation.phase == .finishing else { break }
        var combined = TextEditing.joinDictation(dictation.pendingText, remainingText)
        if !dictation.staysInDraft, dictation.destination.isVerified {
            if next.dictationSession?.words != nil {
                var merged = dictation
                merged.pendingText = ""
                next.activity = .dictation(merged)
                insertDictationIntoTarget(&next, text: combined, useLockedPrefix: true)
                combined = takeWordsOutOfDraft(&next)
            }
            if !combined.isEmpty, var delivering = next.dictation {
                delivering.phase = .delivering
                delivering.pendingText = combined
                delivering.previewText = ""
                next.activity = .dictation(delivering)
                effects = [.deliverDictation(taskID: taskID, text: combined)]
                break
            }
        } else {
            insertDictationIntoTarget(&next, text: combined, useLockedPrefix: true)
            if dictation.staysInDraft || next.dictationSession?.words != nil {
                next.isExpanded = true
            }
        }
        next.activity = .none
        next.destination = .none
        next.message = ""
        finalizeDictationSession(&next)

    case .dictationFailed(let taskID, let message, let recordingKept):
        guard case .dictation(var dictation) = next.activity,
              dictation.taskID == taskID,
              dictation.phase != .delivering else { break }
        if dictation.phase == .finishing, recordingKept, dictation.attemptCount < 2 {
            dictation.attemptCount = 2
            dictation.phase = .finishing
            dictation.hasKeptRecording = true
            next.activity = .dictation(dictation)
            effects = [.retryDictation(taskID: taskID)]
        } else if recordingKept {
            dictation.phase = .failed
            dictation.hasKeptRecording = true
            next.activity = .dictation(dictation)
            next.message = message
        } else {
            dictation.hasKeptRecording = false
            next.activity = .dictation(dictation)
            finishDictationWithoutRecording(&next, dictation: dictation, message: message)
        }

    case .deliveryCompleted(let taskID, let outcome):
        guard case .dictation(let dictation) = next.activity,
              dictation.taskID == taskID,
              dictation.phase == .delivering else { break }
        switch outcome {
        case .confirmed, .alreadyPresent:
            next.activity = .none
            next.destination = .none
            next.message = ""
            finalizeDictationSession(&next)
        case .unavailable, .uncertain, .failed:
            next.isExpanded = true
            if !putWordsBackIntoDraft(&next) {
                insertDictationIntoTarget(&next, text: dictation.pendingText, useLockedPrefix: true)
            }
            next.activity = .none
            next.destination = .none
            if case .failed(let message) = outcome {
                next.message = message
            } else {
                next.message = ""
            }
            finalizeDictationSession(&next)
        }

    case .startReading(let request):
        guard next.activity == .none,
              !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { break }
        let taskID = allocateTaskID(&next)
        let requestCount = request.text.utf16.count
        let initialWordRange = request.resumeFromUTF16.map {
            TextRange(location: TextEditing.clampedOffset($0, in: request.text, utf16Count: requestCount), length: 0)
        }
        let reading = ReadingState(
            phase: .loading,
            taskID: taskID,
            source: request.source,
            text: request.text,
            language: request.language,
            elapsedMilliseconds: request.resumeElapsedMilliseconds,
            totalMilliseconds: 0,
            spokenWordRange: initialWordRange,
            draftRevisionAtStart: next.draftRevision,
            draftTextAtStart: request.source == .draft ? next.draft : "",
            speedPercent: request.speedPercent,
            voice: request.voice,
            maxDurationMilliseconds: request.maxDurationMilliseconds,
            startedExpanded: next.isExpanded,
            isEditingDraft: request.source == .selection,
            draftRevisionAtEditStart: nil
        )
        next.destination = .none
        next.message = ""
        next.draftResumePoint = nil
        next.activity = .reading(reading)
        effects = [.startReading(ReadingStart(taskID: taskID, request: request))]

    case .readingPlaying(let taskID):
        guard case .reading(var reading) = next.activity,
              reading.taskID == taskID,
              reading.phase == .loading else { break }
        reading.phase = .playing
        next.activity = .reading(reading)

    case .readingProgress(let taskID, let progress):
        guard case .reading(var reading) = next.activity, reading.taskID == taskID else { break }
        reading.elapsedMilliseconds = progress.elapsedMilliseconds
        reading.totalMilliseconds = progress.totalMilliseconds
        if let range = progress.spokenWordRange {
            reading.spokenWordRange = range
        }
        next.activity = .reading(reading)

    case .readingFinished(let taskID):
        guard case .reading(let reading) = next.activity, reading.taskID == taskID else { break }
        next.activity = .none
        next.destination = .none
        next.message = ""
        next.draftResumePoint = nil

    case .readingFailed(let taskID, let message):
        guard case .reading(let reading) = next.activity, reading.taskID == taskID else { break }
        next.activity = .none
        next.destination = .none
        next.message = message
        next.draftResumePoint = nil

    case .togglePlayback:
        guard case .reading(var reading) = next.activity else { break }
        switch reading.phase {
        case .playing:
            reading.phase = .paused
            next.activity = .reading(reading)
            effects = [.pauseReading(taskID: reading.taskID)]
        case .paused:
            if reading.source == .draft {
                if next.draft != reading.draftTextAtStart {
                    let oldTask = reading.taskID
                    next.activity = .none
                    next.destination = .none
                    if next.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        next.draftResumePoint = nil
                        next.message = "Select text or type a draft."
                        effects = [.stopReading(taskID: oldTask)]
                    } else {
                        let anchor = ReadingResumeMapper.anchorUTF16(
                            in: reading.text,
                            spokenWordRange: reading.spokenWordRange,
                            elapsedMilliseconds: reading.elapsedMilliseconds,
                            totalMilliseconds: reading.totalMilliseconds
                        )
                        let mapped = ReadingResumeMapper.map(
                            oldText: reading.text,
                            newText: next.draft,
                            anchorUTF16: anchor
                        )
                        guard let mapped else {
                            next.draftResumePoint = nil
                            next.message = ""
                            effects = [.stopReading(taskID: oldTask)]
                            break
                        }
                        next.draftResumePoint = ReadingResumePoint(
                            utf16Offset: mapped,
                            elapsedMilliseconds: reading.elapsedMilliseconds
                        )
                        next.message = ""
                        effects = [.stopReading(taskID: oldTask), .requestDraftReading]
                    }
                    break
                }
                next.draftResumePoint = nil
                reading.phase = .playing
                reading.isEditingDraft = false
                reading.draftRevisionAtEditStart = nil
                next.activity = .reading(reading)
                effects = [.resumeReading(taskID: reading.taskID)]
            } else {
                reading.phase = .playing
                next.activity = .reading(reading)
                effects = [.resumeReading(taskID: reading.taskID)]
            }
        case .loading:
            break
        }

    case .seek(let milliseconds):
        guard case .reading(var reading) = next.activity else { break }
        reading.elapsedMilliseconds = milliseconds
        reading.spokenWordRange = nil
        next.activity = .reading(reading)
        effects = [.seekReading(taskID: reading.taskID, toMilliseconds: milliseconds)]

    case .setReadingSpeed(let percent):
        guard case .reading(var reading) = next.activity else { break }
        let clamped = min(max(50, percent), 200)
        reading.speedPercent = clamped
        next.activity = .reading(reading)
        effects = [.setReadingSpeed(taskID: reading.taskID, percent: clamped)]

    case .stopReading:
        guard case .reading(let reading) = next.activity else { break }
        next.activity = .none
        next.destination = .none
        next.draftResumePoint = nil
        effects = [.stopReading(taskID: reading.taskID)]
    }

    return (next, effects)
}

private func allocateTaskID(_ state: inout InteractionState) -> SpeechTaskID {
    state.nextTaskNumber &+= 1
    return SpeechTaskID(rawValue: state.nextTaskNumber)
}

private func recordEditOp(
    _ state: inout InteractionState,
    op: DraftEditOp,
    coalescing: Bool,
    beforeCursor: Int?,
    beforeSelection: TextRange?,
    afterCursor: Int?,
    afterSelection: TextRange?
) {
    if var session = state.dictationSession {
        let place = state.dictation?.lockedPrefixLength
        let edited = editedWords(session.words, spans: session.spans, op: op, place: place)
        session.entries.append(DictationSessionEntry(
            kind: .user,
            op: op,
            placeBefore: place,
            spansBefore: session.spans,
            wordsBefore: session.words,
            isInsideWords: edited.isInside
        ))
        session.words = edited.words
        applyOpToSpans(&session.spans, op: op)
        session.utf16Cost += op.utf16Cost
        session.redoIndices.removeAll()
        trimDictationSession(&session)
        state.dictationSession = session
        state.redoStack.removeAll()
        state.redoStackUTF16Count = 0
        state.lastEditWasTyping = false
        state.lastEditWasDictation = false
        return
    }
    if coalescing && state.lastEditWasTyping, var last = state.undoStack.popLast() {
        state.undoStackUTF16Count -= last.utf16Cost
        if let prevOp = last.ops.last,
           prevOp.removedUTF16 == 0,
           op.removedUTF16 == 0,
           op.location == prevOp.location + prevOp.insertedUTF16 {
            last.ops[last.ops.count - 1] = DraftEditOp(
                location: prevOp.location,
                removed: prevOp.removed,
                inserted: prevOp.inserted + op.inserted
            )
        } else {
            last.ops.append(op)
        }
        last.utf16Cost += op.utf16Cost
        last.afterCursor = afterCursor
        last.afterSelection = afterSelection
        state.undoStack.append(last)
        state.undoStackUTF16Count += last.utf16Cost
        trimUndo(&state)
        state.redoStack.removeAll()
        state.redoStackUTF16Count = 0
        state.lastEditWasTyping = true
        state.lastEditWasDictation = false
        return
    }
    let step = DraftUndoStep(
        ops: [op],
        beforeCursor: beforeCursor,
        beforeSelection: beforeSelection,
        afterCursor: afterCursor,
        afterSelection: afterSelection
    )
    pushUndoStep(&state, step)
    state.redoStack.removeAll()
    state.redoStackUTF16Count = 0
    state.lastEditWasTyping = coalescing
    state.lastEditWasDictation = false
}

private func pushUndoStep(_ state: inout InteractionState, _ step: DraftUndoStep) {
    state.undoStack.append(step)
    state.undoStackUTF16Count += step.utf16Cost
    trimUndo(&state)
}

private func trimUndo(_ state: inout InteractionState) {
    while !state.undoStack.isEmpty && (state.undoStackUTF16Count > maxUndoUTF16 || state.undoStack.count > maxUndoEntries) {
        let removed = state.undoStack.removeFirst()
        state.undoStackUTF16Count -= removed.utf16Cost
    }
}

private func trimRedo(_ state: inout InteractionState) {
    while !state.redoStack.isEmpty && (state.redoStackUTF16Count > maxUndoUTF16 || state.redoStack.count > maxUndoEntries) {
        let removed = state.redoStack.removeFirst()
        state.redoStackUTF16Count -= removed.utf16Cost
    }
}

private func trimDictationSession(_ session: inout DictationUndoSession) {
    var userCount = session.entries.reduce(0) { $0 + ($1.kind == .user ? 1 : 0) }
    while userCount > maxUndoEntries || session.utf16Cost > maxUndoUTF16 {
        guard let dropIndex = session.entries.firstIndex(where: { $0.kind == .user }) else { break }
        let dropped = session.entries.remove(at: dropIndex)
        session.utf16Cost -= dropped.op.utf16Cost
        userCount -= 1
        session.redoIndices = session.redoIndices.compactMap { index in
            if index == dropIndex { return nil }
            return index > dropIndex ? index - 1 : index
        }
    }
}

private func undoOutsideDictation(_ state: inout InteractionState) {
    guard var step = state.undoStack.popLast() else { return }
    state.undoStackUTF16Count -= step.utf16Cost
    let ops = step.ops.reversed().map(\.inverse)
    let (restoreCursor, restoreSelection) = cursorAfter(ops, of: step, cursor: step.beforeCursor, selection: step.beforeSelection, in: state)
    step.afterCursor = state.cursor
    step.afterSelection = state.selection
    state.redoStack.append(step)
    state.redoStackUTF16Count += step.utf16Cost
    trimRedo(&state)
    var text = state.draft
    var count = state.draftUTF16Length
    for op in ops {
        text = TextEditing.replacingUTF16(in: text, location: op.location, length: op.removedUTF16, with: op.inserted, utf16Count: count)
        count = text.utf16.count
    }
    state.draft = text
    state.draftUTF16Length = count
    state.draftRevision &+= 1
    keepDictationPlace(&state, by: ops)
    let restoredSelection = restoreSelection.map { TextEditing.clampedRange($0, in: text, utf16Count: count) }
    let restoredCursor = restoreCursor.map { TextEditing.clampedOffset($0, in: text, utf16Count: count) }
    state.selection = restoredSelection
    state.cursor = restoredCursor
    state.lastEditWasTyping = false
    state.lastEditWasDictation = false
}

private func redoOutsideDictation(_ state: inout InteractionState) {
    guard var step = state.redoStack.popLast() else { return }
    state.redoStackUTF16Count -= step.utf16Cost
    let (restoreCursor, restoreSelection) = cursorAfter(step.ops, of: step, cursor: step.afterCursor, selection: step.afterSelection, in: state)
    step.beforeCursor = state.cursor
    step.beforeSelection = state.selection
    state.undoStack.append(step)
    state.undoStackUTF16Count += step.utf16Cost
    trimUndo(&state)
    var text = state.draft
    var count = state.draftUTF16Length
    for op in step.ops {
        text = TextEditing.replacingUTF16(in: text, location: op.location, length: op.removedUTF16, with: op.inserted, utf16Count: count)
        count = text.utf16.count
    }
    state.draft = text
    state.draftUTF16Length = count
    state.draftRevision &+= 1
    keepDictationPlace(&state, by: step.ops)
    let restoredSelection = restoreSelection.map { TextEditing.clampedRange($0, in: text, utf16Count: count) }
    let restoredCursor = restoreCursor.map { TextEditing.clampedOffset($0, in: text, utf16Count: count) }
    state.selection = restoredSelection
    state.cursor = restoredCursor
    state.lastEditWasTyping = false
    state.lastEditWasDictation = false
}

private func undoDuringDictation(_ state: inout InteractionState) {
    guard var session = state.dictationSession,
          let index = session.entries.indices.last(where: {
              session.entries[$0].kind == .user && !session.entries[$0].undone
          }) else {
        return
    }
    let entry = session.entries[index]
    session.entries[index].undone = true
    session.redoIndices.append(index)
    changeBeneathLaterDictation(
        &state,
        session: session,
        index: index,
        op: entry.op.inverse,
        place: entry.placeBefore,
        spans: entry.spansBefore,
        words: entry.wordsBefore
    )
}

private func redoDuringDictation(_ state: inout InteractionState) {
    guard var session = state.dictationSession,
          let index = session.redoIndices.popLast(),
          session.entries.indices.contains(index) else {
        return
    }
    let entry = session.entries[index]
    session.entries[index].undone = false
    var spans = entry.spansBefore
    applyOpToSpans(&spans, op: entry.op)
    changeBeneathLaterDictation(
        &state,
        session: session,
        index: index,
        op: entry.op,
        place: entry.placeBefore.map(entry.op.movedPlace) ?? .max,
        spans: spans,
        words: editedWords(
            entry.wordsBefore,
            spans: entry.spansBefore,
            op: entry.op,
            place: entry.placeBefore
        ).words
    )
}

private func changeBeneathLaterDictation(
    _ state: inout InteractionState,
    session: DictationUndoSession,
    index: Int,
    op: DraftEditOp,
    place: Int?,
    spans: [DictatedSpan],
    words: TextRange?
) {
    var session = session
    let later = session.entries.indices.filter { $0 > index && session.entries[$0].kind == .dictation }
    let laterLength = later.reduce(0) { $0 + session.entries[$1].op.insertedUTF16 }
    let laterStart = later.map { session.entries[$0].op.location }.min() ?? 0
    let laterText = (state.draft as NSString).substring(with: NSRange(location: laterStart, length: laterLength))
    var text = TextEditing.replacingUTF16(in: state.draft, location: laterStart, length: laterLength, with: "")
    text = TextEditing.replacingUTF16(in: text, location: op.location, length: op.removedUTF16, with: op.inserted)
    var newPlace = place.map { TextEditing.clampedOffset($0, in: text) }
    var cursor = op.location + op.insertedUTF16
    session.spans = spans
    session.words = words
    if !later.isEmpty {
        let start = newPlace ?? text.utf16.count
        text = TextEditing.replacingUTF16(in: text, location: start, length: 0, with: laterText)
        insertDictatedSpan(&session.spans, location: start, text: laterText)
        insertWords(&session.words, location: start, text: laterText)
        if cursor > start {
            cursor += laterLength
        }
        for laterIndex in later {
            session.entries[laterIndex].op.location += start - laterStart
        }
        newPlace = state.dictation?.lockedPrefixLength.map { $0 + start - laterStart }
    }
    let count = text.utf16.count
    state.dictationSession = session
    state.draft = text
    state.draftUTF16Length = count
    state.draftRevision &+= 1
    cursor = TextEditing.clampedOffset(cursor, in: text, utf16Count: count)
    state.cursor = cursor
    state.selection = TextRange(location: cursor, length: 0)
    state.lastEditWasTyping = false
    state.lastEditWasDictation = false
    if case .dictation(var dictation) = state.activity {
        dictation.lockedPrefixLength = newPlace
        state.activity = .dictation(dictation)
    }
}

private func applyOpToSpans(_ spans: inout [DictatedSpan], op: DraftEditOp) {
    let opLoc = op.location
    let opEnd = op.location + op.removedUTF16
    let delta = op.lengthDelta
    var updated: [DictatedSpan] = []
    updated.reserveCapacity(spans.count + 1)
    for span in spans {
        if opEnd <= span.location {
            updated.append(DictatedSpan(location: span.location + delta, text: span.text))
        } else if opLoc >= span.end {
            updated.append(span)
        } else if opLoc > span.location && opEnd < span.end {
            let leftLen = opLoc - span.location
            let rightOffset = opEnd - span.location
            let ns = span.text as NSString
            let left = ns.substring(to: leftLen)
            let right = ns.substring(from: rightOffset)
            if !left.isEmpty {
                updated.append(DictatedSpan(location: span.location, text: left))
            }
            if !right.isEmpty {
                updated.append(DictatedSpan(location: opLoc + op.insertedUTF16, text: right))
            }
        } else if opLoc <= span.location && opEnd >= span.end {
            continue
        } else if opLoc <= span.location && opEnd < span.end {
            let rightOffset = opEnd - span.location
            let ns = span.text as NSString
            let right = ns.substring(from: rightOffset)
            if !right.isEmpty {
                updated.append(DictatedSpan(location: opLoc + op.insertedUTF16, text: right))
            }
        } else {
            let leftLen = opLoc - span.location
            let ns = span.text as NSString
            let left = ns.substring(to: leftLen)
            if !left.isEmpty {
                updated.append(DictatedSpan(location: span.location, text: left))
            }
        }
    }
    spans = mergeAdjacentSpans(updated)
}

private func insertDictatedSpan(_ spans: inout [DictatedSpan], location: Int, text: String) {
    guard !text.isEmpty else { return }
    let insertedLength = text.utf16.count
    var updated: [DictatedSpan] = []
    updated.reserveCapacity(spans.count + 1)
    var inserted = false
    for span in spans {
        if location <= span.location {
            if !inserted {
                updated.append(DictatedSpan(location: location, text: text))
                inserted = true
            }
            updated.append(DictatedSpan(location: span.location + insertedLength, text: span.text))
        } else if location >= span.end {
            updated.append(span)
        } else {
            let leftLen = location - span.location
            let ns = span.text as NSString
            let left = ns.substring(to: leftLen)
            let right = ns.substring(from: leftLen)
            if !left.isEmpty {
                updated.append(DictatedSpan(location: span.location, text: left))
            }
            updated.append(DictatedSpan(location: location, text: text))
            inserted = true
            if !right.isEmpty {
                updated.append(DictatedSpan(location: location + insertedLength, text: right))
            }
        }
    }
    if !inserted {
        updated.append(DictatedSpan(location: location, text: text))
    }
    spans = mergeAdjacentSpans(updated)
}

private func mergeAdjacentSpans(_ spans: [DictatedSpan]) -> [DictatedSpan] {
    guard spans.count > 1 else { return spans }
    var merged: [DictatedSpan] = []
    merged.reserveCapacity(spans.count)
    for span in spans {
        guard !span.text.isEmpty else { continue }
        if let last = merged.last, last.end == span.location {
            merged[merged.count - 1] = DictatedSpan(location: last.location, text: last.text + span.text)
        } else {
            merged.append(span)
        }
    }
    return merged
}

private func editedWords(
    _ words: TextRange?,
    spans: [DictatedSpan],
    op: DraftEditOp,
    place: Int?
) -> (words: TextRange?, isInside: Bool) {
    guard let words else { return (nil, false) }
    let opEnd = op.location + op.removedUTF16
    let reach = max(words.end, place ?? words.end)
    let isBefore = op.removedUTF16 == 0 ? op.location < words.location : opEnd <= words.location
    if isBefore {
        return (TextRange(location: words.location + op.lengthDelta, length: words.length), false)
    }
    if op.location > reach || (op.location >= words.end && op.insertedUTF16 == 0) {
        return (words, false)
    }
    if op.location < words.location || opEnd > words.end, op.location <= words.location, opEnd >= words.end {
        let ranges = dictatedRanges(spans: spans, words: words)
        if !userOpWithoutDictatedText(op, ranges: ranges).removed.isEmpty {
            return (nil, false)
        }
    }
    let start = min(words.location, op.location)
    let end = opEnd <= words.end ? words.end + op.lengthDelta : op.location + op.insertedUTF16
    return (TextRange(location: start, length: end - start), true)
}

private func insertWords(_ words: inout TextRange?, location: Int, text: String) {
    let length = text.utf16.count
    let leading = text.prefix(while: \.isWhitespace).utf16.count
    let trailing = String(text.reversed().prefix(while: \.isWhitespace)).utf16.count
    var start = location + leading
    var end = location + length - trailing
    guard end > start else { return }
    if let old = words {
        start = min(start, location <= old.location ? old.location + length : old.location)
        end = max(end, location < old.end ? old.end + length : old.end)
    }
    words = TextRange(location: start, length: end - start)
}

private func dictatedRanges(spans: [DictatedSpan], words: TextRange?) -> [TextRange] {
    var ranges = spans.map { TextRange(location: $0.location, length: $0.utf16Length) }
    if let words, words.length > 0 {
        ranges.append(words)
    }
    ranges.sort { $0.location < $1.location }
    var merged: [TextRange] = []
    for range in ranges {
        if let last = merged.last, range.location <= last.end {
            merged[merged.count - 1] = TextRange(
                location: last.location,
                length: max(last.end, range.end) - last.location
            )
        } else {
            merged.append(range)
        }
    }
    return merged
}

private func takeWordsOutOfDraft(_ state: inout InteractionState) -> String {
    guard let session = state.dictationSession, let words = session.words,
          var dictation = state.dictation else { return "" }
    let text = (state.draft as NSString)
        .substring(with: NSRange(location: words.location, length: words.length))
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return "" }
    var before = DraftBeforeDelivery(
        draft: state.draft,
        draftUTF16Length: state.draftUTF16Length,
        cursor: state.cursor,
        selection: state.selection,
        place: dictation.lockedPrefixLength,
        session: session,
        undoStack: state.undoStack,
        undoStackUTF16Count: state.undoStackUTF16Count,
        revisionAfterwards: 0
    )
    for range in dictatedRanges(spans: session.spans, words: words).reversed() {
        let removed = (state.draft as NSString)
            .substring(with: NSRange(location: range.location, length: range.length))
        let op = DraftEditOp(location: range.location, removed: removed, inserted: "")
        state.draft = TextEditing.replacingUTF16(
            in: state.draft,
            location: range.location,
            length: range.length,
            with: ""
        )
        state.draftUTF16Length = state.draft.utf16.count
        keepCursorOnItsText(&state, by: op)
        dictation.lockedPrefixLength = dictation.lockedPrefixLength.map(op.movedPlace)
    }
    state.cursor = state.cursor.map { TextEditing.clampedOffset($0, in: state.draft) }
    state.selection = state.selection.map {
        TextEditing.clampedRange($0, in: state.draft, utf16Count: state.draftUTF16Length)
    }
    state.draftRevision &+= 1
    state.dictationSession = nil
    let edits = session.entries.compactMap { entry -> DraftUndoStep? in
        guard entry.kind == .user, !entry.undone else { return nil }
        var op = userOpWithoutDictatedText(
            entry.op,
            ranges: dictatedRanges(spans: entry.spansBefore, words: entry.wordsBefore)
        )
        if entry.isInsideWords {
            op = DraftEditOp(location: op.location, removed: op.removed, inserted: "")
        }
        return op.removed == op.inserted ? nil : DraftUndoStep(ops: [op], cursorRule: .atTheEdit)
    }
    for step in edits {
        pushUndoStep(&state, step)
    }
    state.redoStack.removeAll()
    state.redoStackUTF16Count = 0
    state.lastEditWasTyping = false
    state.lastEditWasDictation = false
    before.revisionAfterwards = state.draftRevision
    dictation.draftBeforeDelivery = before
    state.activity = .dictation(dictation)
    return text
}

private func putWordsBackIntoDraft(_ state: inout InteractionState) -> Bool {
    guard var dictation = state.dictation,
          let before = dictation.draftBeforeDelivery,
          before.revisionAfterwards == state.draftRevision else { return false }
    state.draft = before.draft
    state.draftUTF16Length = before.draftUTF16Length
    state.draftRevision &+= 1
    state.cursor = before.cursor
    state.selection = before.selection
    state.undoStack = before.undoStack
    state.undoStackUTF16Count = before.undoStackUTF16Count
    state.dictationSession = before.session
    dictation.lockedPrefixLength = before.place
    dictation.draftBeforeDelivery = nil
    state.activity = .dictation(dictation)
    return true
}

private func userOpWithoutDictatedText(_ op: DraftEditOp, ranges: [TextRange]) -> DraftEditOp {
    let opLoc = op.location
    let opEnd = op.location + op.removedUTF16
    var precedingDictated = 0
    var keptParts: [String] = []
    let ns = op.removed as NSString
    var cursor = opLoc
    for span in ranges {
        if span.end <= opLoc {
            precedingDictated += span.length
            continue
        }
        if span.location >= opEnd {
            break
        }
        if span.location < opLoc {
            precedingDictated += opLoc - span.location
        }
        if span.location > cursor {
            keptParts.append(ns.substring(with: NSRange(location: cursor - opLoc, length: span.location - cursor)))
        }
        cursor = max(cursor, min(span.end, opEnd))
    }
    if cursor < opEnd {
        keptParts.append(ns.substring(with: NSRange(location: cursor - opLoc, length: opEnd - cursor)))
    }
    let baseLocation = max(0, opLoc - precedingDictated)
    let baseRemoved = keptParts.joined()
    return DraftEditOp(location: baseLocation, removed: baseRemoved, inserted: op.inserted)
}

private func finalizeDictationSession(_ state: inout InteractionState) {
    guard let session = state.dictationSession else { return }
    state.dictationSession = nil
    var userSteps: [DraftUndoStep] = []
    for entry in session.entries where entry.kind == .user && !entry.undone {
        let baseOp = userOpWithoutDictatedText(
            entry.op,
            ranges: dictatedRanges(spans: entry.spansBefore, words: nil)
        )
        if baseOp.removed != baseOp.inserted {
            userSteps.append(DraftUndoStep(ops: [baseOp], cursorRule: .atTheEdit))
        }
    }
    let dictationOps = session.spans.map {
        DraftEditOp(location: $0.location, removed: "", inserted: $0.text)
    }
    let pushedAnything = !userSteps.isEmpty || !dictationOps.isEmpty
    for step in userSteps {
        pushUndoStep(&state, step)
    }
    if !dictationOps.isEmpty {
        pushUndoStep(
            &state,
            DraftUndoStep(ops: dictationOps, cursorRule: .onItsText)
        )
    }
    if pushedAnything {
        state.redoStack.removeAll()
        state.redoStackUTF16Count = 0
    }
    state.lastEditWasTyping = false
    state.lastEditWasDictation = false
}

private func draftEditOp(in state: InteractionState, to text: String, cursor: Int) -> DraftEditOp {
    let replaced = state.selection ?? state.cursor.map { TextRange(location: $0, length: 0) }
    if state.dictationSession != nil, let replaced {
        let start = min(replaced.location, cursor)
        let old = state.draft as NSString
        let new = text as NSString
        if replaced.end <= old.length,
           old.length - replaced.end == new.length - cursor,
           TextEditing.clampedOffset(start, in: state.draft) == start {
            let range = NSRange(location: start, length: replaced.end - start)
            let inserted = new.substring(with: NSRange(location: start, length: cursor - start))
            if (old.replacingCharacters(in: range, with: inserted) as NSString).isEqual(to: text) {
                return DraftEditOp(location: start, removed: old.substring(with: range), inserted: inserted)
            }
        }
    }
    let delta = TextEditing.minimalDelta(from: state.draft, to: text)
    return DraftEditOp(location: delta.location, removed: delta.removed, inserted: delta.inserted)
}

private func cursorAfter(
    _ ops: [DraftEditOp],
    of step: DraftUndoStep,
    cursor: Int?,
    selection: TextRange?,
    in state: InteractionState
) -> (cursor: Int?, selection: TextRange?) {
    switch step.cursorRule {
    case .restored:
        return (cursor, selection)
    case .atTheEdit:
        guard let op = ops.last else { return (cursor, selection) }
        let end = op.location + op.insertedUTF16
        return (end, TextRange(location: end, length: 0))
    case .onItsText:
        var moved = state
        for op in ops {
            keepCursorOnItsText(&moved, by: op)
        }
        return (moved.cursor, moved.selection)
    }
}

private func keepCursorOnItsText(_ state: inout InteractionState, by op: DraftEditOp) {
    if let selection = state.selection, selection.length > 0 {
        let start = op.movedPlace(selection.location)
        let end = selection.end <= op.location ? selection.end : op.movedPlace(selection.end)
        state.selection = TextRange(location: start, length: max(0, end - start))
        state.cursor = max(start, end)
    } else if let cursor = state.cursor {
        let moved = op.movedPlace(cursor)
        state.cursor = moved
        state.selection = TextRange(location: moved, length: 0)
    }
}

private func keepDictationPlace(_ state: inout InteractionState, by ops: [DraftEditOp]) {
    guard case .dictation(var dictation) = state.activity,
          let place = dictation.lockedPrefixLength else { return }
    dictation.lockedPrefixLength = TextEditing.clampedOffset(
        ops.reduce(place) { $1.movedPlace($0) },
        in: state.draft,
        utf16Count: state.draftUTF16Length
    )
    state.activity = .dictation(dictation)
}

private func moveDictationPlace(_ state: inout InteractionState, by op: DraftEditOp) {
    guard case .dictation(var dictation) = state.activity else { return }
    if state.isExpanded {
        dictation.hadInlineEdit = true
    }
    let place = dictation.lockedPrefixLength ?? state.draftUTF16Length - op.lengthDelta
    dictation.lockedPrefixLength = TextEditing.clampedOffset(
        op.movedPlace(place),
        in: state.draft,
        utf16Count: state.draftUTF16Length
    )
    state.activity = .dictation(dictation)
}

private func insertDictationIntoTarget(_ state: inout InteractionState, text: String, useLockedPrefix: Bool) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let count = state.draftUTF16Length
    var insertionCursor: Int?
    if useLockedPrefix, let dictation = state.dictation {
        insertionCursor = dictation.lockedPrefixLength
    } else {
        insertionCursor = state.cursor
    }
    let result = TextEditing.insertDictation(trimmed, into: state.draft, cursor: insertionCursor, utf16Count: count)
    if result.text != state.draft {
        let insertedLength = result.text.utf16.count - count
        let location = result.cursor - insertedLength
        let inserted = (result.text as NSString).substring(with: NSRange(location: location, length: insertedLength))
        let op = DraftEditOp(location: location, removed: "", inserted: inserted)
        if var session = state.dictationSession {
            insertDictatedSpan(&session.spans, location: op.location, text: op.inserted)
            insertWords(&session.words, location: op.location, text: op.inserted)
            session.entries.append(DictationSessionEntry(kind: .dictation, op: op))
            session.utf16Cost += op.utf16Cost
            session.redoIndices.removeAll()
            trimDictationSession(&session)
            state.dictationSession = session
        } else {
            if !(state.lastEditWasDictation && !state.undoStack.isEmpty) {
                pushUndoStep(&state, DraftUndoStep(ops: [op], beforeCursor: state.cursor, beforeSelection: state.selection, afterCursor: result.cursor, afterSelection: TextRange(location: result.cursor, length: 0)))
            } else if var last = state.undoStack.popLast() {
                state.undoStackUTF16Count -= last.utf16Cost
                last.ops.append(op)
                last.utf16Cost += op.utf16Cost
                last.afterCursor = result.cursor
                last.afterSelection = TextRange(location: result.cursor, length: 0)
                pushUndoStep(&state, last)
            }
        }
        state.redoStack.removeAll()
        state.redoStackUTF16Count = 0
        state.lastEditWasTyping = false
        state.lastEditWasDictation = true
        state.draft = result.text
        state.draftUTF16Length = result.text.utf16.count
        state.draftRevision &+= 1
        keepCursorOnItsText(&state, by: op)
    }
    if state.cursor == nil {
        state.cursor = result.cursor
        state.selection = TextRange(location: result.cursor, length: 0)
    }
    if case .dictation(var dictation) = state.activity {
        dictation.lockedPrefixLength = result.cursor
        state.activity = .dictation(dictation)
    }
}

private func migratePendingDictation(_ state: inout InteractionState) {
    guard case .dictation(let dictation) = state.activity,
          dictation.phase != .delivering,
          !dictation.pendingText.isEmpty else { return }
    var cleared = dictation
    cleared.pendingText = ""
    state.activity = .dictation(cleared)
    insertDictationIntoTarget(&state, text: dictation.pendingText, useLockedPrefix: true)
}

private func finishDictationWithoutRecording(_ state: inout InteractionState, dictation: DictationState, message: String) {
    if !dictation.pendingText.isEmpty {
        state.isExpanded = true
        insertDictationIntoTarget(&state, text: dictation.pendingText, useLockedPrefix: true)
    } else if dictation.staysInDraft || state.dictationSession?.words != nil {
        state.isExpanded = true
    }
    state.activity = .none
    state.destination = .none
    state.message = message
    finalizeDictationSession(&state)
}

private func clearDraftForUnload(_ state: inout InteractionState) {
    state.draft = ""
    state.draftUTF16Length = 0
    state.cursor = nil
    state.selection = nil
    state.undoStack.removeAll()
    state.redoStack.removeAll()
    state.undoStackUTF16Count = 0
    state.redoStackUTF16Count = 0
    state.dictationSession = nil
    state.lastEditWasTyping = false
    state.lastEditWasDictation = false
    state.draftRevision = 0
}
