import Foundation
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech

public struct ShellMenuItem: Equatable, Sendable {
    public let id: String
    public let title: String
    public let isSelected: Bool
    public let isEnabled: Bool
    public let submenu: [ShellMenuItem]
    public let command: ShellMenuCommand?

    public init(
        id: String,
        title: String,
        isSelected: Bool = false,
        isEnabled: Bool = true,
        submenu: [ShellMenuItem] = [],
        command: ShellMenuCommand? = nil
    ) {
        self.id = id
        self.title = title
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.submenu = submenu
        self.command = command
    }
}

public enum ShellMenuCommand: Equatable, Sendable {
    case voice(ReadingVoice)
    case speed(percent: Int)
    case language(AmapoaniCore.SpeechLanguage)
    case textMode(ExpandedTextMode)
    case settings
}

public struct ShellMenuState: Equatable, Sendable {
    public let voices: [ReadingVoice]
    public let selectedVoice: ReadingVoice
    public let speedPercent: Int
    public let language: AmapoaniCore.SpeechLanguage
    public let textMode: ExpandedTextMode?
    public let settingsEnabled: Bool

    public init(
        voices: [ReadingVoice] = ReadingVoice.allCases,
        selectedVoice: ReadingVoice = .heart,
        speedPercent: Int = 100,
        language: AmapoaniCore.SpeechLanguage = .automatic,
        textMode: ExpandedTextMode? = nil,
        settingsEnabled: Bool = true
    ) {
        self.voices = voices
        self.selectedVoice = selectedVoice
        self.speedPercent = speedPercent
        self.language = language
        self.textMode = textMode
        self.settingsEnabled = settingsEnabled
    }
}

public struct StatusMenuState: Equatable, Sendable {
    public let summonOption: Int
    public let summonAvailable: Bool
    public let microphoneReady: Bool
    public let shortcutDisplay: String?
    public let tooltip: String
    public let capsuleMenu: ShellMenuState

    public init(
        summonOption: Int,
        summonAvailable: Bool,
        microphoneReady: Bool,
        shortcutDisplay: String?,
        tooltip: String,
        capsuleMenu: ShellMenuState
    ) {
        self.summonOption = summonOption
        self.summonAvailable = summonAvailable
        self.microphoneReady = microphoneReady
        self.shortcutDisplay = shortcutDisplay
        self.tooltip = tooltip
        self.capsuleMenu = capsuleMenu
    }
}

public protocol SpeechWorkerControlling: AnyObject {
    @MainActor func unload(reading: Bool, dictation: Bool)
    @MainActor func resetFailure(for role: SpeechWorkerRole) async
}

extension SpeechWorkerControlling {
    @MainActor public func resetFailure(for role: SpeechWorkerRole) async {}
}

@MainActor
public protocol ShellClipboard: AnyObject {
    func readText() async -> ClipboardTextResult
    func copyText(_ text: String) async -> ClipboardWriteResult
}

@MainActor
public protocol ShellSelection: AnyObject {
    func readSelection() async -> SelectionReading
    func captureDestination() async -> DestinationCapture
    func captureDestination(for invocationID: InvocationID) async -> DestinationCapture
    func endInvocation()
    func endInvocation(_ invocationID: InvocationID)
}

extension ShellSelection {
    public func captureDestination(for invocationID: InvocationID) async -> DestinationCapture {
        await captureDestination()
    }
    public func endInvocation() {}
    public func endInvocation(_ invocationID: InvocationID) {
        endInvocation()
    }
}

@MainActor
public protocol ShellShortcuts: AnyObject {
    func setHandlers(
        summon: @escaping @MainActor @Sendable () -> Void,
        microphone: @escaping @MainActor @Sendable () -> Void
    )
    func bindSummon(option: Int) -> Bool
    func bindMicrophone(_ enabled: Bool) -> Bool
    func setCommandHandlers(
        command: @escaping @MainActor @Sendable (CapsuleCommand) -> Void,
        layoutChanged: @escaping @MainActor @Sendable () -> Void
    )
    func bindCommand(_ command: CapsuleCommand, key: String, modifier: CapsuleModifier) -> Bool
    func unbindCommand(_ command: CapsuleCommand)
    func setEscapeHandler(_ handler: @escaping @MainActor @Sendable () -> Void)
    func bindEscape() -> Bool
    func unbindEscape()
    func unbindAll()
}

extension ShellShortcuts {
    public func setCommandHandlers(
        command: @escaping @MainActor @Sendable (CapsuleCommand) -> Void,
        layoutChanged: @escaping @MainActor @Sendable () -> Void
    ) {}
    public func bindCommand(_ command: CapsuleCommand, key: String, modifier: CapsuleModifier) -> Bool { true }
    public func unbindCommand(_ command: CapsuleCommand) {}
    public func setEscapeHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {}
    public func bindEscape() -> Bool { true }
    public func unbindEscape() {}
}

@MainActor
public protocol ShellMicrophoneKey: AnyObject {
    var status: MicrophoneKey.Status { get }
    func configure(_ enabled: Bool) async -> MicrophoneKey.Status
    func releaseOnQuit()
}

@MainActor
public protocol ShellClock: AnyObject {
    var nowMilliseconds: UInt64 { get }
    func scheduleIdleCheck(
        afterMilliseconds delay: UInt64,
        action: @escaping @MainActor @Sendable () -> Void
    )
    func cancelIdleCheck()
    func sleep(nanoseconds: UInt64) async
}

extension ShellClock {
    public func sleep(nanoseconds: UInt64) async {
        try? await Task.sleep(nanoseconds: nanoseconds)
    }
}

@MainActor
public protocol SettingsPresenting: AnyObject {
    func show(openModels: Bool)
    func updateMicrophoneKeyStatus(_ status: MicrophoneKey.Status)
    func refreshPreferences()
    func stopVoicePreview()
    func cancelMicrophoneCheck()
    var isMicrophoneCheckRunning: Bool { get }
}

extension SettingsPresenting {
    public func stopVoicePreview() {}
    public func cancelMicrophoneCheck() {}
    public var isMicrophoneCheckRunning: Bool { false }
}

@MainActor
public protocol CapsulePresenting: AnyObject {
    var isKeyWindow: Bool { get }
    var isPanelVisible: Bool? { get }
    var userMoveCount: UInt64 { get }
    func render(_ state: CapsuleViewState)
    func updateMenu(_ menu: ShellMenuState)
    func show(place: Bool)
    func hide()
    func releaseKeyboard()
    func focusPanel()
    func focusEditorIfEditable()
    func applyAppearance(_ appearance: AppearancePreference)
    func refreshBrandIcon()
    func resetPosition()
    func refreshPlacementPreferences()
    func setGlobalCommands(_ commands: Set<CapsuleCommand>)
    func setGlobalEscape(_ isBound: Bool)
    func commitComposition()
}

extension CapsulePresenting {
    public var isPanelVisible: Bool? { nil }
    public var userMoveCount: UInt64 { 0 }
    public func releaseKeyboard() {}
    public func focusPanel() {}
    public func refreshPlacementPreferences() {}
    public func setGlobalCommands(_ commands: Set<CapsuleCommand>) {}
    public func setGlobalEscape(_ isBound: Bool) {}
    public func commitComposition() {}
}

@MainActor
public protocol CommandKeyPassing: AnyObject {
    func passCommandKey(_ keyCode: UInt16, modifiers: CapsuleModifiers) async
}

@MainActor
public protocol StatusMenuPresenting: AnyObject {
    func updateStatusMenu(_ state: StatusMenuState)
}

@MainActor
public protocol AppTerminating: AnyObject {
    func terminate()
}

public protocol LaunchHandoffBackend: AnyObject {
    func hasLegacyInstance() -> Bool
    func openLegacyInstance() -> Bool
    func createLocalPort(onReopen: @escaping @Sendable () -> Void) -> Bool
    func sendReopenToRemote() -> Bool
    func sleep(forMilliseconds milliseconds: UInt64)
    func invalidateLocalPort()
}

public enum CapsuleFocusPolicy: String, Equatable, Sendable {
    case editingOnly
    case afterShortcut
}

public struct AppShellConfiguration: Equatable, Sendable {
    public let bundleIdentifier: String
    public let hasInstalledAppRunning: Bool
    public let modelsReady: Bool
    public let focusPolicy: CapsuleFocusPolicy
    public let waitingMessageDelayNanoseconds: UInt64
    public let transientMessageDurationNanoseconds: UInt64

    public init(
        bundleIdentifier: String = "local.ahampo.capsule",
        hasInstalledAppRunning: Bool = false,
        modelsReady: Bool = true,
        focusPolicy: CapsuleFocusPolicy = .afterShortcut,
        waitingMessageDelayNanoseconds: UInt64 = 600_000_000,
        transientMessageDurationNanoseconds: UInt64 = 4_000_000_000
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.hasInstalledAppRunning = hasInstalledAppRunning
        self.modelsReady = modelsReady
        self.focusPolicy = focusPolicy
        self.waitingMessageDelayNanoseconds = waitingMessageDelayNanoseconds
        self.transientMessageDurationNanoseconds = transientMessageDurationNanoseconds
    }

    public var isPreviewBesideInstalledApp: Bool {
        bundleIdentifier == "local.ahampo.preview" && hasInstalledAppRunning
    }
}

public struct AppShellDependencies {
    public let reading: any ReadingCoordinating
    public let readingPreparation: any ReadingRequestPreparing
    public let dictation: any DictationCoordinating
    public let workers: any SpeechWorkerControlling
    public let clipboard: any ShellClipboard
    public let selection: any ShellSelection
    public let shortcuts: any ShellShortcuts
    public let microphoneKey: any ShellMicrophoneKey
    public let clock: any ShellClock
    public let settings: any SettingsPresenting
    public let capsule: any CapsulePresenting
    public let statusMenu: any StatusMenuPresenting
    public let terminator: any AppTerminating
    public let defaults: UserDefaults
    public let configuration: AppShellConfiguration
    public let modelLibrary: (any ModelLibraryControlling)?
    public let commandKeyPassing: (any CommandKeyPassing)?
    public let readingSound: (any ReadingSoundPlaying)?

    public init(
        reading: any ReadingCoordinating,
        readingPreparation: any ReadingRequestPreparing,
        dictation: any DictationCoordinating,
        workers: any SpeechWorkerControlling,
        clipboard: any ShellClipboard,
        selection: any ShellSelection,
        shortcuts: any ShellShortcuts,
        microphoneKey: any ShellMicrophoneKey,
        clock: any ShellClock,
        settings: any SettingsPresenting,
        capsule: any CapsulePresenting,
        statusMenu: any StatusMenuPresenting,
        terminator: any AppTerminating,
        defaults: UserDefaults,
        configuration: AppShellConfiguration = AppShellConfiguration(),
        modelLibrary: (any ModelLibraryControlling)? = nil,
        commandKeyPassing: (any CommandKeyPassing)? = nil,
        readingSound: (any ReadingSoundPlaying)? = nil
    ) {
        self.reading = reading
        self.readingPreparation = readingPreparation
        self.dictation = dictation
        self.workers = workers
        self.clipboard = clipboard
        self.selection = selection
        self.shortcuts = shortcuts
        self.microphoneKey = microphoneKey
        self.clock = clock
        self.settings = settings
        self.capsule = capsule
        self.statusMenu = statusMenu
        self.terminator = terminator
        self.defaults = defaults
        self.configuration = configuration
        self.modelLibrary = modelLibrary
        self.commandKeyPassing = commandKeyPassing
        self.readingSound = readingSound
    }
}

@MainActor
public final class ConfiguredReadingRequestPreparer: ReadingRequestPreparing {
    private let defaults: UserDefaults
    private let preparer: ReadingRequestPreparer

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preparer = ReadingRequestPreparer(settings: { ReadingSettings.load(from: defaults) })
    }

    public func prepareRequest(text: String, source: ReadingSource) -> ReadingPreparation {
        let language = Preferences(defaults: defaults).speechLanguage
        return preparer.prepareRequest(
            text: text,
            source: source,
            language: language,
            voice: nil,
            speedPercent: nil,
            maxDurationMilliseconds: nil
        )
    }
}
