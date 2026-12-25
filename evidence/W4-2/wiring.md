# W4-3 Wiring Guide for Settings

`AmapoaniUI` and `AmapoaniFeatures` cannot import each other (`Package.swift`). W4-3 joins `SettingsWindowController` (`AmapoaniUI`) and `SettingsController` (`AmapoaniFeatures`) inside `Sources/AHAMPO/Composition.swift` in a few lines:

```swift
let settingsController = SettingsController(
    defaults: defaults,
    modelLibrary: modelLibrary,
    preparation: preparationProvider,
    changeGuard: changeGuard,
    voicePreview: voicePreviewAdapter,
    access: accessAdapter,
    microphoneCheck: microphoneCheckAdapter,
    systemActions: systemActionsAdapter
)
let settingsWindow = SettingsWindowController(defaults: defaults)

settingsController.onShowRequested = { [weak settingsWindow] openModels in
    settingsWindow?.show(openModels: openModels)
}
settingsController.onRefreshPreferencesRequested = { [weak settingsWindow] in
    settingsWindow?.refreshPreferences()
}
settingsController.onSnapshotChanged = { [weak settingsWindow] snapshot in
    settingsWindow?.updateState(mapSettingsState(snapshot))
}
settingsController.onPreferencesChanged = { [weak shell] change in
    switch change {
    case .position: shell?.handlePositionReset()
    case .preferences, .shortcuts, .skipList, .modelFolder, .searchLocations:
        shell?.handlePreferencesChanged()
    }
}

settingsWindow.callbacks = SettingsCallbacks(
    onChange: { [weak settingsController] change in
        settingsController?.handleSettingsChange(mapChange(change))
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
        Task { await handleModelAction(action, on: settingsController) }
    },
    onChooseModelFolder: { [weak settingsController, weak systemActionsAdapter] in
        guard let url = systemActionsAdapter?.chooseFolder(
            initialURL: URL(fileURLWithPath: Preferences(defaults: defaults).modelFolder),
            prompt: "Choose Shared Model Folder"
        ) else { return }
        Task { await settingsController?.setSharedFolder(url) }
    },
    onAddSearchLocation: { [weak settingsController, weak systemActionsAdapter] in
        guard let url = systemActionsAdapter?.chooseFolder(
            initialURL: URL(fileURLWithPath: Preferences(defaults: defaults).modelFolder),
            prompt: "Add Model Search Location"
        ) else { return }
        Task { await settingsController?.addSearchLocation(url) }
    },
    onRemoveSearchLocation: { [weak settingsController] path in
        Task { await settingsController?.removeSearchLocation(path) }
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
    }
)
```

Pass `settingsController` as `settings:` in `AppShellDependencies` (it conforms to `SettingsPresenting`).

## Mapping helpers for `Composition.swift`

- `mapSettingsState(_ snapshot: SettingsControllerSnapshot) -> SettingsViewState`: maps each `ModelCapability` (`.reading` / `.dictation`) to `SettingsModelID`, each `ModelState` to `SettingsModelStatus`, and `MicrophoneKey.Status` to `SettingsMicrophoneKeyState`.
- `mapChange(_ change: SettingsChange) -> SettingsPreferencesChange`: 1-to-1 case mapping.
- `handleModelAction(_ action: SettingsModelAction, on controller: SettingsController?)`: dispatches `.setUp`, `.pause`, `.cancel`, `.resume` to `startSetup` / `pauseOrCancel` / `resume`, and `.remove` to `await controller?.removeModel(...)`.

## Protocols W4-3 Implements

Defined in `Sources/AmapoaniFeatures/Settings/SettingsProtocols.swift`:

- `SettingsVoicePreviewing` — plays bundled `.m4a` samples from `AmapoaniUI`'s resource bundle and stops on request.
- `SettingsAccessChecking` — wraps `Desktop.hasAccess`, `Desktop.requestAccess()`, and macOS 15.4+ `NSPasteboard.general.accessBehavior` setup alert (reading the clipboard only on explicit button click).
- `SettingsMicrophoneChecking` — runs the optional 5-second microphone check using the real audio capture + Parakeet Ultra worker.
- `SettingsSystemActions` — wraps `NSOpenPanel`, Finder reveal, and opening `docs/microphone-key.md` help.
- `SettingsModelPreparationProviding` — supplies the `ModelPreparer` closure backed by the single `ahampo-speech` worker pool.
- `SettingsModelChangeGuard` — checks whether Reading/Dictation/mic-check is idle and notifies the pool to evict/reload affected workers.

## Unresolved / Owner Check Items

- `SettingsWindowController` uses `NSWindow.subtitle` for the app version string; W4-3 sets `subtitle` from `Bundle.main` (`Version X (Y)`).
- Clipboard access prompt alert text lives in W4-3's `SettingsAccessChecking` implementation so `AmapoaniUI` never imports or reads `NSPasteboard.general`.
- Individual voice packs from Kokoro v1.0 are no longer downloaded or removed separately because Kokoro v3 bundles all six voices.
- `SettingsModelStatus.failed` currently shows a single primary button (`Resume` when resumable, `Try Again` otherwise) plus `Remove…` if files exist on disk.
