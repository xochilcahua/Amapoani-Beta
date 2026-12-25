# W4-2 Settings Parity Table

Every setting from `app/Settings.swift` and `docs/guide.md`, checked against the new Settings window in `Sources/AmapoaniUI/Settings/` and `Sources/AmapoaniFeatures/Settings/`.

## Kept Settings

| Setting | Stored Key | Where It Is Now | Test |
| --- | --- | --- | --- |
| Theme (`System` / `Light` / `Dark`) | `appearance` | Capsule → Theme | `persistenceAndSingleCallback`, `malformedDefaultsOpenSafely` |
| App icon (`Automatic` / `Rosa` / `Azul`) | `iconStyle` | Capsule → App icon | `persistenceAndSingleCallback`, `malformedDefaultsOpenSafely` |
| Starting position (6 screen positions) | `capsulePosition` | Capsule → Starting position | `persistenceAndSingleCallback`, `malformedDefaultsOpenSafely` |
| Preferred expansion (`Upward` / `Downward`) | `capsuleExpansion` | Capsule → Preferred expansion | `persistenceAndSingleCallback`, `malformedDefaultsOpenSafely` |
| Keep models loaded when the capsule closes | `keepLoaded` | Capsule → Keep models loaded… | `persistenceAndSingleCallback` |
| Idle unload minutes (`1...60`) | `idleMinutes` | Capsule → Unload after | `persistenceAndSingleCallback`, `invalidDurationReverts`, `malformedDefaultsOpenSafely` |
| Global shortcut (`Option–Shift–Space` / `Control–Shift–Space`) | `shortcut` | Shortcuts → Global shortcut | `shortcutsAndRestoreDefaults`, `malformedDefaultsOpenSafely` |
| Show or hide with the microphone key (+ status, Try Again, Setup Help) | `microphoneKeyShortcut` | Shortcuts → Show Capsule | `fivePagesPresent`, `protocolDelegation` |
| Shared action modifier (`Control` / `Option`) | `capsuleCommandModifier` | Shortcuts → Modifier for all actions | `shortcutsAndRestoreDefaults`, `malformedDefaultsOpenSafely` |
| Six action letters (Read, Dictate, Edit, Copy, Clear, Toggle; Restore Defaults) | `capsuleCommandKeys` | Shortcuts → While the capsule has focus | `shortcutsAndRestoreDefaults` |
| Speech language (`Automatic` / `English` / `Español`) | `speechLanguage` | Speech → Language | `persistenceAndSingleCallback`, `malformedDefaultsOpenSafely` |
| English voice (Heart default; Heart, Bella, Michael, Emma) | `readingVoice` | Speech → Reading → English voice | `malformedDefaultsOpenSafely`, `voicePreviewCallbacks` |
| Spanish voice (Alex default; Dora, Alex) | `spanishReadingVoice` | Speech → Reading → Spanish voice | `malformedDefaultsOpenSafely`, `voicePreviewCallbacks` |
| Voice sample preview (`Preview` / `Stop` via `SettingsVoicePreviewing`) | (none) | Speech → Reading → Voice samples | `voicePreviewCallbacks`, `protocolDelegation` |
| Reading pauses (`Natural` / `Compressed`) | `readingPauses` | Speech → Reading → Pauses | `persistenceAndSingleCallback`, `malformedDefaultsOpenSafely` |
| Reading speed (`50...200`%, `0.50×...2.00×`) | `readingSpeedPercent` | Speech → Reading → Speed | `persistenceAndSingleCallback`, `malformedDefaultsOpenSafely` |
| Skip list characters and whole-word terms | `readingSkippedCharacters`, `readingSkippedTerms` | Speech → Reading → Edit Skip List… | `skipListSavesOnce` |
| Maximum reading limit (`1...120` minutes) | `readingMinutes` | Speech → Session limits | `persistenceAndSingleCallback`, `invalidDurationReverts`, `malformedDefaultsOpenSafely` |
| Maximum dictation limit (`1...60` minutes) | `dictationMinutes` | Speech → Session limits | `persistenceAndSingleCallback`, `invalidDurationReverts`, `malformedDefaultsOpenSafely` |
| Shared model folder (`Choose Folder…`) | `modelFolder` | Models → Folders → Shared folder | `clearsOnlyMatchingDetachedModels`, `modelChangesRespectGuard` |
| Extra search locations (`Add Search Location…`, per-path `Remove`) | `modelSearchLocations` | Models → Folders → Search locations | `clearsOnlyMatchingDetachedModels`, `modelChangesRespectGuard` |
| Detached models scoped cleanup (P3-5) | `detachedModels` | `SettingsFolderPreferences.clearDetachedModels(inside:in:)` | `clearsOnlyMatchingDetachedModels` |
| Reading & Dictation model state, size, progress, waiting message, Set Up / Pause / Cancel / Resume / Remove | (ModelLibrary receipt) | Models → Speech models | `modelsPageStatesAndSafety`, `setupPauseResumeAndRemove` |
| Browser Accessibility status and `Allow Access…` | (macOS TCC) | Access → Browser access → Accessibility | `fivePagesPresent`, `protocolDelegation` |
| Clipboard access status and `Set Up Clipboard Access…` (macOS 15.4+) | (macOS pasteboard) | Access → Browser access → Clipboard | `fivePagesPresent`, `protocolDelegation` |
| Show Amapoani in Finder | (none) | Access → Browser access | `fivePagesPresent` |
| Optional 5-second microphone check (`SettingsMicrophoneChecking`) | (none) | Access → Microphone | `fivePagesPresent`, `protocolDelegation` |

## Removed or Replaced Controls

| Old Control / Key | Reason |
| --- | --- |
| Whisper English-only (`dictation`) and Whisper multilingual (`multilingualDictation`) | Replaced by Parakeet Ultra, a single multilingual model (ADR-0006). |
| Kokoro v1.0 and `Download Higher-Quality Kokoro…` | Replaced by Kokoro v3 (single ANE-v3 pack, ADR-0006). |
| Separate speech runtime download (`SpeechRuntime`) | FluidAudio is linked into the app; no runtime archive is downloaded. |
| Individual voice Download / Add / Remove (`enabledEnglishVoices`, `enabledReadingVoices`, `downloadedEnglishVoiceFiles`) | Kokoro v3 ships all six voices in one model pack. Keys remain unread/unmodified in `Preferences` for backward compatibility. |
| Model `Detach…` button | `ModelLibrary` copies verified files into its own managed subfolders (`ahampo-kokoro-v3`, `ahampo-parakeet-ultra`) and never mutates external folders. P3-5 scoped `detachedModels` cleanup is still implemented in `SettingsFolderPreferences`. |
| Hugging Face token field | Not present; ADR-0006 uses public, pinned revisions with no token. |
