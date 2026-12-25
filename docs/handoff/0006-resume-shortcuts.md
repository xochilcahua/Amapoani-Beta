# Shortcut round: outcome

Finished 23 December 2026. Rules in `0005-shortcut-rules.md`. Merged into local `main`; nothing pushed.

- The self-test fault noted at the usage stop was the self-test expecting the old destination rule (`37c9807`); the app was right.
- Gate passed. The signed build passes the self-test with the real models and is installed in `/Applications`.
- Tried live with TextEdit in front: reading start, stop, Escape; dictation start, stop, Escape; Control-T while idle, reading and recording; words land in TextEdit after expanding and collapsing, and when dictation starts and ends expanded.

## Not checked in the running app

System theme, icon names, correcting a word before stopping, a note already in the draft, Escape right after stopping, Capsule buttons, size slider, icon colours, word replacements. The first five have automatic tests.

## Later

- Owner decision: a field exists but cannot be used (protected, permission missing). Now the Capsule stays open with the words.
- Owner decision: give the keyboard back after a Dictation without speech.
- Time limit for `loadingWorkerExitsWhenParentKilled`; two timing tests sensitive to load (`CompactKeysAndDeadlineTests.swift:253`, `SettingsControllerTests.swift:272`); tests for `SystemShortcuts.unbindEscape` and undo history after a failed insertion; removing `app/`.

## CUE

CUE uses the Amapoani worker and models since 23 December 2026: branch `ticket/speech-amapoani-2` in `~/CUE-speech`, installed in `~/Applications`. A change to the worker protocol, the bundle identifier or the model receipts must be made there too (`desktop/SpeechWorker.swift`, `desktop/SpeechInstallation.swift`).
