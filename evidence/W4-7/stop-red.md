# Stop on hide: red tests

Model: SubQ Savant 1.4 Free

New file: `tests/AppShellTests/StopOnHideSecondAuditTests.swift`.

Command:

```
swift test --filter StopOnHideSecondAuditTests
```

Result before any fix: the suite builds, 7 tests run, 6 fail and the idle/reading guard passes. Total 44.7 s, of which the test run is 0.1 s.

## Old tests that assert the old behaviour

| File:line | Old expectation | Why it is wrong now |
| --- | --- | --- |
| `tests/AppShellTests/AppShellFaultTests.swift:29` `hideWhileRecordingCancelsDictationAndHides` | Hide while recording cancels the Dictation and hides the Capsule | The first press while recording must Stop, keep the Capsule open, and never cancel |
| `tests/AppShellTests/OwnerChangesTests.swift:141` `summonAndMicrophoneKeepDictationAndFocusCapsuleInEveryDictationPhase` | The shortcut and microphone key only take focus in every Dictation phase, including recording, paused and failed | Recording and paused must Stop on the first press; a failed recording must hide and be kept |
| `tests/AppShellTests/ReviewRound2Tests.swift:131` `focusPolicyEditingOnlyNeverFocusesInIdleOrCompact` | Hide during recording then summon leaves an idle Capsule to edit | Hide during recording now Stops, so the Capsule is no longer idle |
| `tests/AppShellTests/ReviewRound2Tests.swift:155` `focusPolicyAfterShortcutFocusesOnShortcutCaptureAndSpeechStart` | Hide during recording then summon continues from idle | Same reason |
| `tests/AppShellTests/ReviewRound2Tests.swift:214` `startDictationDoesNotPerformLateShellDestinationCapture` | Hide during recording ends the invocation | Hide during recording now Stops and keeps the Capsule and invocation open |
| `tests/CapsuleLayoutTests/EscapeAfterStopAuditTests.swift:92` `escapeOnFailedRecordingDiscards` | Escape on a failed kept recording discards it | A failed recording must be hidden and kept; only Discard deletes it |
| `tests/CapsuleLayoutTests/FocusAccessibilityTests.swift:197` | Escape on a failed state is `.discardDictation` | Same rule |

These were not changed.

## New red tests and why they fail today

| Test | Fails today because |
| --- | --- |
| `firstPressStopsThenTheNextPressHidesOrQuits` | The shortcut, microphone key, menu hide and Quit still hide, cancel or terminate on the first press instead of finishing the Dictation |
| `pressWhileFinishingOrDeliveringWaits` | Nothing remembers the second press, and Quit terminates at once; the hide or quit after the text arrives never happens |
| `failureStaysVisibleWithRetry` | The first press already cancelled and hid, so the later failure events are ignored |
| `hidingFailedRecordingKeepsIt` | The shortcut focuses instead of hiding, and menu hide returns early for a failed recording |
| `twoFastPressesKeepWords` | The first press cancels, the second hides, and Quit terminates; no words are kept |
| `noDestinationKeepsTheDraftAcrossSummon` | The first press cancels and hides, so the Draft is empty |

## Guard that passes today

- `idleAndReadingStillHide`: while idle or reading, the shortcut and microphone key hide as before.

## Not sure

- Quit on a failed kept recording: the owner has not said whether it should ask, hide or quit. I test only that a failure after the first press stays visible with Retry and Discard, and that the three hide entries hide and keep it.
- "After the text has arrived" for a Destination: I wait for `deliveryCompleted`, not only for `dictationFinished`, because the words are not in the Destination until then.
- Quit needs no new interface for these tests: `handle(.quit)` plus `FakeAppTerminator` shows whether the app ended, and the Dictation fakes show whether the text was kept.
