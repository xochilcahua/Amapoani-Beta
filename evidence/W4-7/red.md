# W4-7 red tests

Model: SubQ Savant 1.4 Free

The new tests were run before any fix:

```
swift test --filter 'KeptRecordingSecondAuditTests|ResumeAtLastWordSecondAuditTests|PausedSeekSecondAuditTests|LateDeliverySecondAuditTests'
```

Result: the red tests below fail, their guards pass. Build: 24 s, tests: 4 s.

## Old tests that asserted the old behaviour

| File:line | Old expectation | Why it is wrong now | What happened |
| --- | --- | --- | --- |
| `tests/CapsuleLayoutTests/EscapeAfterStopAuditTests.swift:91-106` | Escape on a kept failed recording is `.discardDictation` and ends the activity | Escape must only hide; only Discard deletes | Changed, as W4-7 asks: now expects `.hide` and a kept recording |
| `tests/CapsuleLayoutTests/FocusAccessibilityTests.swift:197` | Escape on a failed state is `.discardDictation` | Same rule | Changed to `.hide` |
| `tests/ReadingTests/ReadingPlaybackTests.swift:395` | After a seek while paused, no progress is reported (`pausedSeekAndSpeed`) | A paused seek must report the word and time of the new place | Not changed; it contradicts the new test `PausedSeekSecondAuditTests.pausedSeekReportsTheNewPlace` and must be revisited with the fix |

## New red tests and why they fail today

| Fault | Test | Fails today because |
| --- | --- | --- |
| 2 | `KeptRecordingSecondAuditTests.escapeHidesFailedRecording` | `CapsuleKeyRouter.action` returns `.discardDictation` for Escape on a failed state |
| 2 | `KeptRecordingSecondAuditTests.hidingKeepsTheRecording` | `.hide` does nothing while a dictation activity exists, so the Capsule stays visible |
| 2 | `KeptRecordingSecondAuditTests.escapeIsNotTheDiscardKey` | `CapsuleKeyRouter.route(for: .discard)` is still Escape |
| 4 | `ResumeAtLastWordSecondAuditTests.pauseBetweenSentencesKeepsTheLastWord` | A progress event with no word overwrites the last word, so the resume place is the elapsed-time guess (23) instead of the last word (7) |
| 5 | `PausedSeekSecondAuditTests.pausedSeekReportsTheNewPlace` | `ReadingCoordinator.seek` reports progress only when playing, so the word stays at the old place while the time moves |
| 7 | `LateDeliverySecondAuditTests.slowDeliveryIsConfirmed` | The 0.2 s delivery limit cancels a delivery that was already sent; the outcome is `.failed` and the words are also put in the Draft |

## Guards that pass today and must keep passing

- `KeptRecordingSecondAuditTests.discardStillDeletesTheRecording`
- `ResumeAtLastWordSecondAuditTests.noWordEverSpokenUsesTheGuess`
- `PausedSeekSecondAuditTests.pausedSeekDoesNotResume`
- `LateDeliverySecondAuditTests.failedDeliveryKeepsTheWords`
