import AppKit
import Foundation
import AmapoaniCore
import AmapoaniDesktop
import AmapoaniFeatures
import AmapoaniSpeech
import AmapoaniUI

@MainActor
struct LiveRuntimeOverrides {
    var defaults: UserDefaults?
    var bundleIdentifier: String?
    var hasInstalledAppRunning: Bool?
    var focusPolicy: AmapoaniFeatures.CapsuleFocusPolicy?
    var headless: Bool = false
    var workerURL: URL?
    var modelRoot: URL?
    var searchLocations: [URL]?
    var baseURL: URL = ModelLibraryConfiguration.defaultBaseURL
    var fluidAudioCaches: [URL]?
    var huggingFaceCaches: [URL]?
    var inputDevice: (any AudioInputDevice)?
    var outputDevice: (any AudioOutputDevice)?
    var pasteboard: (any AmapoaniDesktop.Pasteboard)?
    var deliverer: (any Delivering)?
    var selectionFactory: (@MainActor (InvocationDestinationOwner) -> any ShellSelection)?
    var shortcuts: (any ShellShortcuts)?
    var microphoneKey: (any ShellMicrophoneKey)?
    var terminator: (any AppTerminating)?
    var microphonePermission: (@MainActor () async -> Bool)?
    var timeLimitSound: (any DictationSoundPlaying)?
    var commandKeyPassing: (any CommandKeyPassing)?
    var readingSound: (any ReadingSoundPlaying)?
    var createSettingsWindow: Bool = true
}

@MainActor
struct LiveComposition {
    let shell: AppShell
    let capsuleHost: CapsuleWindowHost
    let statusMenuAdapter: StatusMenuAdapter
    let destinationOwner: InvocationDestinationOwner
    let speechRuntime: LiveSpeechRuntime
    let settingsController: SettingsController
    let settingsWindow: SettingsWindowController?
}

@MainActor
enum Composition {
    static func focusPolicy(
        bundleIdentifier: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AmapoaniFeatures.CapsuleFocusPolicy {
        .afterShortcut
    }

    static func makeLive(
        statusMenuAdapter: StatusMenuAdapter,
        overrides: LiveRuntimeOverrides = LiveRuntimeOverrides()
    ) -> LiveComposition {
        let bundleIdentifier = overrides.bundleIdentifier
            ?? Bundle.main.bundleIdentifier
            ?? "local.ahampo.capsule"
        let defaults = overrides.defaults ?? UserDefaults.standard
        let installedRunning = overrides.hasInstalledAppRunning
            ?? !NSRunningApplication
                .runningApplications(withBundleIdentifier: "local.ahampo.capsule")
                .isEmpty
        let focus = overrides.focusPolicy ?? focusPolicy(bundleIdentifier: bundleIdentifier)
        let configuration = AppShellConfiguration(
            bundleIdentifier: bundleIdentifier,
            hasInstalledAppRunning: installedRunning,
            modelsReady: false,
            focusPolicy: focus
        )

        let accessibility = SystemAccessibilityTree()
        let applications = WorkspaceApplications()
        let pasteboard: any AmapoaniDesktop.Pasteboard = overrides.pasteboard ?? SystemPasteboard()
        let secureInput = SystemSecureInput()
        let desktopClock = SystemDesktopClock()
        let clipboardOwner = ClipboardOwner(pasteboard: pasteboard, clock: desktopClock)
        let selectionReader = DesktopSelectionReader(
            accessibility: accessibility,
            applications: applications,
            clipboard: clipboardOwner,
            secureInput: secureInput,
            clock: desktopClock
        )
        let baseDeliverer: any Delivering = overrides.deliverer ?? DesktopDeliverer(
            accessibility: accessibility,
            applications: applications,
            clipboard: clipboardOwner,
            secureInput: secureInput,
            clock: desktopClock
        )
        let capsuleHost = CapsuleWindowHost(
            defaults: defaults,
            focusPolicy: focus,
            headless: overrides.headless
        )
        let destinationOwner = InvocationDestinationOwner(
            deliverer: baseDeliverer,
            keyboardFocus: { [weak capsuleHost] in
                CapsuleKeyboardFocus(
                    isKey: capsuleHost?.isKeyWindow ?? false,
                    focusLossCount: capsuleHost?.focusLossCount ?? 0
                )
            }
        )

        let speechRuntime = LiveSpeechRuntime(
            bundleIdentifier: bundleIdentifier,
            defaults: defaults,
            workerURL: overrides.workerURL,
            modelRootOverride: overrides.modelRoot,
            searchLocationsOverride: overrides.searchLocations,
            baseURL: overrides.baseURL,
            fluidAudioCaches: overrides.fluidAudioCaches,
            huggingFaceCaches: overrides.huggingFaceCaches
        )

        let outputDevice = overrides.outputDevice ?? AVAudioOutputDevice()
        let playback = AudioPlayback(device: outputDevice)
        let reading = ReadingCoordinator(
            synthesizer: speechRuntime.synthesizer,
            playback: playback,
            settings: { ReadingSettings.load(from: defaults) }
        )
        let readingPreparation = ConfiguredReadingRequestPreparer(defaults: defaults)

        let inputDevice = overrides.inputDevice ?? AVAudioInputDevice()
        let capture = DynamicDictationCapture(device: inputDevice, defaults: defaults)
        let micPermission = overrides.microphonePermission ?? {
            await DictationMicrophonePermission.request()
        }
        let dictation = DictationCoordinator(
            transcriber: speechRuntime.transcriber,
            capture: capture,
            deliverer: destinationOwner,
            language: { Preferences(defaults: defaults).speechLanguage },
            microphonePermission: micPermission,
            timeLimitSound: overrides.timeLimitSound ?? SystemDictationTimeLimitSound()
        )

        let voicePreviewAdapter = LiveVoicePreviewAdapter()
        let accessAdapter = LiveAccessAdapter(accessibility: accessibility)
        let systemActionsAdapter = LiveSystemActionsAdapter()

        let settingsWindow: SettingsWindowController? = overrides.createSettingsWindow
            ? SettingsWindowController(defaults: defaults)
            : nil

        var shellRef: AppShell?
        let micCheckAdapter = LiveMicrophoneCheckAdapter(
            transcriber: speechRuntime.transcriber,
            modelLibrary: speechRuntime.modelLibrary,
            defaults: defaults,
            inputDeviceFactory: { overrides.inputDevice ?? AVAudioInputDevice() },
            canStartCheck: {
                shellRef?.store.state.activity == Activity.none
            },
            requestPermission: micPermission
        )

        let settingsController = SettingsController(
            defaults: defaults,
            modelLibrary: speechRuntime.modelLibrary,
            preparation: speechRuntime.preparationProvider,
            changeGuard: speechRuntime,
            voicePreview: voicePreviewAdapter,
            access: accessAdapter,
            microphoneCheck: micCheckAdapter,
            systemActions: systemActionsAdapter
        )

        let shellSelection: any ShellSelection = overrides.selectionFactory?(destinationOwner)
            ?? SystemShellSelection(reader: selectionReader, destinationOwner: destinationOwner)
        let dependencies = AppShellDependencies(
            reading: reading,
            readingPreparation: readingPreparation,
            dictation: dictation,
            workers: speechRuntime,
            clipboard: SystemShellClipboard(owner: clipboardOwner),
            selection: shellSelection,
            shortcuts: overrides.shortcuts ?? SystemShellShortcuts(),
            microphoneKey: overrides.microphoneKey ?? SystemShellMicrophoneKey(defaults: defaults),
            clock: SystemShellClock(),
            settings: settingsController,
            capsule: capsuleHost,
            statusMenu: statusMenuAdapter,
            terminator: overrides.terminator ?? SystemAppTerminator(),
            defaults: defaults,
            configuration: configuration,
            modelLibrary: speechRuntime.modelLibrary,
            commandKeyPassing: overrides.commandKeyPassing ?? SystemCommandKeyPasser(),
            readingSound: overrides.readingSound ?? SystemNothingToReadSound()
        )

        let shell = AppShell(dependencies: dependencies)
        shellRef = shell

        micCheckAdapter.onCheckFinished = { [weak shell] in
            shell?.handleMicrophoneCheckFinished()
        }

        speechRuntime.canModifyHandler = { [weak shell, weak settingsController] in
            guard let shell, let settingsController else { return false }
            return shell.store.state.activity == .none && !settingsController.isMicrophoneCheckRunning
        }

        voicePreviewAdapter.onWillStartPreview = { [weak shell] in
            guard let shell else { return false }
            if shell.isDictationActive {
                return false
            }
            if case .reading = shell.store.state.activity {
                shell.handle(.cancelSpeechTask)
            }
            return true
        }
        voicePreviewAdapter.onPlaybackEnded = { [weak settingsController] in
            settingsController?.stopVoicePreview()
        }
        accessAdapter.onAccessChanged = { [weak settingsController] in
            settingsController?.refreshPreferences()
        }

        capsuleHost.onAction = { [weak shell] action in
            shell?.handle(action)
        }
        capsuleHost.onAppearanceChanged = { [weak shell] in
            shell?.handleAppearanceChanged()
        }
        capsuleHost.onToggleKey = { [weak shell] key in
            shell?.handlePanelKey(key)
        }
        capsuleHost.onDidBecomeKey = { [weak shell] in
            shell?.handlePanelDidBecomeKey()
        }
        capsuleHost.onDidResignKey = { [weak shell] in
            shell?.handlePanelDidResignKey()
        }
        capsuleHost.onModelMessageActivated = { [weak shell] in
            shell?.handleModelMessageActivation() ?? false
        }

        capsuleHost.onBrandIconRefreshed = { [weak statusMenuAdapter, weak settingsWindow] in
            statusMenuAdapter?.updateIcon(Preferences(defaults: defaults).iconStyle)
            settingsWindow?.refreshBrandIcon()
        }

        if let settingsWindow {
            settingsWindow.brandIconProvider = { appearance in
                BrandIcon.image(appearance: appearance, defaults: defaults)
            }
            settingsController.onShowRequested = { [weak settingsWindow] openModels in
                Self.syncSettingsAppearance(settingsWindow: settingsWindow, defaults: defaults)
                settingsWindow?.show(openModels: openModels)
            }
            settingsController.onRefreshPreferencesRequested = { [weak settingsWindow] in
                settingsWindow?.refreshPreferences()
            }
            settingsController.onSnapshotChanged = { [weak settingsWindow] snapshot in
                settingsWindow?.updateState(SettingsBridge.mapSettingsState(snapshot, defaults: defaults))
            }
            settingsController.onPreferencesChanged = { [weak shell, weak settingsWindow] change in
                Self.syncSettingsAppearance(settingsWindow: settingsWindow, defaults: defaults)
                switch change {
                case .position:
                    shell?.handlePositionReset()
                case .preferences, .shortcuts, .skipList, .modelFolder, .searchLocations:
                    shell?.handlePreferencesChanged()
                }
            }

            settingsWindow.callbacks = SettingsCallbacks(
                onChange: { [weak settingsController] change in
                    settingsController?.handleSettingsChange(SettingsBridge.mapChange(change))
                },
                onMicrophoneKeyRequested: { [weak shell] in
                    shell?.handleMicrophoneKeyRequested()
                },
                onOpenMicrophoneKeyHelp: { [weak settingsController] in
                    settingsController?.openMicrophoneKeyHelp()
                },
                onPreviewVoice: { [weak settingsController] voice in
                    settingsController?.previewVoice(voice)
                },
                onStopVoicePreview: { [weak settingsController] in
                    settingsController?.stopVoicePreview()
                },
                onModelAction: { [weak settingsController] action in
                    Task { @MainActor in
                        await SettingsBridge.handleModelAction(action, on: settingsController)
                    }
                },
                onChooseModelFolder: { [weak settingsController, weak systemActionsAdapter] in
                    let initial = settingsController?.snapshot.sharedFolderPath
                        ?? Preferences(defaults: defaults).modelFolder
                    guard let url = systemActionsAdapter?.chooseFolder(
                        initialURL: URL(fileURLWithPath: initial, isDirectory: true),
                        prompt: "Choose Shared Model Folder"
                    ) else { return }
                    Task { @MainActor in
                        await settingsController?.setSharedFolder(url)
                    }
                },
                onAddSearchLocation: { [weak settingsController, weak systemActionsAdapter] in
                    let initial = settingsController?.snapshot.sharedFolderPath
                        ?? Preferences(defaults: defaults).modelFolder
                    guard let url = systemActionsAdapter?.chooseFolder(
                        initialURL: URL(fileURLWithPath: initial, isDirectory: true),
                        prompt: "Add Model Search Location"
                    ) else { return }
                    Task { @MainActor in
                        await settingsController?.addSearchLocation(url)
                    }
                },
                onRemoveSearchLocation: { [weak settingsController] path in
                    Task { @MainActor in
                        await settingsController?.removeSearchLocation(path)
                    }
                },
                onRequestAccessibility: { [weak settingsController] in
                    settingsController?.requestAccessibility()
                },
                onRequestClipboardAccess: { [weak settingsController] in
                    settingsController?.requestClipboardAccess()
                },
                onRevealApp: { [weak settingsController] in
                    settingsController?.revealAppInFinder()
                },
                onRunMicrophoneCheck: { [weak settingsController] in
                    settingsController?.runMicrophoneCheck()
                },
                onCancelMicrophoneCheck: { [weak settingsController] in
                    settingsController?.cancelMicrophoneCheck()
                },
                onShortcutChoice: { [weak shell] isChoosing in
                    shell?.handleShortcutChoice(isChoosing: isChoosing)
                }
            )
            settingsWindow.updateState(SettingsBridge.mapSettingsState(settingsController.snapshot, defaults: defaults))
        }

        return LiveComposition(
            shell: shell,
            capsuleHost: capsuleHost,
            statusMenuAdapter: statusMenuAdapter,
            destinationOwner: destinationOwner,
            speechRuntime: speechRuntime,
            settingsController: settingsController,
            settingsWindow: settingsWindow
        )
    }

    private static func syncSettingsAppearance(
        settingsWindow: SettingsWindowController?,
        defaults: UserDefaults
    ) {
        guard let settingsWindow else { return }
        switch Preferences(defaults: defaults).appearance {
        case .system:
            settingsWindow.appearanceOverride = nil
        case .light:
            settingsWindow.appearanceOverride = CapsuleAppearance.system(isDark: false)
        case .dark:
            settingsWindow.appearanceOverride = CapsuleAppearance.system(isDark: true)
        }
    }
}
