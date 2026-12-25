# Failure and Exit Paths (T3-3)

## `LaunchHandoff`
- Already claimed primary -> returns `.primary` without creating a second port (`claimTwiceAndInvalidateAreSafe`).
- Legacy instance present and opens -> returns `.forwarded` (`legacyInstanceIsOpenedAndForwarded`).
- Legacy instance present and open fails -> returns `.unavailable` (`legacyInstanceOpenFailureReturnsUnavailable`).
- Port taken by primary -> forwards reopen and returns `.forwarded` (`secondInstanceForwardsToExistingPrimary`).
- Transient race on attempt 1 -> sleeps 50 ms and retries up to 3 times (`transientPortRaceRetriesAndSucceeds`).
- All 3 attempts fail -> returns `.unavailable` (`exhaustedRetriesReturnsUnavailable`).
- `invalidate()` called twice or on deinit -> safe and idempotent (`claimTwiceAndInvalidateAreSafe`).

## `AppShell`
- `handle(.hide)` while `.delivering` -> ignored, keeps Capsule visible, never cancels delivery (`hideWhileDeliveringDoesNotCancelDelivery`).
- `handle(.hide)` while `.recording` -> cancels dictation, hides Capsule, schedules idle timer (`hideWhileRecordingCancelsDictationAndHides`).
- `readAloud` cancelled by `.hide` before selection returns -> stale result discarded (`cancelledSelectionReadWhileHiddenIsDiscarded`).
- `readAloud` called twice while selection awaits -> second completion sees active reading and exits (`doubleReadAloudStartsOnlyOneReading`).
- `pasteDraft` / `pasteAtCursor` while hidden and reopened -> `invocationID` mismatch discards stale clipboard text (`pasteWhileHiddenAndReopenedDiscardsStaleInvocation`).
- Clipboard read restricted / copy failed -> honest message in `store.state.message`, draft preserved (`clipboardFailuresReportHonestMessages`).
- Microphone key configure fails -> unbinds F13 shortcut and reports status (`failedMicrophoneKeyConfigurationUnbindsShortcut`).
- Microphone key request while `.checking` -> ignored (`microphoneKeyRequestIgnoredWhileAlreadyChecking`).
- Summon shortcut unavailable -> sets store message and marks status menu unavailable (`unavailableSummonShortcutReportsMessageInStore`).
- Wrong-order actions & stale `SpeechTaskID` events -> ignored by reducer (`wrongOrderAndStaleTaskEventsChangeNothing`).
- Dictation retry & discard -> first kept failure retries silently, second exposes Retry/Discard, discard resets state (`dictationRetryAndDiscardFlow`).
- `prepareForQuit()` during pending invocation capture -> unbinds shortcuts, clears invocation, cancels idle timer, releases mic key, unloads workers (`quitDuringPendingInvocationCaptureIsClean`).
- Early idle timer tick -> `syncIdleTimer()` reschedules remaining interval; wake checks against `CLOCK_MONOTONIC_RAW` (`automaticUnloadCountsSleepAndReschedulesEarlyTick`).
- Malformed preferences (`-1`, `999`) -> clamped cleanly by `Preferences` (`malformedPreferencesClampSafelyAndPositionResets`).

## `scripts/bundle-app.sh`
- Output inside `build/current`, `/Applications`, or `~/Applications` -> refused with exit 1 (`verify-bundle.py`).
- Release binaries or `Amapoani_AmapoaniUI.bundle` missing -> fails cleanly with staging directory removed via `trap EXIT`.
- Interrupt (`INT`/`TERM`) -> staging directory removed via `trap EXIT`.

## `SelfTestRunner` (`--self-test`)
- Missing `AppIcon.icns`, icon PNG, `.m4a` sample, license file (when inside `.app`), or `ahampo-speech` -> prints single-line JSON with `ok: false` and exits 1.
- `ahampo-speech --fake` stays alive -> closes stdin, sends `SIGTERM`, escalates to `SIGKILL` after 500 ms, verifies stopped.
- Uses an isolated temporary `UserDefaults` suite removed via `defer` and touches no window, status item, shortcut, `hidutil`, permission, or clipboard.
