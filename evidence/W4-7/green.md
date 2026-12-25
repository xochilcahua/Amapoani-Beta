# W4-7 green tests

Model: SubQ Savant 1.4 Free

Run on the final commit:

```
swift package clean
swift build
swift test
python3 -m unittest discover -s tests/scripts
python3 scripts/check-no-comments.py --changed main
```

Results: build passed, every Swift test suite passed, 54 script tests passed (1 skipped), 0 comment violations.

## Test per fault

| Fault | Test | Result |
| --- | --- | --- |
| 1 | `CommandBeforeMenuSecondAuditTests` (Command-Q passed on, Quit menu would take it, Command-Control-A left alone, expanded Edit menu, Settings unaffected) | passed |
| 2 | `KeptRecordingSecondAuditTests` (Escape hides, recording kept, Discard still deletes, no Escape hint) | passed |
| 3 | `RetryResetSecondAuditTests` (manual Retry resets the Dictation engine once, automatic retry does not) | passed |
| 4 | `ResumeAtLastWordSecondAuditTests` (pause between sentences keeps the last word, the guess is still used when no word was spoken) | passed |
| 5 | `PausedSeekSecondAuditTests` (paused seek reports the new word and time, playback stays paused) | passed |
| 6 | `CommandKeyCodeSecondAuditTests` (Delete, Plus, Up and Left keep their key codes, a layout letter keeps the physical code, the wait ends when the app arrives or at 300 ms) | passed |
| 7 | `LateDeliverySecondAuditTests` (a slow delivery is confirmed, a real failure keeps the words) | passed |
| 8 | `StopOnHideSecondAuditTests` (Stop on the first press from every entry, wait while finishing or delivering, failure stays visible, failed recording hidden and kept, fast presses, Draft across summon, idle and reading hide) and `OwnerChangesTests` | passed |

The old `ReadingPlaybackTests.pausedSeekAndSpeed` was changed for the new paused-seek behaviour, as W4-7 allows. `AppShellFaultTests`, `ReviewRound2Tests` and `OwnerChangesTests` were changed from hide-cancels to the Stop-on-hide rule. `EscapeAfterStopAuditTests` and `FocusAccessibilityTests` were changed for the Escape rule. `TransitionTests` and `RandomSequenceTests` now model a hide that keeps a failed recording.

## What only a live check can prove

- That the real main menu is bypassed while the small Capsule is key, with a real Command-Q.
- That the previous app really comes forward after expanded editing and receives the original key within 300 ms.
- That a real paste is confirmed after the limit without the words also landing in the Draft.
- How the resumed reading sounds at the last word, and how a paused seek looks on the time bar.
- A real Quit through `applicationShouldTerminate`, and that the next Quit ends the app.
