# Audit of `app/main.swift`

Every behaviour in `app/main.swift` is accounted for below.

## Kept in T3-3

- Single instance and `CFMessagePort` launch handoff -> `Sources/AmapoaniFeatures/Shell/LaunchHandoff.swift`, `SystemLaunchHandoffBackend`
- `signal(SIGPIPE, SIG_IGN)` and `NSApp.setActivationPolicy(.accessory)` -> `Sources/AHAMPO/AppDelegate.swift`
- Main menu (`Amapoani` + `Edit` Undo/Redo/Cut/Copy/Paste/Select All) -> `Sources/AHAMPO/AppDelegate.swift`
- Status bar icon and menu (including Voice, Speed, Language, Settings per ADR-0004) -> `StatusMenuAdapter` in `Sources/AHAMPO/AppDelegate.swift`, `BrandIcon` in `Sources/AHAMPO/BrandIcon.swift`
- Capsule right-click context menu -> `CapsuleView.menuController` bridged by `CapsuleWindowHost`
- Global shortcuts (`Option–Shift–Space` / `Control–Shift–Space`, skip when preview runs beside installed app) -> `AppShell` + `SystemShellShortcuts`
- Capsule action shortcuts (`capsuleCommandModifier`, `capsuleCommandKeys`) -> `CapsuleShortcuts` via `CapsuleView`
- Microphone key configuration, rollback on failure, and release on quit within 500 ms -> `AppShell` + `SystemShellMicrophoneKey`
- First-run Models Settings prompt for `local.ahampo.capsule` when models are missing -> `AppShell.start()`
- Capsule placement, drag origin persistence (`capsuleOrigin`), reset, and screen change handling -> `CapsuleWindowHost` + `CapsulePlacementController`
- macOS Service `readSelectedText` (guarding active dictation including `.delivering`, P3-5) -> `AppDelegate.readSelectedText` -> `AppShell.handleServiceRead`
- Idle unload timer rescheduling + `NSWorkspace.didWakeNotification` + `CLOCK_MONOTONIC_RAW` (P3-1) -> `AppShell` + `SystemShellClock`
- Clipboard operations routed strictly through `ClipboardOwner` (ADR-0008) -> `SystemShellClipboard`
- Reopen handling (`applicationShouldHandleReopen`) -> `AppShell.handleReopen()`

## Removed or Owned by Other Tickets (not dropped silently)

- `editingTranscript`, `reviewTarget`, `readyTranscript`, `insertTranscript`, `discardTranscript`, `editTranscript`, `readTranscript`, `onTranscript` (`edit_recovery`), `ReadingSource.transcript`: removed with Review Transcript mode by ADR-0004 (replaced by Smart Auto-Insert + Expanded Drafting).
- `source` (`ReadingSource`), `hideAfterPreview`, `restoreAfterPreview`, `previewReadingVoice`, `sampleAudio(.wav)`: voice previews move to Settings (T4-1) using `.m4a` samples (T2-3) via `ReadingCoordinator` (T3-1).
- `track`, `phrases`, `pendingSeek`, `readingCap`, `generate(...)`, `clock`: owned by `ReadingCoordinator` (T3-1).
- `capture`, `dictationPreview`, `dictationLanguage`, `previewBusy`, `withMicrophone`, `micCheck`, `checking`, `micCheckID`: owned by `DictationCoordinator` (T3-2) and Settings Access (T4-1).
- `workers: [Model: Worker]`, `refreshReadingWorker`, `unload()`: owned by `SpeechEnginePool` (T2-2 / T4-1).
- `models`, `voices` (`VoiceLibrary`): owned by `ModelLibrary` (T2-3 / T4-1).
- `notice` + `noticeTimer` (4 s auto-dismiss): message text lives in `InteractionStore.state.message`; `CapsuleView` posts VoiceOver announcements on change. No shadow timer is kept in `AppShell`.
- `appliedFrame`, `appliedRowOffset`, `dragSettlement`, `chooseCapsuleAnchor`, `sizeCapsule`: replaced by `CapsulePlacementController` and bottom-anchored `CapsulePanel`.
- `readRequest`, `deliveryRequest`, `dictationRequest`, `invocationID`, `invocationTarget`, `destination`: replaced by `InteractionStore.state` (`invocation`, `activity`, `destination`).
- `openSettings` callback rewiring on every call: replaced by one-time wiring in `Composition.swift` (P6-3 / T4-1).
- `action("language")` cycling button on the Capsule bar: moved to context menu and menu-bar menu per ADR-0004.

## Keys in `docs/guide.md` That Do Not Work in Compact with `editingOnly`

When `CapsuleFocusPolicy` is `editingOnly` (default), the Capsule panel never becomes key in Idle, Compact Dictation, or Compact Playback, so panel-scoped keys do not reach it:

- `Control–S` (Read Aloud / listen)
- `Control–D` (Start Dictation)
- `Control–E` (Edit Draft)
- `Control–C` (Copy Draft)
- `Control–K` (Clear Draft)
- `Control–T` (Expand or Collapse Draft)
- `Space` (Pause/Resume Dictation or Playback)
- `Return` (Finish Dictation / Stop Playback / Retry)
- `Escape` (Cancel / Discard / Hide Capsule)
- `Command–V` (Paste Draft in Idle)
- `←` / `→` (Seek in Compact Playback)

Global summon (`Option–Shift–Space` / `Control–Shift–Space`) and the microphone key continue to work. Preview builds can opt into the legacy behaviour with `AMAPOANI_FOCUS=shortcut`.
