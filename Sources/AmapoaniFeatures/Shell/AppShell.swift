import Foundation
import Synchronization
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech

private final class TimeoutOnceGate: Sendable {
    private let resumed = Mutex(false)

    func claim() -> Bool {
        resumed.withLock { state in
            guard !state else { return false }
            state = true
            return true
        }
    }
}

@MainActor
public final class AppShell {
    public static let selectionTimeoutNanoseconds = UInt64(
        (DesktopTimeouts.retryTotal + DesktopTimeouts.copyWait + DesktopTimeouts.confirmation) * 1_000_000_000
    )
    public static let destinationTimeoutNanoseconds = InvocationDestinationOwner.defaultTimeoutNanoseconds
    public static let shortcutFocusDeadlineNanoseconds: UInt64 = 120_000_000
    public static let shortcutRetryNanoseconds: UInt64 = 5_000_000_000
    public static let shortcutRetryLimit = 60
    static let shortcutUnavailableMessage = "Shortcut unavailable. Choose another in Settings."

    public let store: InteractionStore
    public private(set) var modelStates: [ModelCapability: ModelState] = [
        .reading: .missing,
        .dictation: .missing,
    ]
    public private(set) var modelsReady: Bool
    private let dependencies: AppShellDependencies
    private var observerToken: ObservationToken?
    private var activeSelectionRead: Task<Void, Never>?
    private var activeDictationStart: Task<Void, Never>?
    private var modelObserverTask: Task<Void, Never>?
    private var modelRefreshTask: Task<Void, Never>?
    private var waitingMessageTask: Task<Void, Never>?
    private var transientMessageTask: Task<Void, Never>?
    private var hasCompletedInitialModelRefresh = false
    private var isQuitting = false
    private var activeWaitingMessage: String?
    private var activeTransientMessage: String?
    private var modelSettingsMessageActive: String?
    private var focusDeadlineTask: Task<Void, Never>?
    private var focusedInvocationID: InvocationID?
    private var takesKeyboard = false
    private var boundCommands: Set<CapsuleCommand> = []
    private var commandKeysWanted = false
    private var commandRetryTask: Task<Void, Never>?
    private var isChoosingShortcut = false
    static let globalCommands: [CapsuleCommand] = [.read, .dictate, .toggleDraft]
    private var escapeWanted = false
    private var escapeBound = false
    private var selectionReadNumber: UInt64 = 0
    private var dictationStartNumber: UInt64 = 0
    private struct PendingDraftResume {
        let filteredText: String
        let spokenWordRange: AmapoaniCore.TextRange?
        let elapsedMilliseconds: UInt64
        let totalMilliseconds: UInt64
    }
    private var pendingDraftResume: PendingDraftResume?
    private struct KeyboardClaim {
        let taskID: SpeechTaskID
        var userMoveCount: UInt64
        var isRecording = false
        var hasDestination = false
    }
    private var keyboardClaim: KeyboardClaim?
    private var keyboardClaimTask: Task<Void, Never>?
    private var shortcutRetryTask: Task<Void, Never>?
    private var summonAvailable = true
    private var pendingDismiss = false
    private var pendingQuit = false

    public init(
        store: InteractionStore = InteractionStore(),
        dependencies: AppShellDependencies
    ) {
        self.store = store
        self.dependencies = dependencies
        self.modelsReady = dependencies.modelLibrary == nil ? dependencies.configuration.modelsReady : false
    }

    public func start() {
        if let observerToken {
            store.removeObserver(observerToken)
        }
        observerToken = store.addObserver { [weak self] state in
            self?.renderState(state)
        }
        dependencies.reading.onEvent = { [weak self] event in
            self?.handleReadingEvent(event)
        }
        dependencies.dictation.onEvent = { [weak self] event in
            self?.handleDictationEvent(event)
        }
        dependencies.shortcuts.setHandlers(
            summon: { [weak self] in self?.handleSummonShortcut() },
            microphone: { [weak self] in self?.handleMicrophoneShortcut() }
        )
        dependencies.shortcuts.setCommandHandlers(
            command: { [weak self] command in self?.handleGlobalCommand(command) },
            layoutChanged: { [weak self] in self?.syncCommandKeys(rebind: true) }
        )
        dependencies.shortcuts.setEscapeHandler { [weak self] in self?.handleGlobalEscape() }
        handlePreferencesChanged()
        reveal(place: true, takesKeyboard: true)
        if let library = dependencies.modelLibrary {
            startModelMonitoring(library: library)
        } else if shouldOpenModelsOnFirstLaunch,
                  !dependencies.configuration.modelsReady {
            showSettingsForMissingModels()
        }
        if wantsMicrophoneKey {
            handleMicrophoneKeyRequested()
        }
    }

    private var wantsMicrophoneKey: Bool {
        preferences.microphoneKeyShortcut
            || dependencies.defaults.bool(forKey: PreferenceKey.ownsMicrophoneKeyMapping)
    }

    public func handle(_ action: CapsuleAction) {
        switch action {
        case .showCapsule:
            showWithKeyboard()
        case .hide:
            requestHide()
        case .openSettings:
            dependencies.settings.show(openModels: false)
        case .quit:
            if handleTerminationRequest() {
                dependencies.terminator.terminate()
            }
        case .startDictation:
            startDictation()
        case .stopReadingAndStartDictation:
            cancelActiveSpeechTask()
            startDictation()
        case .finishDictation:
            send(.finishDictation)
        case .cancelDictation:
            cancelPendingDictationStart()
            send(.cancelDictation)
        case .cancelSpeechTask:
            cancelActiveSpeechTask()
        case .toggleDictationPause:
            send(.toggleDictationPause)
        case .retryDictation:
            if let taskID = store.state.activeTaskID {
                let workers = dependencies.workers
                Task { @MainActor [weak self] in
                    await workers.resetFailure(for: .dictation)
                    self?.send(.retryDictation(taskID: taskID))
                }
            }
        case .discardDictation:
            if let taskID = store.state.activeTaskID {
                send(.discardDictation(taskID: taskID))
            }
        case .readAloud:
            readAloud()
        case .togglePlayback:
            let wasDraftPaused = store.state.reading?.source == .draft && store.state.reading?.phase == .paused
            if let reading = store.state.reading,
               reading.source == .draft,
               reading.phase == .paused,
               store.state.draft != reading.draftTextAtStart {
                pendingDraftResume = PendingDraftResume(
                    filteredText: reading.text,
                    spokenWordRange: reading.spokenWordRange,
                    elapsedMilliseconds: reading.elapsedMilliseconds,
                    totalMilliseconds: reading.totalMilliseconds
                )
            } else {
                pendingDraftResume = nil
            }
            send(.togglePlayback)
            pendingDraftResume = nil
            if wasDraftPaused,
               store.state.activity == .none,
               store.state.message == ReadingMessages.nothingSelected {
                dependencies.readingSound?.playNothingToReadSound()
            }
        case .stopPlayback:
            cancelActiveSpeechTask()
        case .seek(let milliseconds):
            send(.seek(toMilliseconds: milliseconds))
        case .expand:
            send(.expand)
        case .collapse:
            send(.collapse)
        case .toggleDraft:
            send(.toggleExpansion)
        case .editDraft:
            switch store.state.activity {
            case .reading:
                send(.showDraft)
                dependencies.capsule.focusEditorIfEditable()
            case .none:
                send(.expand)
                dependencies.capsule.focusEditorIfEditable()
            case .dictation:
                break
            }
        case .showFollowAlong:
            send(.showFollowAlong)
        case .showDraft:
            send(.showDraft)
            dependencies.capsule.focusEditorIfEditable()
        case .clickFollowAlongText:
            send(.clickFollowAlongText)
            dependencies.capsule.focusEditorIfEditable()
        case .pasteDraft:
            pasteFromClipboard(replaceWholeDraft: true)
        case .pasteAtCursor:
            pasteFromClipboard(replaceWholeDraft: false)
        case .copyDraft:
            send(.copyDraft)
        case .clearDraft:
            send(.clearDraft)
        case .undoDraft:
            send(.undoDraft)
        case .redoDraft:
            send(.redoDraft)
        case .changeDraft(let text, let selection):
            send(.changeDraft(text: text, selection: selection))
        case .selectDraft(let range):
            send(.selectDraft(range))
        case .selectVoice(let voice):
            var prefs = preferences
            if voice.language == .spanish {
                prefs.spanishReadingVoice = voice
            } else {
                prefs.readingVoice = voice
            }
            refreshMenusAndSettings()
        case .setSpeed(let percent):
            var prefs = preferences
            prefs.readingSpeedPercent = percent
            let clamped = prefs.readingSpeedPercent
            if case .reading = store.state.activity {
                send(.setReadingSpeed(percent: clamped))
            }
            refreshMenusAndSettings()
        case .setLanguage(let language):
            var prefs = preferences
            prefs.speechLanguage = language
            refreshMenusAndSettings()
        case .passCommandKeyToFront(_, let keyCode, let modifiers):
            dependencies.capsule.releaseKeyboard()
            let passing = dependencies.commandKeyPassing
            Task { @MainActor in
                await passing?.passCommandKey(keyCode, modifiers: modifiers)
            }
        }
    }

    public func handleCommand(_ command: CapsuleCommand) {
        switch command {
        case .read:
            press(.read, from: .panel)
        case .dictate:
            press(.dictate, from: .panel)
        case .editDraft:
            handle(.editDraft)
        case .copyDraft:
            if !store.state.draft.isEmpty {
                handle(.copyDraft)
            }
        case .clearDraft:
            if store.state.dictation == nil, !store.state.draft.isEmpty {
                handle(.clearDraft)
            }
        case .toggleDraft:
            press(.toggleDraft, from: .panel)
        }
    }

    public func handleMenuCommand(_ command: ShellMenuCommand) {
        handle(ShellMenuBuilder.action(for: command))
    }

    public func handleSummonShortcut() {
        toggleCapsuleFromShortcut()
    }

    public func handleMicrophoneShortcut() {
        toggleCapsuleFromShortcut()
    }

    private func toggleCapsuleFromShortcut() {
        if !store.state.isVisible || dependencies.capsule.isPanelVisible == false {
            reveal(place: true, takesKeyboard: true)
            return
        }
        if store.state.dictation?.phase == .recording, dependencies.dictation.isAwaitingStart {
            dismiss()
            return
        }
        if let dictation = store.state.dictation {
            takesKeyboard = true
            switch dictation.phase {
            case .recording, .paused:
                send(.finishDictation)
            case .finishing, .delivering:
                pendingDismiss = true
            case .failed:
                dismiss()
            }
            return
        }
        dismiss()
    }

    private func requestHide() {
        if let dictation = store.state.dictation {
            switch dictation.phase {
            case .recording, .paused:
                send(.finishDictation)
            case .finishing, .delivering:
                pendingDismiss = true
            case .failed:
                dismiss()
            }
            return
        }
        dismiss()
    }

    public func handleReopen() {
        showWithKeyboard()
    }

    private func showWithKeyboard() {
        if store.state.isVisible,
           store.state.activity == .none,
           dependencies.capsule.isKeyWindow,
           dependencies.capsule.isPanelVisible != false {
            dependencies.capsule.show(place: false)
            takesKeyboard = true
            focusAfterCaptureOrActivity()
            return
        }
        reveal(
            place: !store.state.isVisible || dependencies.capsule.isPanelVisible == false,
            takesKeyboard: true)
    }

    private func showSettingsForMissingModels() {
        cancelShortcutFocusDeadline()
        takesKeyboard = false
        dependencies.capsule.releaseKeyboard()
        dependencies.settings.show(openModels: true)
    }

    private enum KeySource: String {
        case panel
        case global
    }

    private var keyActivity: CapsuleKeyActivity {
        if activeDictationStart != nil { return .starting }
        if activeSelectionRead != nil, store.state.activity == .none { return .reading }
        if store.state.dictation?.phase == .recording, dependencies.dictation.isAwaitingStart {
            return .starting
        }
        return CapsuleKeyActivity(store.state.viewState)
    }

    public func handleGlobalCommand(_ command: CapsuleCommand) {
        guard let key = CapsuleToggleKey(command: command) else { return }
        press(key, from: .global)
    }

    public func handleGlobalEscape() {
        press(.escape, from: .global)
    }

    public func handlePanelKey(_ key: CapsuleToggleKey) {
        press(key, from: .panel)
    }

    private func press(_ key: CapsuleToggleKey, from source: KeySource) {
        let activity = keyActivity
        let decision: CapsuleKeyDecision
        if isQuitting {
            decision = .ignore(reason: "quitting")
        } else if !store.state.isVisible {
            decision = .ignore(reason: "the capsule is hidden")
        } else {
            decision = CapsuleKeyPolicy.decide(
                key,
                activity: activity,
                capsuleHasKeyboard: source == .panel
            )
        }
        let size = store.state.isExpanded ? "expanded" : "small"
        switch decision {
        case .ignore(let reason):
            AppLog.shortcuts.notice(
                "key \(key.rawValue, privacy: .public) from \(source.rawValue, privacy: .public) in \(activity.rawValue, privacy: .public) \(size, privacy: .public) ignored: \(reason, privacy: .public)"
            )
        case .perform(let action):
            AppLog.shortcuts.notice(
                "key \(key.rawValue, privacy: .public) from \(source.rawValue, privacy: .public) in \(activity.rawValue, privacy: .public) \(size, privacy: .public) does \(String(describing: action), privacy: .public)"
            )
            if source == .global, key != .escape {
                dependencies.capsule.commitComposition()
            }
            if key == .read || key == .dictate,
               !dependencies.capsule.isKeyWindow,
               focusedInvocationID == store.state.invocation?.id {
                takesKeyboard = false
            }
            handle(action)
            if key == .toggleDraft, dependencies.capsule.isKeyWindow {
                dependencies.capsule.focusPanel()
            }
        }
    }

    public func handleShortcutChoice(isChoosing: Bool) {
        isChoosingShortcut = isChoosing
        syncCommandKeys()
    }

    public func handlePanelDidBecomeKey() {
        syncCommandKeys(panelIsKey: true)
    }

    private func syncCommandKeys(panelIsKey: Bool? = nil, rebind: Bool = false) {
        let wanted = store.state.isVisible && !isQuitting && !isChoosingShortcut
        let editorHasKeyboard = store.state.isExpanded
            && (panelIsKey ?? dependencies.capsule.isKeyWindow)
        syncEscape(wanted: wanted && !editorHasKeyboard && keyActivity.ownsEscapeEverywhere)
        guard wanted != commandKeysWanted || (wanted && rebind) else { return }
        commandKeysWanted = wanted
        if wanted {
            bindCommandKeys()
        } else {
            commandRetryTask?.cancel()
            commandRetryTask = nil
            for command in Self.globalCommands {
                dependencies.shortcuts.unbindCommand(command)
            }
            boundCommands = []
        }
        dependencies.capsule.setGlobalCommands(boundCommands)
    }

    private func syncEscape(wanted: Bool) {
        guard wanted != escapeWanted else { return }
        escapeWanted = wanted
        if wanted {
            escapeBound = dependencies.shortcuts.bindEscape()
            if !escapeBound {
                AppLog.shortcuts.error("global escape not bound")
                scheduleCommandRetry()
            }
        } else {
            escapeBound = false
            dependencies.shortcuts.unbindEscape()
        }
        dependencies.capsule.setGlobalEscape(escapeBound)
    }

    private var allKeysBound: Bool {
        boundCommands.count == Self.globalCommands.count && escapeBound == escapeWanted
    }

    private func bindCommandKeys() {
        let shortcuts = CapsuleShortcuts(defaults: dependencies.defaults)
        for command in Self.globalCommands {
            dependencies.shortcuts.unbindCommand(command)
        }
        boundCommands = Set(Self.globalCommands.filter { command in
            dependencies.shortcuts.bindCommand(
                command,
                key: shortcuts.key(for: command),
                modifier: shortcuts.modifier
            )
        })
        guard !allKeysBound else {
            commandRetryTask?.cancel()
            commandRetryTask = nil
            return
        }
        AppLog.shortcuts.error(
            "global commands bound \(self.boundCommands.count, privacy: .public) of \(Self.globalCommands.count, privacy: .public)"
        )
        scheduleCommandRetry()
    }

    private func scheduleCommandRetry() {
        guard commandRetryTask == nil, !isQuitting else { return }
        let clock = dependencies.clock
        commandRetryTask = Task { @MainActor [weak self] in
            for _ in 0..<Self.shortcutRetryLimit {
                await clock.sleep(nanoseconds: Self.shortcutRetryNanoseconds)
                guard let self, !Task.isCancelled, self.commandKeysWanted else { return }
                if self.escapeWanted, !self.escapeBound {
                    self.escapeBound = self.dependencies.shortcuts.bindEscape()
                    self.dependencies.capsule.setGlobalEscape(self.escapeBound)
                }
                self.syncCommandKeys(rebind: true)
                guard !self.allKeysBound else { return }
            }
            self?.commandRetryTask = nil
        }
    }

    public func handleDidWake() {
        send(.tick(now: dependencies.clock.nowMilliseconds))
        guard !isQuitting else { return }
        if !summonAvailable {
            updateShortcutsAndMenus(prefs: preferences)
        }
        if preferences.microphoneKeyShortcut, !dependencies.configuration.isPreviewBesideInstalledApp {
            handleMicrophoneKeyRequested()
        }
    }

    public func handleIdleTimerFired() {
        send(.tick(now: dependencies.clock.nowMilliseconds))
    }

    public func handlePreferencesChanged() {
        let prefs = preferences
        send(.setPolicy(
            idleMilliseconds: UInt64(prefs.idleMinutes) * 60_000,
            keepLoaded: prefs.keepLoaded,
            now: dependencies.clock.nowMilliseconds
        ))
        if case .reading(let reading) = store.state.activity,
           reading.speedPercent != prefs.readingSpeedPercent {
            send(.setReadingSpeed(percent: prefs.readingSpeedPercent))
        }
        dependencies.capsule.applyAppearance(prefs.appearance)
        dependencies.capsule.refreshBrandIcon()
        dependencies.capsule.refreshPlacementPreferences()
        updateShortcutsAndMenus(prefs: prefs)
        syncCommandKeys(rebind: true)
        renderState(store.state)
    }

    public func handlePositionReset() {
        preferences.clearCapsuleOrigin()
        dependencies.capsule.resetPosition()
        renderState(store.state)
    }

    public func handleAppearanceChanged() {
        dependencies.capsule.refreshBrandIcon()
    }

    public func handlePanelDidResignKey() {
        defer { syncCommandKeys(panelIsKey: false) }
        cancelShortcutFocusDeadline()
        guard store.state.activity == .none,
              let invocationID = store.state.invocation?.id else {
            return
        }
        send(.invocationCaptured(invocationID: invocationID, selection: .empty, destination: .none))
    }

    public func handleMicrophoneKeyRequested() {
        guard !dependencies.configuration.isPreviewBesideInstalledApp else {
            if preferences.microphoneKeyShortcut {
                dependencies.settings.updateMicrophoneKeyStatus(.problem(
                    "The installed Amapoani was open when this copy started, so this copy leaves the microphone key alone. Quit both, then open this one."
                ))
            }
            return
        }
        guard dependencies.microphoneKey.status != .checking else { return }
        let enabled = preferences.microphoneKeyShortcut
        if enabled {
            guard dependencies.shortcuts.bindMicrophone(true) else {
                let status = MicrophoneKey.Status.problem(
                    "The microphone shortcut is unavailable. Check Setup Help or use the global shortcut."
                )
                AppLog.shortcuts.error("microphone key not registered")
                dependencies.settings.updateMicrophoneKeyStatus(status)
                updateShortcutsAndMenus(prefs: preferences)
                return
            }
        } else {
            _ = dependencies.shortcuts.bindMicrophone(false)
        }
        dependencies.settings.updateMicrophoneKeyStatus(.checking)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let rawStatus = await dependencies.microphoneKey.configure(enabled)
            let status: MicrophoneKey.Status
            if !enabled && rawStatus == .active {
                status = .off
            } else {
                status = rawStatus
            }
            AppLog.shortcuts.notice(
                "microphone key wanted \(enabled, privacy: .public) status \(String(describing: status), privacy: .public)"
            )
            if status != .active {
                _ = dependencies.shortcuts.bindMicrophone(false)
            }
            dependencies.settings.updateMicrophoneKeyStatus(status)
            updateShortcutsAndMenus(prefs: preferences)
        }
    }

    @discardableResult
    public func handleServiceRead(text: String) -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Select text before using Read Selection in Amapoani."
        }
        if case .dictation = store.state.activity {
            return "Finish recording before reading a selection."
        }
        if case .reading = store.state.activity {
            send(.stopReading)
        }
        if !store.state.isVisible {
            reveal(place: true, captureInvocation: false, takesKeyboard: false)
        }
        if let blockMessage = modelBlockMessage(for: .reading) {
            send(.setMessage(blockMessage))
            return blockMessage
        }
        switch dependencies.readingPreparation.prepareRequest(text: text, source: .selection) {
        case .ready(let request):
            send(.startReading(request))
            return nil
        case .message(let message):
            send(.setMessage(message))
            return message
        }
    }

    @discardableResult
    public func handleModelMessageActivation() -> Bool {
        guard let active = modelSettingsMessageActive,
              store.state.message == active else {
            return false
        }
        modelSettingsMessageActive = nil
        send(.setMessage(nil))
        dependencies.settings.show(openModels: true)
        return true
    }

    public var isDictationActive: Bool {
        if case .dictation = store.state.activity {
            return true
        }
        return activeDictationStart != nil
    }

    public func handleMicrophoneCheckFinished() {
        guard !store.state.isVisible, store.state.activity == .none else { return }
        send(.hide(now: dependencies.clock.nowMilliseconds))
    }

    public func handleTerminationRequest() -> Bool {
        if isQuitting { return true }
        if let dictation = store.state.dictation {
            switch dictation.phase {
            case .recording, .paused:
                send(.finishDictation)
                return false
            case .finishing, .delivering:
                pendingQuit = true
                pendingDismiss = false
                return false
            case .failed:
                break
            }
        }
        prepareForQuit()
        return true
    }

    private func resolvePendingNavigation(deliveryConfirmed: Bool, keptInDraft: Bool) {
        guard pendingDismiss || pendingQuit else { return }
        if let dictation = store.state.dictation {
            switch dictation.phase {
            case .recording, .paused, .finishing, .delivering:
                return
            case .failed:
                break
            }
        }
        let hides = pendingDismiss && (deliveryConfirmed || keptInDraft)
        let quits = pendingQuit && deliveryConfirmed
        pendingDismiss = false
        pendingQuit = false
        if hides {
            dismiss()
        }
        if quits {
            if handleTerminationRequest() {
                dependencies.terminator.terminate()
            }
        }
    }

    public func prepareForQuit() {
        isQuitting = true
        modelObserverTask?.cancel()
        modelObserverTask = nil
        modelRefreshTask?.cancel()
        modelRefreshTask = nil
        activeSelectionRead?.cancel()
        activeSelectionRead = nil
        activeDictationStart?.cancel()
        activeDictationStart = nil
        cancelShortcutFocusDeadline()
        shortcutRetryTask?.cancel()
        shortcutRetryTask = nil
        clearKeyboardClaim()
        syncCommandKeys()
        cancelWaitingMessage()
        cancelTransientMessage()
        modelSettingsMessageActive = nil
        dependencies.settings.stopVoicePreview()
        dependencies.settings.cancelMicrophoneCheck()
        dependencies.shortcuts.unbindAll()
        if case .reading = store.state.activity {
            send(.stopReading)
        } else if case .dictation(let dictation) = store.state.activity {
            if dictation.phase == .failed {
                send(.discardDictation(taskID: dictation.taskID))
            } else {
                send(.cancelDictation)
            }
        }
        if store.state.isVisible || store.state.invocation != nil {
            if let invocationID = store.state.invocation?.id {
                dependencies.selection.endInvocation(invocationID)
            }
            send(.hide(now: dependencies.clock.nowMilliseconds))
        }
        dependencies.clock.cancelIdleCheck()
        if !dependencies.configuration.isPreviewBesideInstalledApp {
            dependencies.microphoneKey.releaseOnQuit()
        }
        dependencies.workers.unload(reading: true, dictation: true)
    }

    private var preferences: Preferences {
        Preferences(defaults: dependencies.defaults)
    }

    private func send(_ event: InteractionEvent) {
        let effects = store.apply(event)
        for effect in effects {
            execute(effect)
        }
        syncIdleTimer()
    }

    private func execute(_ effect: InteractionEffect) {
        switch effect {
        case .captureInvocation(let invocationID):
            captureInvocation(invocationID)
        case .startReading(let start):
            dependencies.settings.stopVoicePreview()
            if dependencies.modelLibrary != nil {
                scheduleWaitingMessage(
                    "Getting the voice ready…",
                    forReadingTask: start.taskID
                )
            }
            dependencies.reading.start(start)
            focusPanelIfPolicyAllows()
        case .pauseReading(let taskID):
            dependencies.reading.pause(taskID: taskID)
        case .resumeReading(let taskID):
            dependencies.reading.resume(taskID: taskID)
        case .stopReading(let taskID):
            cancelWaitingMessage()
            dependencies.reading.stop(taskID: taskID)
        case .seekReading(let taskID, let milliseconds):
            dependencies.reading.seek(taskID: taskID, toMilliseconds: milliseconds)
        case .setReadingSpeed(let taskID, let percent):
            dependencies.reading.setSpeed(taskID: taskID, percent: percent)
        case .requestDraftReading:
            let text = store.state.draft
            let resume = pendingDraftResume
            pendingDraftResume = nil
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            startPreparedReading(text: text, source: .draft, resume: resume)
        case .startDictation(let start):
            dependencies.settings.stopVoicePreview()
            dependencies.settings.cancelMicrophoneCheck()
            if dependencies.modelLibrary != nil {
                scheduleWaitingMessage(
                    "Getting ready to listen…",
                    forDictationTask: start.taskID
                )
            }
            clearKeyboardClaim()
            keyboardClaim = KeyboardClaim(
                taskID: start.taskID,
                userMoveCount: dependencies.capsule.userMoveCount
            )
            dependencies.dictation.start(start)
        case .pauseDictation(let taskID):
            dependencies.dictation.pause(taskID: taskID)
        case .resumeDictation(let taskID):
            dependencies.dictation.resume(taskID: taskID)
        case .finishDictation(let taskID):
            cancelWaitingMessage()
            dependencies.dictation.finish(taskID: taskID)
        case .cancelDictation(let taskID):
            cancelWaitingMessage()
            dependencies.dictation.cancel(taskID: taskID)
        case .retryDictation(let taskID):
            dependencies.dictation.retry(taskID: taskID)
        case .discardDictation(let taskID):
            dependencies.dictation.discard(taskID: taskID)
        case .deliverDictation(let taskID, let text):
            dependencies.capsule.releaseKeyboard()
            dependencies.dictation.deliver(taskID: taskID, text: text)
        case .copyToPasteboard(let text):
            Task { @MainActor [weak self] in
                guard let self else { return }
                let result = await dependencies.clipboard.copyText(text)
                if result == .copied {
                    showTransientMessage("Copied")
                } else {
                    showPersistentMessage("Couldn’t copy to clipboard.")
                }
            }
        case .unloadSpeechWorkers(let reading, let dictation):
            dependencies.workers.unload(reading: reading, dictation: dictation)
        }
    }

    private func handleReadingEvent(_ event: ReadingCoordinatorEvent) {
        switch event {
        case .playing(let taskID):
            cancelWaitingMessage()
            send(.readingPlaying(taskID: taskID))
        case .progress(let taskID, let progress):
            send(.readingProgress(taskID: taskID, progress: progress))
        case .finished(let taskID):
            cancelWaitingMessage()
            send(.readingFinished(taskID: taskID))
        case .failed(let taskID, let message):
            waitingMessageTask?.cancel()
            waitingMessageTask = nil
            activeWaitingMessage = nil
            send(.readingFailed(taskID: taskID, message: message))
        }
    }

    private func replaced(_ text: String) -> String {
        DictationReplacements.load(from: dependencies.defaults).apply(to: text)
    }

    private func handleDictationEvent(_ event: DictationCoordinatorEvent) {
        var deliveryConfirmed = false
        var keptInDraft = false
        switch event {
        case .destinationResolved(let taskID, let destination):
            send(.destinationResolved(taskID: taskID, destination: destination))
            if keyboardClaim?.taskID == taskID {
                keyboardClaim?.hasDestination = true
                settleKeyboardClaim()
            }
        case .microphoneAnswered(let taskID):
            if keyboardClaim?.taskID == taskID {
                keyboardClaim?.userMoveCount = dependencies.capsule.userMoveCount
            }
        case .recordingStarted(let taskID):
            if keyboardClaim?.taskID == taskID {
                keyboardClaim?.isRecording = true
                settleKeyboardClaim()
                scheduleKeyboardClaimDeadline(for: taskID)
            }
        case .elapsed(let taskID, let milliseconds):
            if milliseconds > 0 {
                cancelWaitingMessage()
            }
            send(.dictationElapsed(taskID: taskID, milliseconds: milliseconds))
        case .preview(let taskID, let text):
            cancelWaitingMessage()
            send(.dictationPreview(taskID: taskID, text: replaced(text)))
        case .segment(let taskID, let text):
            cancelWaitingMessage()
            send(.dictationSegment(taskID: taskID, text: replaced(text)))
        case .dictationFinished(let taskID, let remainingText):
            cancelWaitingMessage()
            if store.state.dictation?.phase == .recording || store.state.dictation?.phase == .paused {
                send(.finishDictation)
            }
            let finished = store.state.dictation
            send(.dictationFinished(taskID: taskID, remainingText: replaced(remainingText)))
            if let finished, finished.taskID == taskID, store.state.activity == .none {
                keptInDraft = finished.staysInDraft
                    || finished.destination == .none
                    || finished.destination == .draft
            }
        case .failed(let taskID, let message, let recordingKept):
            waitingMessageTask?.cancel()
            waitingMessageTask = nil
            activeWaitingMessage = nil
            cancelTransientMessage()
            send(.dictationFailed(taskID: taskID, message: message, recordingKept: recordingKept))
            if message == DictationTimeLimitNotifier.message {
                scheduleTransientClear(for: message)
            }
        case .deliveryCompleted(let taskID, let outcome):
            deliveryConfirmed = outcome == .confirmed || outcome == .alreadyPresent
            send(.deliveryCompleted(taskID: taskID, outcome: outcome))
        }
        resolvePendingNavigation(deliveryConfirmed: deliveryConfirmed, keptInDraft: keptInDraft)
    }

    private func reveal(place: Bool, captureInvocation: Bool = true, takesKeyboard: Bool = false) {
        cancelShortcutFocusDeadline()
        self.takesKeyboard = takesKeyboard
        focusedInvocationID = nil
        let wasVisible = store.state.isVisible
        AppLog.capsule.notice("shown, takes keyboard \(takesKeyboard, privacy: .public)")
        if !summonAvailable {
            updateShortcutsAndMenus(prefs: preferences)
        }
        send(.show(now: dependencies.clock.nowMilliseconds))
        if !wasVisible || place {
            dependencies.capsule.show(place: place)
        } else {
            dependencies.capsule.show(place: false)
        }
        if !captureInvocation, let invocationID = store.state.invocation?.id {
            send(.invocationCaptured(invocationID: invocationID, selection: .empty, destination: .none))
        } else if takesKeyboard, let invocationID = store.state.invocation?.id {
            scheduleShortcutFocusDeadline(for: invocationID)
        }
        if store.state.activity != .none {
            focusAfterCaptureOrActivity()
        }
        if observerToken == nil {
            renderState(store.state)
        }
    }

    private func scheduleShortcutFocusDeadline(for invocationID: InvocationID) {
        cancelShortcutFocusDeadline()
        let limit = Self.shortcutFocusDeadlineNanoseconds
        let clock = dependencies.clock
        focusDeadlineTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            await clock.sleep(nanoseconds: limit)
            guard let self, !Task.isCancelled else { return }
            self.focusDeadlineTask = nil
            guard self.takesKeyboard,
                  self.store.state.isVisible,
                  self.store.state.invocation?.id == invocationID,
                  self.focusedInvocationID != invocationID else {
                return
            }
            self.focusedInvocationID = invocationID
            self.focusAfterCaptureOrActivity()
        }
    }

    private func cancelShortcutFocusDeadline() {
        focusDeadlineTask?.cancel()
        focusDeadlineTask = nil
    }

    private func dismiss() {
        if case .dictation(let dictation) = store.state.activity,
           dictation.phase == .finishing || dictation.phase == .delivering {
            return
        }
        cancelPendingSelectionRead()
        cancelPendingDictationStart()
        cancelShortcutFocusDeadline()
        cancelWaitingMessage()
        cancelTransientMessage()
        modelSettingsMessageActive = nil
        let endingInvocation = store.state.invocation?.id
        cancelActiveSpeechTask()
        if case .dictation(let dictation) = store.state.activity,
           dictation.phase == .recording || dictation.phase == .paused {
            send(.cancelDictation)
        }
        send(.hide(now: dependencies.clock.nowMilliseconds))
        if !store.state.isVisible {
            cancelShortcutFocusDeadline()
            takesKeyboard = false
            focusedInvocationID = nil
            if let endingInvocation {
                dependencies.selection.endInvocation(endingInvocation)
            } else {
                dependencies.selection.endInvocation()
            }
            dependencies.capsule.hide()
            dependencies.capsule.releaseKeyboard()
            AppLog.capsule.notice("hidden")
        }
    }

    private func cancelPendingSelectionRead() {
        guard let pending = activeSelectionRead else { return }
        pending.cancel()
        activeSelectionRead = nil
        syncCommandKeys()
    }

    private func cancelPendingDictationStart() {
        guard let pending = activeDictationStart else { return }
        pending.cancel()
        activeDictationStart = nil
        syncCommandKeys()
    }

    private func cancelActiveSpeechTask() {
        cancelPendingSelectionRead()
        if case .reading = store.state.activity {
            send(.stopReading)
        }
    }

    private func captureInvocation(_ invocationID: InvocationID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let destinationCapture = await captureDestinationWithTimeout(for: invocationID)
            guard store.state.isVisible, store.state.invocation?.id == invocationID else { return }
            focusOnce(for: invocationID)
            let selectionReading = await readSelectionWithTimeout()
            guard store.state.isVisible, store.state.invocation?.id == invocationID else { return }
            send(.invocationCaptured(
                invocationID: invocationID,
                selection: Self.mapSelection(selectionReading),
                destination: Self.mapDestination(destinationCapture)
            ))
        }
    }

    private func focusOnce(for invocationID: InvocationID) {
        cancelShortcutFocusDeadline()
        guard focusedInvocationID != invocationID else { return }
        focusedInvocationID = invocationID
        focusAfterCaptureOrActivity()
    }

    private func captureDestinationWithTimeout(for invocationID: InvocationID) async -> DestinationCapture {
        let selection = dependencies.selection
        let limit = Self.destinationTimeoutNanoseconds
        return await withCheckedContinuation { continuation in
            let gate = TimeoutOnceGate()
            Task { @MainActor in
                let result = await selection.captureDestination(for: invocationID)
                if gate.claim() {
                    continuation.resume(returning: result)
                }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: limit)
                if gate.claim() {
                    continuation.resume(returning: .unavailable)
                }
            }
        }
    }

    private func readSelectionWithTimeout() async -> SelectionReading {
        let selection = dependencies.selection
        let limit = Self.selectionTimeoutNanoseconds
        return await withCheckedContinuation { continuation in
            let gate = TimeoutOnceGate()
            Task { @MainActor in
                let result = await selection.readSelection()
                if gate.claim() {
                    continuation.resume(returning: result)
                }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: limit)
                if gate.claim() {
                    continuation.resume(returning: .unavailable)
                }
            }
        }
    }

    private func focusAfterCaptureOrActivity() {
        guard store.state.isVisible, takesKeyboard else { return }
        if store.state.isExpanded, store.state.viewState.isEnabled(.textEditor) {
            dependencies.capsule.focusEditorIfEditable()
        } else {
            focusPanelIfPolicyAllows()
        }
    }

    private func focusPanelIfPolicyAllows() {
        guard takesKeyboard,
              dependencies.configuration.focusPolicy == .afterShortcut,
              store.state.isVisible else {
            return
        }
        dependencies.capsule.focusPanel()
    }

    private func settleKeyboardClaim() {
        guard let claim = keyboardClaim, claim.isRecording, claim.hasDestination else { return }
        clearKeyboardClaim()
        guard dependencies.configuration.focusPolicy == .afterShortcut,
              store.state.isVisible,
              let dictation = store.state.dictation,
              dictation.taskID == claim.taskID,
              dictation.phase == .recording || dictation.phase == .paused else { return }
        guard dependencies.capsule.userMoveCount == claim.userMoveCount else {
            takesKeyboard = false
            AppLog.capsule.notice("dictation left the keyboard where the user moved")
            return
        }
        AppLog.capsule.notice("dictation takes the keyboard")
        dependencies.capsule.focusPanel()
    }

    private func scheduleKeyboardClaimDeadline(for taskID: SpeechTaskID) {
        guard keyboardClaim?.taskID == taskID else { return }
        let clock = dependencies.clock
        keyboardClaimTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            await clock.sleep(nanoseconds: Self.shortcutFocusDeadlineNanoseconds)
            guard let self, !Task.isCancelled, self.keyboardClaim?.taskID == taskID else { return }
            self.keyboardClaim?.hasDestination = true
            self.settleKeyboardClaim()
        }
    }

    private func clearKeyboardClaim() {
        keyboardClaimTask?.cancel()
        keyboardClaimTask = nil
        keyboardClaim = nil
    }

    private func readAloud() {
        guard store.state.activity == .none, activeSelectionRead == nil else { return }
        if hasCompletedInitialModelRefresh, let blockMessage = modelBlockMessage(for: .reading) {
            showModelBlockMessage(blockMessage)
            return
        }
        let invocationID = store.state.invocation?.id
        selectionReadNumber &+= 1
        let number = selectionReadNumber
        defer { syncCommandKeys() }
        activeSelectionRead = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.selectionReadNumber == number, self.activeSelectionRead != nil {
                    self.activeSelectionRead = nil
                    self.syncCommandKeys()
                }
            }
            await self.waitForInitialModelRefreshIfNeeded()
            guard !Task.isCancelled,
                  store.state.isVisible,
                  store.state.activity == .none,
                  store.state.invocation?.id == invocationID else { return }
            if let blockMessage = modelBlockMessage(for: .reading) {
                showModelBlockMessage(blockMessage)
                return
            }
            let reading = await readSelectionWithTimeout()
            guard !Task.isCancelled,
                  store.state.isVisible,
                  store.state.activity == .none,
                  store.state.invocation?.id == invocationID else { return }
            if let blockMessage = modelBlockMessage(for: .reading) {
                showModelBlockMessage(blockMessage)
                return
            }
            let selected = Self.mapSelection(reading)
            if let text = selected.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                startPreparedReading(text: text, source: .selection)
            } else if !store.state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                startPreparedReading(text: store.state.draft, source: .draft)
            } else if selected == .permissionRequired {
                showPersistentMessage(ReadingMessages.permissionRequired)
            } else {
                showTransientMessage(ReadingMessages.nothingSelected)
                dependencies.readingSound?.playNothingToReadSound()
            }
        }
    }

    private func startDictation() {
        guard store.state.activity == .none else { return }
        cancelPendingSelectionRead()
        if dependencies.modelLibrary != nil && !hasCompletedInitialModelRefresh {
            guard activeDictationStart == nil else { return }
            let invocationID = store.state.invocation?.id
            dictationStartNumber &+= 1
            let number = dictationStartNumber
            defer { syncCommandKeys() }
            activeDictationStart = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.waitForInitialModelRefreshIfNeeded()
                guard !Task.isCancelled, self.dictationStartNumber == number else { return }
                self.activeDictationStart = nil
                defer { self.syncCommandKeys() }
                guard self.store.state.isVisible,
                      self.store.state.activity == .none,
                      self.store.state.invocation?.id == invocationID else { return }
                self.beginDictationNow()
            }
            return
        }
        beginDictationNow()
    }

    private func beginDictationNow() {
        guard store.state.activity == .none else { return }
        if let blockMessage = modelBlockMessage(for: .dictation) {
            showModelBlockMessage(blockMessage)
            return
        }
        let expanded = store.state.isExpanded
        if expanded, dependencies.capsule.isKeyWindow {
            send(.startDictation(expanded: true, destination: .draft, staysInDraft: true))
            return
        }
        let destination: DictationDestination = dependencies.capsule.isKeyWindow
            ? (store.state.invocation?.destination ?? .none)
            : .none
        send(.startDictation(expanded: expanded, destination: destination, staysInDraft: false))
    }

    private var shouldOpenModelsOnFirstLaunch: Bool {
        let id = dependencies.configuration.bundleIdentifier
        return id == "local.ahampo.capsule" || id == "local.ahampo.preview"
    }

    private func startModelMonitoring(library: any ModelLibraryControlling) {
        modelObserverTask?.cancel()
        modelObserverTask = Task { @MainActor [weak self] in
            let stream = await library.updates()
            for await (capability, state) in stream {
                guard let self, !self.isQuitting, !Task.isCancelled else { break }
                self.applyModelState(state, for: capability)
            }
        }
        modelRefreshTask?.cancel()
        modelRefreshTask = Task { @MainActor [weak self] in
            let reading = await library.refresh(.reading)
            let dictation = await library.refresh(.dictation)
            guard let self, !self.isQuitting, !Task.isCancelled else { return }
            self.applyModelState(reading, for: .reading)
            self.applyModelState(dictation, for: .dictation)
            self.hasCompletedInitialModelRefresh = true
            if self.shouldOpenModelsOnFirstLaunch, !self.modelsReady {
                self.showSettingsForMissingModels()
            }
        }
    }

    private func waitForInitialModelRefreshIfNeeded(timeoutNanoseconds: UInt64 = 1_000_000_000) async {
        guard dependencies.modelLibrary != nil, !hasCompletedInitialModelRefresh else { return }
        guard let refreshTask = modelRefreshTask else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = TimeoutOnceGate()
            Task { @MainActor in
                await refreshTask.value
                if gate.claim() {
                    continuation.resume()
                }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                if gate.claim() {
                    continuation.resume()
                }
            }
        }
    }

    private func applyModelState(_ state: ModelState, for capability: ModelCapability) {
        modelStates[capability] = state
        modelsReady = (modelStates[.reading] == .ready && modelStates[.dictation] == .ready)
    }

    private func modelBlockMessage(for capability: ModelCapability) -> String? {
        guard dependencies.modelLibrary != nil else { return nil }
        let name = capability == .reading ? "Reading" : "Dictation"
        let state = modelStates[capability] ?? .missing
        switch state {
        case .ready:
            return nil
        case .downloading, .verifying, .preparing:
            return "Setting up \(name). See Settings, Models."
        case .missing, .failed:
            return "\(name) is not set up yet. Open Settings, Models."
        }
    }

    private func showModelBlockMessage(_ message: String) {
        cancelTransientMessage()
        modelSettingsMessageActive = message
        send(.setMessage(message))
    }

    private func showPersistentMessage(_ message: String) {
        cancelTransientMessage()
        modelSettingsMessageActive = nil
        send(.setMessage(message))
    }

    private func showTransientMessage(_ message: String) {
        cancelTransientMessage()
        activeTransientMessage = message
        send(.setMessage(message))
        scheduleTransientClear(for: message)
    }

    private func scheduleTransientClear(for message: String) {
        transientMessageTask?.cancel()
        activeTransientMessage = message
        let duration = dependencies.configuration.transientMessageDurationNanoseconds
        transientMessageTask = Task { @MainActor [weak self] in
            if duration > 0 {
                try? await Task.sleep(nanoseconds: duration)
            }
            guard let self, !Task.isCancelled, !self.isQuitting else { return }
            guard self.activeTransientMessage == message else { return }
            self.activeTransientMessage = nil
            self.transientMessageTask = nil
            if self.store.state.message == message {
                if let waiting = self.activeWaitingMessage {
                    self.send(.setMessage(waiting))
                } else if let actionMessage = self.modelSettingsMessageActive {
                    self.send(.setMessage(actionMessage))
                } else {
                    self.send(.setMessage(nil))
                }
            }
        }
    }

    private func cancelTransientMessage() {
        transientMessageTask?.cancel()
        transientMessageTask = nil
        activeTransientMessage = nil
    }

    private func scheduleWaitingMessage(_ message: String, forReadingTask taskID: SpeechTaskID) {
        cancelWaitingMessage()
        let delay = dependencies.configuration.waitingMessageDelayNanoseconds
        waitingMessageTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard let self, !Task.isCancelled, !self.isQuitting else { return }
            guard case .reading(let reading) = self.store.state.activity,
                  reading.taskID == taskID,
                  reading.phase == .loading else { return }
            self.cancelTransientMessage()
            self.activeWaitingMessage = message
            self.send(.setMessage(message))
        }
    }

    private func scheduleWaitingMessage(_ message: String, forDictationTask taskID: SpeechTaskID) {
        cancelWaitingMessage()
        let delay = dependencies.configuration.waitingMessageDelayNanoseconds
        waitingMessageTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard let self, !Task.isCancelled, !self.isQuitting else { return }
            guard case .dictation(let dictation) = self.store.state.activity,
                  dictation.taskID == taskID,
                  dictation.phase == .recording,
                  dictation.elapsedMilliseconds == 0 else { return }
            self.cancelTransientMessage()
            self.activeWaitingMessage = message
            self.send(.setMessage(message))
        }
    }

    private func cancelWaitingMessage() {
        waitingMessageTask?.cancel()
        waitingMessageTask = nil
        clearWaitingMessageIfNeeded()
    }

    private func clearWaitingMessageIfNeeded() {
        guard let waiting = activeWaitingMessage else { return }
        activeWaitingMessage = nil
        if store.state.message == waiting {
            if let transient = activeTransientMessage {
                send(.setMessage(transient))
            } else if let actionMessage = modelSettingsMessageActive {
                send(.setMessage(actionMessage))
            } else {
                send(.setMessage(nil))
            }
        }
    }

    private func pasteFromClipboard(replaceWholeDraft: Bool) {
        let invocationID = store.state.invocation?.id
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await dependencies.clipboard.readText()
            guard store.state.isVisible, store.state.invocation?.id == invocationID else { return }
            switch result {
            case .text(let text):
                if replaceWholeDraft {
                    send(.pasteDraft(text: text))
                } else {
                    send(.pasteAtCursor(text: text))
                }
            case .empty:
                showTransientMessage("Clipboard is empty.")
            case .restricted:
                showPersistentMessage("Allow clipboard access in Settings → Access to paste.")
            }
        }
    }

    private func renderState(_ state: InteractionState) {
        dependencies.capsule.render(state.viewState)
        dependencies.capsule.updateMenu(makeMenuState(prefs: preferences, state: state))
        syncCommandKeys()
    }

    private func refreshMenusAndSettings() {
        let prefs = preferences
        dependencies.settings.refreshPreferences()
        updateShortcutsAndMenus(prefs: prefs)
    }

    private func updateShortcutsAndMenus(prefs: Preferences) {
        let option = prefs.shortcut.rawValue
        let wasAvailable = summonAvailable
        summonAvailable = dependencies.shortcuts.bindSummon(option: option)
        if summonAvailable {
            shortcutRetryTask?.cancel()
            shortcutRetryTask = nil
            if !wasAvailable, store.state.message == Self.shortcutUnavailableMessage {
                send(.setMessage(nil))
            }
        } else {
            send(.setMessage(Self.shortcutUnavailableMessage))
            scheduleShortcutRetry()
        }
        let microphoneReady = dependencies.microphoneKey.status == .active
        let menuState = makeMenuState(prefs: prefs, state: store.state)
        let tooltip = ShellMenuBuilder.statusTooltip(
            summonOption: option,
            summonAvailable: summonAvailable,
            microphoneReady: microphoneReady
        )
        let display = summonAvailable ? CapsuleShortcuts.summonOptions[option] : nil
        dependencies.capsule.updateMenu(menuState)
        dependencies.statusMenu.updateStatusMenu(StatusMenuState(
            summonOption: option,
            summonAvailable: summonAvailable,
            microphoneReady: microphoneReady,
            shortcutDisplay: display,
            tooltip: tooltip,
            capsuleMenu: menuState
        ))
    }

    private func scheduleShortcutRetry() {
        guard shortcutRetryTask == nil, !isQuitting else { return }
        let clock = dependencies.clock
        shortcutRetryTask = Task { @MainActor [weak self] in
            for _ in 0..<Self.shortcutRetryLimit {
                await clock.sleep(nanoseconds: Self.shortcutRetryNanoseconds)
                guard let self, !Task.isCancelled, !self.isQuitting, !self.summonAvailable else { return }
                if self.dependencies.shortcuts.bindSummon(option: self.preferences.shortcut.rawValue) {
                    self.updateShortcutsAndMenus(prefs: self.preferences)
                    return
                }
            }
            self?.shortcutRetryTask = nil
        }
    }

    private func makeMenuState(prefs: Preferences, state: InteractionState) -> ShellMenuState {
        let selectedVoice = prefs.speechLanguage == .spanish ? prefs.spanishReadingVoice : prefs.readingVoice
        return ShellMenuState(
            voices: ReadingVoice.allCases,
            selectedVoice: selectedVoice,
            speedPercent: prefs.readingSpeedPercent,
            language: prefs.speechLanguage,
            textMode: state.expandedTextMode,
            settingsEnabled: true
        )
    }

    private func startPreparedReading(text: String, source: ReadingSource, resume: PendingDraftResume? = nil) {
        switch dependencies.readingPreparation.prepareRequest(text: text, source: source) {
        case .ready(var request):
            if let resume {
                let anchor = ReadingResumeMapper.anchorUTF16(
                    in: resume.filteredText,
                    spokenWordRange: resume.spokenWordRange,
                    elapsedMilliseconds: resume.elapsedMilliseconds,
                    totalMilliseconds: resume.totalMilliseconds
                )
                guard let mapped = ReadingResumeMapper.map(
                    oldText: resume.filteredText,
                    newText: request.text,
                    anchorUTF16: anchor
                ) else {
                    return
                }
                request.resumeFromUTF16 = mapped
                request.resumeElapsedMilliseconds = resume.elapsedMilliseconds
            }
            send(.startReading(request))
        case .message(let message):
            send(.setMessage(message))
        }
    }

    private func syncIdleTimer() {
        let state = store.state
        guard !state.isVisible,
              state.activity == .none,
              !state.keepLoaded,
              let hiddenSince = state.hiddenSinceMilliseconds else {
            dependencies.clock.cancelIdleCheck()
            return
        }
        let now = dependencies.clock.nowMilliseconds
        let elapsed = now >= hiddenSince ? now - hiddenSince : 0
        let remaining = state.idleMilliseconds > elapsed ? state.idleMilliseconds - elapsed : 0
        dependencies.clock.scheduleIdleCheck(afterMilliseconds: remaining + 5) { [weak self] in
            self?.handleIdleTimerFired()
        }
    }

    private static func mapSelection(_ reading: SelectionReading) -> Selection {
        switch reading {
        case .text(let text): return .text(text)
        case .empty: return .empty
        case .permissionMissing: return .permissionRequired
        case .protectedField: return .protectedField
        case .unavailable: return .unavailable
        }
    }

    private static func mapDestination(_ capture: DestinationCapture) -> DictationDestination {
        switch capture {
        case .destination(let destination):
            let label = destination.application.localizedName
                ?? destination.application.bundleIdentifier
                ?? "Original field"
            return .verified(label: label)
        case .none:
            return .none
        case .permissionMissing, .protectedField, .secureInput, .unavailable:
            return .unavailable
        }
    }
}
