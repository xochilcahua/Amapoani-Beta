import AmapoaniCore
import AmapoaniDesktop
import AmapoaniSpeech
import Foundation

@MainActor
public final class SettingsController: SettingsPresenting {
    public let defaults: UserDefaults
    public let modelLibrary: any ModelLibraryControlling
    public let preparation: any SettingsModelPreparationProviding
    public let changeGuard: any SettingsModelChangeGuard
    public var voicePreview: (any SettingsVoicePreviewing)?
    public var access: (any SettingsAccessChecking)?
    public var microphoneCheck: (any SettingsMicrophoneChecking)?
    public var systemActions: (any SettingsSystemActions)?

    public var onPreferencesChanged: ((SettingsPreferencesChange) -> Void)?
    public var onSnapshotChanged: ((SettingsControllerSnapshot) -> Void)?
    public var onShowRequested: ((Bool) -> Void)?
    public var onRefreshPreferencesRequested: (() -> Void)?

    private var modelStates: [ModelCapability: ModelState] = [:]
    private var modelDiskUsage: [ModelCapability: Int64] = [:]
    private var modelNotices: [ModelCapability: String] = [:]
    private var modelBuilds: [ModelCapability: String] = [:]
    private var pausedCapabilities: Set<ModelCapability> = []
    private var activeTasks: [ModelCapability: Task<Void, Never>] = [:]
    private var updateStreamTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var isRefreshing = false
    private var statusMessage = ""
    private var microphoneKeyStatus: MicrophoneKey.Status = .off
    private var microphoneCheckMessage = ""
    public private(set) var isMicrophoneCheckRunning = false
    private var voicePreviewMessage = ""
    private var playingVoice: ReadingVoice?

    public init(
        defaults: UserDefaults = .standard,
        modelLibrary: any ModelLibraryControlling,
        preparation: any SettingsModelPreparationProviding,
        changeGuard: any SettingsModelChangeGuard,
        voicePreview: (any SettingsVoicePreviewing)? = nil,
        access: (any SettingsAccessChecking)? = nil,
        microphoneCheck: (any SettingsMicrophoneChecking)? = nil,
        systemActions: (any SettingsSystemActions)? = nil
    ) {
        self.defaults = defaults
        self.modelLibrary = modelLibrary
        self.preparation = preparation
        self.changeGuard = changeGuard
        self.voicePreview = voicePreview
        self.access = access
        self.microphoneCheck = microphoneCheck
        self.systemActions = systemActions
        for capability in ModelCapability.allCases {
            modelStates[capability] = .missing
            modelDiskUsage[capability] = 0
        }
    }

    public var snapshot: SettingsControllerSnapshot {
        let prefs = Preferences(defaults: defaults)
        let rows = ModelCapability.allCases.map { capability in
            let state = modelStates[capability] ?? .missing
            return SettingsModelSnapshot(
                capability: capability,
                state: state,
                diskUsageBytes: modelDiskUsage[capability] ?? 0,
                expectedBytes: Self.expectedCatalogBytes(for: capability),
                folderPath: modelLibrary.assetDirectory(for: capability).path,
                notice: modelNotices[capability],
                preparedBuild: modelBuilds[capability],
                canResume: isResumable(capability: capability, state: state)
            )
        }
        let effectiveMicrophoneKeyStatus: MicrophoneKey.Status
        if !prefs.microphoneKeyShortcut && microphoneKeyStatus == .active {
            effectiveMicrophoneKeyStatus = .off
        } else {
            effectiveMicrophoneKeyStatus = microphoneKeyStatus
        }
        return SettingsControllerSnapshot(
            sharedFolderPath: prefs.modelFolder,
            searchPaths: prefs.modelSearchLocations,
            models: rows,
            statusMessage: statusMessage,
            isRefreshing: isRefreshing,
            allowModelChanges: changeGuard.canModifyModels(),
            microphoneKeyStatus: effectiveMicrophoneKeyStatus,
            accessibilityAllowed: access?.isAccessibilityAllowed ?? false,
            clipboardAllowed: access?.isClipboardAccessAllowed ?? false,
            clipboardSupported: access?.isClipboardAccessSupported ?? false,
            appBundlePath: systemActions?.appBundlePath ?? "",
            microphoneCheckMessage: microphoneCheckMessage,
            isMicrophoneCheckRunning: isMicrophoneCheckRunning,
            voicePreviewMessage: voicePreviewMessage,
            playingVoice: playingVoice
        )
    }

    public static func expectedCatalogBytes(for capability: ModelCapability) -> Int64 {
        switch capability {
        case .reading:
            return ModelCatalog.reading.totalBytes
        case .dictation:
            return ModelCatalog.dictation.totalBytes
        }
    }

    public func startObservingModels() {
        guard updateStreamTask == nil else { return }
        let library = modelLibrary
        updateStreamTask = Task { [weak self] in
            let stream = await library.updates()
            for await (capability, state) in stream {
                guard !Task.isCancelled else { break }
                await self?.applyModelUpdate(capability: capability, state: state)
            }
        }
    }

    public func stop() {
        updateStreamTask?.cancel()
        updateStreamTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        voicePreview?.stop()
        playingVoice = nil
        if isMicrophoneCheckRunning {
            microphoneCheck?.cancel()
            isMicrophoneCheckRunning = false
        }
    }

    public func show(openModels: Bool) {
        startObservingModels()
        onShowRequested?(openModels)
        emitSnapshot()
        scheduleModelRefresh()
    }

    public func updateMicrophoneKeyStatus(_ status: MicrophoneKey.Status) {
        microphoneKeyStatus = status
        emitSnapshot()
    }

    public func refreshPreferences() {
        onRefreshPreferencesRequested?()
        emitSnapshot()
    }

    public func scheduleModelRefresh() {
        guard refreshTask == nil else { return }
        isRefreshing = true
        emitSnapshot()
        refreshTask = Task { [weak self] in
            await self?.refreshModelsNow()
            self?.finishRefresh()
        }
    }

    public func refreshModelsNow() async {
        let library = modelLibrary
        for capability in ModelCapability.allCases {
            let state = await library.refresh(capability)
            let usage = await library.diskUsage(for: capability)
            let notice = await library.notice(for: capability)
            let build = await library.preparedBuild(for: capability)
            modelStates[capability] = state
            modelDiskUsage[capability] = usage
            modelNotices[capability] = notice
            modelBuilds[capability] = build
        }
        emitSnapshot()
    }

    public func startSetup(for capability: ModelCapability) {
        guard activeTasks[capability] == nil else { return }
        guard changeGuard.canModifyModels() else {
            statusMessage = "Finish the current speech task before setting up a model."
            emitSnapshot()
            return
        }
        statusMessage = ""
        pausedCapabilities.remove(capability)
        let library = modelLibrary
        let preparer = preparation.preparer(for: capability)
        activeTasks[capability] = Task { [weak self] in
            do {
                let result = try await library.prepare(capability, using: preparer)
                await self?.finishSetup(capability: capability, state: result, error: nil)
            } catch is CancellationError {
                await self?.finishSetupCancelled(capability: capability)
            } catch {
                await self?.finishSetup(capability: capability, state: nil, error: error)
            }
        }
        emitSnapshot()
    }

    public func pauseOrCancel(for capability: ModelCapability) {
        guard let task = activeTasks[capability] else { return }
        if case .downloading = modelStates[capability] {
            pausedCapabilities.insert(capability)
        }
        task.cancel()
        emitSnapshot()
    }

    public func resume(for capability: ModelCapability) {
        startSetup(for: capability)
    }

    public func removeModel(_ capability: ModelCapability) async {
        guard activeTasks[capability] == nil else {
            statusMessage = "Pause or cancel setup before removing \(capability.label)."
            emitSnapshot()
            return
        }
        guard changeGuard.canModifyModels() else {
            statusMessage = "Finish the current speech task before removing \(capability.label)."
            emitSnapshot()
            return
        }
        await changeGuard.prepareForModelChange(capability)
        do {
            try await modelLibrary.remove(capability)
            pausedCapabilities.remove(capability)
            modelStates[capability] = .missing
            modelDiskUsage[capability] = 0
            modelBuilds[capability] = nil
            modelNotices[capability] = nil
            statusMessage = "\(capability.label) was removed."
        } catch {
            statusMessage = error.localizedDescription
        }
        emitSnapshot()
    }

    public func setSharedFolder(_ url: URL) async {
        guard activeTasks.isEmpty, changeGuard.canModifyModels() else {
            statusMessage = "Finish the speech task or setup before changing folders."
            emitSnapshot()
            return
        }
        SettingsFolderPreferences.setSharedFolder(url, in: defaults)
        statusMessage = ""
        await changeGuard.reconfigureModelFolder(url)
        await refreshModelsNow()
        onPreferencesChanged?(.modelFolder)
    }

    public func addSearchLocation(_ url: URL) async {
        guard activeTasks.isEmpty, changeGuard.canModifyModels() else {
            statusMessage = "Finish the speech task or setup before changing folders."
            emitSnapshot()
            return
        }
        let paths = SettingsFolderPreferences.addSearchLocation(url, in: defaults)
        await changeGuard.prepareForModelChange(nil)
        await modelLibrary.updateSearchLocations(paths.map { URL(fileURLWithPath: $0, isDirectory: true) })
        statusMessage = ""
        onPreferencesChanged?(.searchLocations)
        await refreshModelsNow()
    }

    public func removeSearchLocation(_ path: String) async {
        guard activeTasks.isEmpty, changeGuard.canModifyModels() else {
            statusMessage = "Finish the speech task or setup before changing folders."
            emitSnapshot()
            return
        }
        let paths = SettingsFolderPreferences.removeSearchLocation(path, in: defaults)
        await changeGuard.prepareForModelChange(nil)
        await modelLibrary.updateSearchLocations(paths.map { URL(fileURLWithPath: $0, isDirectory: true) })
        statusMessage = ""
        onPreferencesChanged?(.searchLocations)
        await refreshModelsNow()
    }

    public func previewVoice(_ voice: ReadingVoice) -> String? {
        guard let voicePreview else {
            voicePreviewMessage = "Voice samples are not connected yet."
            playingVoice = nil
            emitSnapshot()
            return voicePreviewMessage
        }
        playingVoice = voice
        let message = voicePreview.preview(voice: voice) ?? "Reference sample · Natural pauses · 1×"
        voicePreviewMessage = message
        emitSnapshot()
        return message
    }

    public func stopVoicePreview() {
        voicePreview?.stop()
        playingVoice = nil
        voicePreviewMessage = ""
        emitSnapshot()
    }

    public func runMicrophoneCheck() {
        guard !isMicrophoneCheckRunning else { return }
        guard let microphoneCheck else {
            microphoneCheckMessage = "Microphone check is not connected yet."
            emitSnapshot()
            return
        }
        isMicrophoneCheckRunning = true
        microphoneCheckMessage = "Speak after the microphone is ready."
        emitSnapshot()
        microphoneCheck.start { [weak self] message in
            guard let self else { return }
            self.microphoneCheckMessage = message
            let lower = message.lowercased()
            if !lower.contains("listening") && !lower.contains("speak after") {
                self.isMicrophoneCheckRunning = false
            }
            self.emitSnapshot()
        }
    }

    public func cancelMicrophoneCheck() {
        guard isMicrophoneCheckRunning else { return }
        microphoneCheck?.cancel()
        isMicrophoneCheckRunning = false
        microphoneCheckMessage = ""
        emitSnapshot()
    }

    public func requestAccessibility() {
        access?.requestAccessibility()
        emitSnapshot()
    }

    public func requestClipboardAccess() {
        access?.requestClipboardAccess()
        emitSnapshot()
    }

    public func revealAppInFinder() {
        systemActions?.revealAppInFinder()
    }

    public func openMicrophoneKeyHelp() {
        systemActions?.openMicrophoneKeyHelp()
    }

    public func handleSettingsChange(_ change: SettingsPreferencesChange) {
        onPreferencesChanged?(change)
    }

    private func isResumable(capability: ModelCapability, state: ModelState) -> Bool {
        if pausedCapabilities.contains(capability) { return true }
        guard case .failed(let reason) = state else { return false }
        let lower = reason.lowercased()
        return lower.contains("resume") || lower.contains("cancelled") || lower.contains("download")
    }

    private func finishRefresh() {
        isRefreshing = false
        refreshTask = nil
        emitSnapshot()
    }

    private func applyModelUpdate(capability: ModelCapability, state: ModelState) async {
        modelStates[capability] = state
        if case .ready = state {
            pausedCapabilities.remove(capability)
            modelDiskUsage[capability] = await modelLibrary.diskUsage(for: capability)
            modelBuilds[capability] = await modelLibrary.preparedBuild(for: capability)
            modelNotices[capability] = await modelLibrary.notice(for: capability)
        }
        emitSnapshot()
    }

    private func finishSetup(capability: ModelCapability, state: ModelState?, error: Error?) async {
        activeTasks[capability] = nil
        if let state {
            modelStates[capability] = state
            modelDiskUsage[capability] = await modelLibrary.diskUsage(for: capability)
            modelBuilds[capability] = await modelLibrary.preparedBuild(for: capability)
            modelNotices[capability] = await modelLibrary.notice(for: capability)
            statusMessage = "\(capability.label) is ready."
        } else {
            let current = await modelLibrary.state(for: capability)
            if case .failed = current {
                modelStates[capability] = current
            } else {
                let message = error?.localizedDescription ?? "Model setup failed. Try again."
                modelStates[capability] = .failed(reason: message)
            }
            modelDiskUsage[capability] = await modelLibrary.diskUsage(for: capability)
            statusMessage = ""
        }
        emitSnapshot()
    }

    private func finishSetupCancelled(capability: ModelCapability) async {
        activeTasks[capability] = nil
        let current = await modelLibrary.state(for: capability)
        modelStates[capability] = current
        modelDiskUsage[capability] = await modelLibrary.diskUsage(for: capability)
        if pausedCapabilities.contains(capability) {
            statusMessage = "\(capability.label) download paused. Resume whenever you are ready."
        } else {
            statusMessage = "\(capability.label) setup cancelled."
        }
        emitSnapshot()
    }

    private func emitSnapshot() {
        onSnapshotChanged?(snapshot)
    }
}
