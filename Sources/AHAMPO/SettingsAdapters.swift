import AVFoundation
import AppKit
import Foundation
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniUI

@MainActor
final class LiveVoicePreviewAdapter: NSObject, SettingsVoicePreviewing, AVAudioPlayerDelegate {
    var onWillStartPreview: (() -> Bool)?
    var onPlaybackEnded: (() -> Void)?
    private var player: AVAudioPlayer?

    func preview(voice: ReadingVoice) -> String? {
        if let onWillStartPreview, !onWillStartPreview() {
            return "Finish your dictation first."
        }
        stop()
        guard let url = AppResourceBundle.resourceURL(
            name: voice.filename,
            withExtension: "m4a",
            subdirectory: "VoiceSamples"
        ) else {
            return "Voice sample for \(voice.label) is missing."
        }
        do {
            let next = try AVAudioPlayer(contentsOf: url)
            next.delegate = self
            next.prepareToPlay()
            guard next.play() else {
                return "Could not play voice sample."
            }
            player = next
            return "Reference sample · Natural pauses · 1×"
        } catch {
            return "Could not play voice sample: \(error.localizedDescription)"
        }
    }

    func stop() {
        player?.stop()
        player?.delegate = nil
        player = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == finishedID else { return }
            self.player = nil
            self.onPlaybackEnded?()
        }
    }
}

@MainActor
final class LiveAccessAdapter: SettingsAccessChecking {
    private let accessibility: SystemAccessibilityTree
    private var pollTimer: Timer?
    var onAccessChanged: (() -> Void)?

    init(accessibility: SystemAccessibilityTree) {
        self.accessibility = accessibility
    }

    var isAccessibilityAllowed: Bool {
        accessibility.isTrusted
    }

    func requestAccessibility() {
        accessibility.requestTrust()
        onAccessChanged?()
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.accessibility.isTrusted {
                    self.pollTimer?.invalidate()
                    self.pollTimer = nil
                }
                self.onAccessChanged?()
            }
        }
    }

    var isClipboardAccessSupported: Bool {
        if #available(macOS 15.4, *) {
            return true
        }
        return false
    }

    var isClipboardAccessAllowed: Bool {
        if #available(macOS 15.4, *) {
            return NSPasteboard.general.accessBehavior == .alwaysAllow
        }
        return true
    }

    func requestClipboardAccess() {
        if #available(macOS 15.4, *) {
            let board = NSPasteboard.general
            let alert = NSAlert()
            alert.messageText = "Use the clipboard for browser integration"
            alert.informativeText = "Amapoani uses Paste to insert dictation into browser text fields and Copy to verify selected text in Firefox and Zen. It checks the target before acting and tries to preserve your clipboard. Set Amapoani to Always Allow in Privacy & Security → Paste from Other Apps."
            if board.accessBehavior == .default {
                alert.informativeText += " Copy a sample word in another app first, then choose Check Clipboard so macOS can list Amapoani."
                alert.addButton(withTitle: "Check Clipboard")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                _ = board.string(forType: .string)
            } else {
                alert.addButton(withTitle: "Done")
                alert.runModal()
            }
            onAccessChanged?()
        }
    }
}

@MainActor
final class LiveMicrophoneCheckAdapter: SettingsMicrophoneChecking {
    private let transcriber: any SpeechTranscriber
    private let modelLibrary: any ModelLibraryControlling
    private let inputDeviceFactory: @MainActor () -> any AudioInputDevice
    private let defaults: UserDefaults
    private let canStartCheck: @MainActor () -> Bool
    private let requestPermission: @MainActor () async -> Bool
    private var activeTask: Task<Void, Never>?
    private var activeCapture: AudioCapture?
    var onCheckFinished: (@MainActor () -> Void)?

    init(
        transcriber: any SpeechTranscriber,
        modelLibrary: any ModelLibraryControlling,
        defaults: UserDefaults,
        inputDeviceFactory: @escaping @MainActor () -> any AudioInputDevice = { AVAudioInputDevice() },
        canStartCheck: @escaping @MainActor () -> Bool,
        requestPermission: @escaping @MainActor () async -> Bool = {
            await DictationMicrophonePermission.request()
        }
    ) {
        self.transcriber = transcriber
        self.modelLibrary = modelLibrary
        self.defaults = defaults
        self.inputDeviceFactory = inputDeviceFactory
        self.canStartCheck = canStartCheck
        self.requestPermission = requestPermission
    }

    func start(update: @escaping @MainActor @Sendable (String) -> Void) {
        guard activeTask == nil else { return }
        guard canStartCheck() else {
            update("A speech task is already active.")
            return
        }
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.activeCapture?.reset()
                self.activeCapture = nil
                self.activeTask = nil
                self.onCheckFinished?()
            }
            let state = await self.modelLibrary.state(for: .dictation)
            guard !Task.isCancelled else { return }
            guard state == .ready else {
                update("Parakeet Ultra isn’t set up yet. Open Settings → Models.")
                return
            }
            let allowed = await self.requestPermission()
            guard !Task.isCancelled else { return }
            guard allowed else {
                update("Microphone permission is unavailable.")
                return
            }
            guard self.canStartCheck() else {
                update("A speech task is already active.")
                return
            }
            let capture = AudioCapture(device: self.inputDeviceFactory(), maximumFrames: 80_000)
            self.activeCapture = capture
            do {
                try capture.resume()
            } catch {
                update(error.localizedDescription)
                return
            }
            update("Listening for five seconds…")
            do {
                try await Task.sleep(nanoseconds: 5_000_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            capture.pause()
            let samples = capture.samples(in: nil)
            capture.reset()
            self.activeCapture = nil
            guard samples.count >= 4_800, samples.contains(where: { $0 != 0 }) else {
                update("No speech detected.")
                return
            }
            let prefLanguage = Preferences(defaults: self.defaults).speechLanguage
            let engineLanguage: AmapoaniSpeech.SpeechLanguage?
            switch prefLanguage {
            case .automatic: engineLanguage = nil
            case .english: engineLanguage = .english
            case .spanish: engineLanguage = .spanish
            }
            do {
                let result = try await self.transcriber.transcribe(
                    TranscriptionRequest(
                        samples: samples,
                        sampleRate: 16_000,
                        language: engineLanguage
                    )
                )
                guard !Task.isCancelled else { return }
                let words = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                update(words.isEmpty ? "No speech detected." : words)
            } catch is CancellationError {
                return
            } catch {
                update(error.localizedDescription)
            }
        }
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        activeCapture?.reset()
        activeCapture = nil
    }
}

@MainActor
final class LiveSystemActionsAdapter: SettingsSystemActions {
    var appBundlePath: String {
        Bundle.main.bundlePath
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func openMicrophoneKeyHelp() {
        if let url = URL(string: "https://github.com/xochilcahua/Amapoani-Beta/blob/main/docs/microphone-key.md") {
            NSWorkspace.shared.open(url)
        }
    }

    func chooseFolder(initialURL: URL?, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = prompt
        panel.directoryURL = initialURL
        return panel.runModal() == .OK ? panel.url : nil
    }
}

enum SettingsBridge {
    static func appVersionSubtitle() -> String? {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
            return nil
        }
        return "Version \(version) (\(build))"
    }

    static func mapSettingsState(
        _ snapshot: SettingsControllerSnapshot,
        defaults: UserDefaults
    ) -> SettingsViewState {
        let rows = snapshot.models.map { model in
            SettingsModelRowState(
                id: model.capability == .reading ? .reading : .dictation,
                status: mapModelStatus(model.state, canResume: model.canResume),
                diskUsageBytes: model.diskUsageBytes,
                expectedBytes: model.expectedBytes,
                folderPath: model.folderPath,
                notice: model.notice
            )
        }
        let models = SettingsModelsState(
            sharedFolderPath: snapshot.sharedFolderPath,
            searchPaths: snapshot.searchPaths,
            rows: rows,
            statusMessage: snapshot.statusMessage,
            isRefreshing: snapshot.isRefreshing
        )
        let access = SettingsAccessState(
            accessibilityAllowed: snapshot.accessibilityAllowed,
            clipboardAllowed: snapshot.clipboardAllowed,
            clipboardSupported: snapshot.clipboardSupported,
            appBundlePath: snapshot.appBundlePath,
            microphoneMessage: snapshot.microphoneCheckMessage,
            isMicrophoneCheckRunning: snapshot.isMicrophoneCheckRunning
        )
        let micKeyEnabled = Preferences(defaults: defaults).microphoneKeyShortcut
        let mappedMicKey = mapMicrophoneKeyStatus(snapshot.microphoneKeyStatus, enabled: micKeyEnabled)
        return SettingsViewState(
            models: models,
            access: access,
            microphoneKey: mappedMicKey,
            voicePreview: SettingsVoicePreviewState(
                playingVoice: snapshot.playingVoice,
                message: snapshot.voicePreviewMessage
            ),
            subtitle: appVersionSubtitle(),
            allowModelChanges: snapshot.allowModelChanges
        )
    }

    static func mapModelStatus(_ state: ModelState, canResume: Bool) -> SettingsModelStatus {
        switch state {
        case .missing:
            return .missing
        case .downloading(let received, let expected):
            return .downloading(received: received, expected: expected)
        case .verifying:
            return .verifying
        case .preparing:
            return .preparing
        case .ready:
            return .ready
        case .failed(let reason):
            return .failed(reason: reason, canResume: canResume)
        }
    }

    static func mapMicrophoneKeyStatus(
        _ status: MicrophoneKey.Status,
        enabled: Bool
    ) -> SettingsMicrophoneKeyState {
        switch status {
        case .off:
            return .off
        case .checking:
            return .checking
        case .active:
            return enabled ? .active : .off
        case .conflict(let message):
            return .conflict(message)
        case .problem(let message):
            return .problem(message)
        }
    }

    static func mapChange(_ change: SettingsChange) -> SettingsPreferencesChange {
        switch change {
        case .preferences: return .preferences
        case .position: return .position
        case .shortcuts: return .shortcuts
        case .skipList: return .skipList
        case .modelFolder: return .modelFolder
        case .searchLocations: return .searchLocations
        }
    }

    @MainActor
    static func handleModelAction(
        _ action: SettingsModelAction,
        on controller: SettingsController?
    ) async {
        guard let controller else { return }
        switch action {
        case .setUp(let id):
            controller.startSetup(for: capability(for: id))
        case .pause(let id):
            controller.pauseOrCancel(for: capability(for: id))
        case .cancel(let id):
            controller.pauseOrCancel(for: capability(for: id))
        case .resume(let id):
            controller.resume(for: capability(for: id))
        case .remove(let id):
            await controller.removeModel(capability(for: id))
        }
    }

    private static func capability(for id: SettingsModelID) -> ModelCapability {
        switch id {
        case .reading: return .reading
        case .dictation: return .dictation
        }
    }
}
