import Foundation
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
@testable import AmapoaniFeatures

@MainActor
final class FakeReadingCoordinator: ReadingCoordinating {
    var onEvent: ((ReadingCoordinatorEvent) -> Void)?
    var started: [ReadingStart] = []
    var paused: [SpeechTaskID] = []
    var resumed: [SpeechTaskID] = []
    var stopped: [SpeechTaskID] = []
    var seeks: [(taskID: SpeechTaskID, milliseconds: UInt64)] = []
    var speeds: [(taskID: SpeechTaskID, percent: Int)] = []

    func start(_ start: ReadingStart) {
        started.append(start)
    }

    func pause(taskID: SpeechTaskID) {
        paused.append(taskID)
    }

    func resume(taskID: SpeechTaskID) {
        resumed.append(taskID)
    }

    func stop(taskID: SpeechTaskID) {
        stopped.append(taskID)
    }

    func seek(taskID: SpeechTaskID, toMilliseconds: UInt64) {
        seeks.append((taskID, toMilliseconds))
    }

    func setSpeed(taskID: SpeechTaskID, percent: Int) {
        speeds.append((taskID, percent))
    }

    func emit(_ event: ReadingCoordinatorEvent) {
        onEvent?(event)
    }
}

@MainActor
final class FakeDictationCoordinator: DictationCoordinating {
    var onEvent: ((DictationCoordinatorEvent) -> Void)?
    var started: [DictationStart] = []
    var paused: [SpeechTaskID] = []
    var resumed: [SpeechTaskID] = []
    var finished: [SpeechTaskID] = []
    var cancelled: [SpeechTaskID] = []
    var retried: [SpeechTaskID] = []
    var discarded: [SpeechTaskID] = []
    var delivered: [(taskID: SpeechTaskID, text: String)] = []

    func start(_ start: DictationStart) {
        started.append(start)
    }

    func pause(taskID: SpeechTaskID) {
        paused.append(taskID)
    }

    func resume(taskID: SpeechTaskID) {
        resumed.append(taskID)
    }

    func finish(taskID: SpeechTaskID) {
        finished.append(taskID)
    }

    func cancel(taskID: SpeechTaskID) {
        cancelled.append(taskID)
    }

    func retry(taskID: SpeechTaskID) {
        retried.append(taskID)
    }

    func discard(taskID: SpeechTaskID) {
        discarded.append(taskID)
    }

    func deliver(taskID: SpeechTaskID, text: String) {
        delivered.append((taskID, text))
    }

    func emit(_ event: DictationCoordinatorEvent) {
        onEvent?(event)
    }
}

@MainActor
final class FakeSpeechWorkers: SpeechWorkerControlling {
    var unloadCalls: [(reading: Bool, dictation: Bool)] = []
    var resetCalls: [SpeechWorkerRole] = []

    func unload(reading: Bool, dictation: Bool) {
        unloadCalls.append((reading, dictation))
    }

    func resetFailure(for role: SpeechWorkerRole) async {
        resetCalls.append(role)
    }
}

@MainActor
final class FakeShellClipboard: ShellClipboard {
    var readResult: ClipboardTextResult = .empty
    var copyResult: ClipboardWriteResult = .copied
    var readCount = 0
    var copiedTexts: [String] = []
    var readHook: (() async -> ClipboardTextResult)?
    var copyHook: ((String) async -> ClipboardWriteResult)?

    func readText() async -> ClipboardTextResult {
        readCount += 1
        if let readHook { return await readHook() }
        return readResult
    }

    func copyText(_ text: String) async -> ClipboardWriteResult {
        copiedTexts.append(text)
        if let copyHook { return await copyHook(text) }
        return copyResult
    }
}

@MainActor
final class FakeShellSelection: ShellSelection {
    var selectionResult: SelectionReading = .empty
    var destinationResult: DestinationCapture = .none
    var selectionReadCount = 0
    var destinationCaptureCount = 0
    var endInvocationCount = 0
    var selectionHook: (() async -> SelectionReading)?
    var destinationHook: (() async -> DestinationCapture)?

    func readSelection() async -> SelectionReading {
        selectionReadCount += 1
        if let selectionHook { return await selectionHook() }
        return selectionResult
    }

    func captureDestination() async -> DestinationCapture {
        destinationCaptureCount += 1
        if let destinationHook { return await destinationHook() }
        return destinationResult
    }

    func endInvocation() {
        endInvocationCount += 1
    }
}

@MainActor
final class FakeShellShortcuts: ShellShortcuts {
    var summonHandler: (@MainActor @Sendable () -> Void)?
    var microphoneHandler: (@MainActor @Sendable () -> Void)?
    var bindSummonResult = true
    var bindMicrophoneResult = true
    var boundSummonOptions: [Int] = []
    var boundMicrophoneStates: [Bool] = []
    var unbindAllCount = 0

    func setHandlers(
        summon: @escaping @MainActor @Sendable () -> Void,
        microphone: @escaping @MainActor @Sendable () -> Void
    ) {
        summonHandler = summon
        microphoneHandler = microphone
    }

    func bindSummon(option: Int) -> Bool {
        boundSummonOptions.append(option)
        return bindSummonResult
    }

    func bindMicrophone(_ enabled: Bool) -> Bool {
        boundMicrophoneStates.append(enabled)
        return bindMicrophoneResult
    }

    func unbindAll() {
        unbindAllCount += 1
    }
}

@MainActor
final class FakeShellMicrophoneKey: ShellMicrophoneKey {
    var status: MicrophoneKey.Status = .off
    var configureResult: MicrophoneKey.Status = .active
    var configureCalls: [Bool] = []
    var configureHook: ((Bool) async -> MicrophoneKey.Status)?
    var releaseOnQuitCount = 0

    func configure(_ enabled: Bool) async -> MicrophoneKey.Status {
        configureCalls.append(enabled)
        status = .checking
        if let configureHook {
            let result = await configureHook(enabled)
            status = result
            return result
        }
        let result = enabled ? configureResult : .off
        status = result
        return result
    }

    func releaseOnQuit() {
        releaseOnQuitCount += 1
        status = .off
    }
}

@MainActor
final class FakeShellClock: ShellClock {
    var nowMilliseconds: UInt64 = 1_000
    var scheduledDelay: UInt64?
    var scheduledAction: (@MainActor @Sendable () -> Void)?
    var scheduleCount = 0
    var cancelCount = 0

    func scheduleIdleCheck(
        afterMilliseconds delay: UInt64,
        action: @escaping @MainActor @Sendable () -> Void
    ) {
        scheduleCount += 1
        scheduledDelay = delay
        scheduledAction = action
    }

    func cancelIdleCheck() {
        cancelCount += 1
        scheduledDelay = nil
        scheduledAction = nil
    }

    func advance(byMilliseconds delta: UInt64) {
        nowMilliseconds += delta
    }

    func fireScheduled() {
        let action = scheduledAction
        scheduledDelay = nil
        scheduledAction = nil
        action?()
    }
}

@MainActor
final class FakeSettingsPresenter: SettingsPresenting {
    var showCalls: [Bool] = []
    var microphoneStatuses: [MicrophoneKey.Status] = []
    var refreshCount = 0

    func show(openModels: Bool) {
        showCalls.append(openModels)
    }

    func updateMicrophoneKeyStatus(_ status: MicrophoneKey.Status) {
        microphoneStatuses.append(status)
    }

    func refreshPreferences() {
        refreshCount += 1
    }
}

@MainActor
final class FakeCapsulePresenter: CapsulePresenting {
    var isKeyWindow = false
    var renderedStates: [CapsuleViewState] = []
    var updatedMenus: [ShellMenuState] = []
    var showCalls: [Bool] = []
    var hideCount = 0
    var focusPanelCount = 0
    var focusCount = 0
    var appearances: [AppearancePreference] = []
    var refreshBrandIconCount = 0
    var resetPositionCount = 0
    var onAppearanceChanged: (() -> Void)?
    private var systemIsDark: Bool?

    func render(_ state: CapsuleViewState) {
        renderedStates.append(state)
    }

    func updateMenu(_ menu: ShellMenuState) {
        updatedMenus.append(menu)
    }

    func show(place: Bool) {
        showCalls.append(place)
    }

    func hide() {
        hideCount += 1
    }

    func focusPanel() {
        focusPanelCount += 1
    }

    func focusEditorIfEditable() {
        focusCount += 1
    }

    func applyAppearance(_ appearance: AppearancePreference) {
        appearances.append(appearance)
    }

    func refreshBrandIcon() {
        refreshBrandIconCount += 1
        if refreshBrandIconCount > 100 {
            preconditionFailure("refreshBrandIcon recursed")
        }
    }

    func simulateSystemAppearanceChange(isDark: Bool) {
        guard systemIsDark != isDark else { return }
        systemIsDark = isDark
        onAppearanceChanged?()
    }

    func resetPosition() {
        resetPositionCount += 1
    }
}

@MainActor
final class FakeStatusMenuPresenter: StatusMenuPresenting {
    var states: [StatusMenuState] = []

    func updateStatusMenu(_ state: StatusMenuState) {
        states.append(state)
    }
}

@MainActor
final class FakeAppTerminator: AppTerminating {
    var terminateCount = 0

    func terminate() {
        terminateCount += 1
    }
}

final class FakeLaunchHandoffBackend: LaunchHandoffBackend {
    var legacyPresent = false
    var legacyOpenSucceeds = true
    var openLegacyCount = 0
    var createPortResults: [Bool] = [true]
    var createPortCount = 0
    var sendRemoteResults: [Bool] = [false]
    var sendRemoteCount = 0
    var sleeps: [UInt64] = []
    var invalidateCount = 0
    var reopenCallback: (@Sendable () -> Void)?

    func hasLegacyInstance() -> Bool {
        legacyPresent
    }

    func openLegacyInstance() -> Bool {
        openLegacyCount += 1
        return legacyOpenSucceeds
    }

    func createLocalPort(onReopen: @escaping @Sendable () -> Void) -> Bool {
        createPortCount += 1
        let index = min(createPortCount - 1, max(0, createPortResults.count - 1))
        let ok = createPortResults.isEmpty ? false : createPortResults[index]
        if ok { reopenCallback = onReopen }
        return ok
    }

    func sendReopenToRemote() -> Bool {
        sendRemoteCount += 1
        let index = min(sendRemoteCount - 1, max(0, sendRemoteResults.count - 1))
        return sendRemoteResults.isEmpty ? false : sendRemoteResults[index]
    }

    func sleep(forMilliseconds milliseconds: UInt64) {
        sleeps.append(milliseconds)
    }

    func invalidateLocalPort() {
        invalidateCount += 1
        reopenCallback = nil
    }
}

@MainActor
final class ShellHarness {
    let reading = FakeReadingCoordinator()
    let dictation = FakeDictationCoordinator()
    let workers = FakeSpeechWorkers()
    let clipboard = FakeShellClipboard()
    let selection = FakeShellSelection()
    let shortcuts = FakeShellShortcuts()
    let microphoneKey = FakeShellMicrophoneKey()
    let clock = FakeShellClock()
    let settings = FakeSettingsPresenter()
    let capsule = FakeCapsulePresenter()
    let statusMenu = FakeStatusMenuPresenter()
    let terminator = FakeAppTerminator()
    let suiteName: String
    let defaults: UserDefaults
    let store: InteractionStore
    let shell: AppShell

    init(
        configuration: AppShellConfiguration = AppShellConfiguration(),
        reading: (any ReadingCoordinating)? = nil,
        readingPreparation: (any ReadingRequestPreparing)? = nil,
        defaults providedDefaults: UserDefaults? = nil
    ) {
        if let providedDefaults {
            suiteName = ""
            defaults = providedDefaults
        } else {
            suiteName = "local.ahampo.tests.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
        }
        store = InteractionStore()
        let preferencesDefaults = defaults
        let readingCoordinator = reading ?? self.reading
        let preparer = readingPreparation ?? ReadingRequestPreparer(
            settings: { ReadingSettings.load(from: preferencesDefaults) })
        let dependencies = AppShellDependencies(
            reading: readingCoordinator,
            readingPreparation: preparer,
            dictation: dictation,
            workers: workers,
            clipboard: clipboard,
            selection: selection,
            shortcuts: shortcuts,
            microphoneKey: microphoneKey,
            clock: clock,
            settings: settings,
            capsule: capsule,
            statusMenu: statusMenu,
            terminator: terminator,
            defaults: defaults,
            configuration: configuration
        )
        shell = AppShell(store: store, dependencies: dependencies)
    }

    deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    func waitUntil(
        timeoutMilliseconds: Int = 1_000,
        _ condition: () -> Bool
    ) async {
        let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
        while !condition() && ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    static func verifiedDestination(label: String = "Notes") -> Destination {
        let app = DesktopApplication(
            processIdentifier: 4242,
            bundleIdentifier: "com.apple.Notes",
            localizedName: label,
            bundleURL: nil
        )
        return Destination(
            application: app,
            window: AccessibilityElement(1),
            field: AccessibilityElement(2),
            contents: "",
            range: TextRange(location: 0, length: 0),
            insertion: .accessibility
        )
    }
}
