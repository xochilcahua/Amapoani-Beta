import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
import Foundation

@MainActor
public protocol SettingsVoicePreviewing: AnyObject {
    func preview(voice: ReadingVoice) -> String?
    func stop()
}

@MainActor
public protocol SettingsAccessChecking: AnyObject {
    var isAccessibilityAllowed: Bool { get }
    func requestAccessibility()
    var isClipboardAccessSupported: Bool { get }
    var isClipboardAccessAllowed: Bool { get }
    func requestClipboardAccess()
}

@MainActor
public protocol SettingsMicrophoneChecking: AnyObject {
    func start(update: @escaping @MainActor @Sendable (String) -> Void)
    func cancel()
}

@MainActor
public protocol SettingsSystemActions: AnyObject {
    var appBundlePath: String { get }
    func revealAppInFinder()
    func openMicrophoneKeyHelp()
    func chooseFolder(initialURL: URL?, prompt: String) -> URL?
}

public protocol SettingsModelPreparationProviding: Sendable {
    func preparer(for capability: ModelCapability) -> ModelPreparer
}

@MainActor
public protocol SettingsModelChangeGuard: AnyObject {
    func canModifyModels() -> Bool
    func willModifyModel(_ capability: ModelCapability?)
    func prepareForModelChange(_ capability: ModelCapability?) async
    func reconfigureModelFolder(_ url: URL) async
}

extension SettingsModelChangeGuard {
    public func prepareForModelChange(_ capability: ModelCapability?) async {
        willModifyModel(capability)
    }

    public func reconfigureModelFolder(_ url: URL) async {
        await prepareForModelChange(nil)
    }
}

public enum SettingsPreferencesChange: Equatable, Sendable {
    case preferences
    case position
    case shortcuts
    case skipList
    case modelFolder
    case searchLocations
}

public struct SettingsModelSnapshot: Equatable, Sendable {
    public let capability: ModelCapability
    public let state: ModelState
    public let diskUsageBytes: Int64
    public let expectedBytes: Int64
    public let folderPath: String
    public let notice: String?
    public let preparedBuild: String?
    public let canResume: Bool

    public init(
        capability: ModelCapability,
        state: ModelState,
        diskUsageBytes: Int64,
        expectedBytes: Int64,
        folderPath: String,
        notice: String? = nil,
        preparedBuild: String? = nil,
        canResume: Bool = false
    ) {
        self.capability = capability
        self.state = state
        self.diskUsageBytes = max(0, diskUsageBytes)
        self.expectedBytes = max(0, expectedBytes)
        self.folderPath = folderPath
        self.notice = notice
        self.preparedBuild = preparedBuild
        self.canResume = canResume
    }
}

public struct SettingsControllerSnapshot: Equatable, Sendable {
    public let sharedFolderPath: String
    public let searchPaths: [String]
    public let models: [SettingsModelSnapshot]
    public let statusMessage: String
    public let isRefreshing: Bool
    public let allowModelChanges: Bool
    public let microphoneKeyStatus: MicrophoneKey.Status
    public let accessibilityAllowed: Bool
    public let clipboardAllowed: Bool
    public let clipboardSupported: Bool
    public let appBundlePath: String
    public let microphoneCheckMessage: String
    public let isMicrophoneCheckRunning: Bool
    public let voicePreviewMessage: String
    public let playingVoice: ReadingVoice?

    public init(
        sharedFolderPath: String,
        searchPaths: [String],
        models: [SettingsModelSnapshot],
        statusMessage: String,
        isRefreshing: Bool,
        allowModelChanges: Bool,
        microphoneKeyStatus: MicrophoneKey.Status,
        accessibilityAllowed: Bool,
        clipboardAllowed: Bool,
        clipboardSupported: Bool,
        appBundlePath: String,
        microphoneCheckMessage: String,
        isMicrophoneCheckRunning: Bool,
        voicePreviewMessage: String,
        playingVoice: ReadingVoice?
    ) {
        self.sharedFolderPath = sharedFolderPath
        self.searchPaths = searchPaths
        self.models = models
        self.statusMessage = statusMessage
        self.isRefreshing = isRefreshing
        self.allowModelChanges = allowModelChanges
        self.microphoneKeyStatus = microphoneKeyStatus
        self.accessibilityAllowed = accessibilityAllowed
        self.clipboardAllowed = clipboardAllowed
        self.clipboardSupported = clipboardSupported
        self.appBundlePath = appBundlePath
        self.microphoneCheckMessage = microphoneCheckMessage
        self.isMicrophoneCheckRunning = isMicrophoneCheckRunning
        self.voicePreviewMessage = voicePreviewMessage
        self.playingVoice = playingVoice
    }
}
