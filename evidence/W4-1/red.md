# W4-1 red record

Branch `t/W4-1`, base `3c7eb2d`, model SubQ Savant 1.4 Free.

Command: `swift test --filter 'Owner|ExpansionDirection|TimeLimit'` and the full `swift test`.
The full run has 21 new tests: 16 fail on purpose and 5 already pass.

## Stubs added to Sources

- `Sources/AmapoaniFeatures/Shell/ShellContracts.swift`: `CapsulePresenting.releaseKeyboard()` with an empty default. The shell never calls it yet.
- `Sources/AmapoaniFeatures/Dictation/DictationTimeLimit.swift`: `DictationSoundPlaying`, `DictationEnding` and `DictationTimeLimitNotifier`, which returns `nil` and never asks for a sound.

## Point 1: Undo during Dictation

`tests/AmapoaniCoreTests/OwnerUndoTests.swift`: 5 tests, all failing.

| Test | Why it fails |
| --- | --- |
| `undoDuringDictationTakesBackTypingAndKeepsWordsBeforeInsideAndAfter` | Undo pops the latest dictated insertion instead of the user's typing, and later dictated words are lost. |
| `undoDuringShortDictationKeepsPendingWordsAndTakesBackPaste` | Undo restores the whole Draft snapshot before the paste, losing the dictated words around it. |
| `undoWithoutAnyUserEditDuringDictationChangesNothing` | Undo removes the dictated text when the user made no edit. |
| `undoAfterDictationRemovesItAndKeepsUserEditsThenRedoRestores` | After the Dictation, Undo restores the last Dictation snapshot rather than removing the whole Dictation and keeping the user's `X`. |
| `thousandRandomInterleavingsMatchTheUndoLogModel` | The model keeps dictated insertions while undoing the last user edit; the reducer does not. First mismatch in sequence 0. |

## Point 2: Expansion direction

`tests/CapsuleLayoutTests/ExpansionDirectionTests.swift`: 4 tests, all failing.

| Test | Why it fails |
| --- | --- |
| `preferredDownwardGrowsBelowTheBarWithoutMovingIt` | `CapsulePlacement.place` ignores `preferredExpansion` and grows upward. |
| `barKeepsItsPlaceOnTwoScreensAtEveryEdgeAndInBothDirections` | With no room above, the bar is moved down to fit instead of using the other direction. |
| `noRoomUsesTheOtherDirection` | Same: the preferred upward placement shifts the bar down near the top edge. |
| `storedSettingChoosesTheDirection` | The stored `capsuleExpansion` value reaches the controller but not the placement result. |

## Point 3: Keys after the shortcut

`tests/CapsuleLayoutTests/OwnerKeyTests.swift`: 3 tests, 2 failing, 1 passing.
`tests/AppShellTests/OwnerFocusTests.swift`: 4 tests, 3 failing, 1 passing.

| Test | Why it fails |
| --- | --- |
| `commandAndControlVPasteInEveryStateThatTakesTheKeyboard` | Control-V has no route; only Command-V is handled. |
| `controlVInTheTextBoxPastesWithoutStealingPlainTyping` | Control-V returns `nil` in the text box. |
| `defaultFocusPolicyIsAfterShortcut` | `AppShellConfiguration` defaults to `.editingOnly`. |
| `launchMenuAndMouseDoNotTakeTheKeyboard` | Launch, menu and mouse reveal go through the same capture path that focuses the panel. |
| `hidingAndInsertingGiveTheKeyboardBack` | `AppShell` never calls `releaseKeyboard()` on hide or after a confirmed delivery. |

Already passing: `actionLettersFollowTheSharedShortcutModifier` (the Option modifier already routes the letters), `shortcutTakesTheKeyboardAndKeepsItForEveryActivity` (the shortcut path already focuses).

## Point 4: Time-limit sound

`tests/AppShellTests/TimeLimitSoundTests.swift`: 5 tests, 2 failing, 3 passing.

| Test | Why it fails |
| --- | --- |
| `timeLimitAsksForOneSoundOnlyAfterCaptureStopped` | The notifier stub asks for no sound and returns no message. |
| `timeLimitIsAnnouncedOnce` | No sound is asked for at all. |

Already passing: `timeLimitBeforeCaptureStopsAsksForNothing`, `stopCancelAndFailureNeverAskForTheSound`, `timeLimitKeepsTheTextAlreadyRecognised` (the reducer already keeps recognised text through pause and finish).

## Contradictions with committed tests

- `tests/AmapoaniCoreTests/DraftModelTests.swift`, `randomDraftSequencesMatchIndependentModel`, models the old rule that Undo during Dictation pops the dictated insertion. W4-1 changes that rule, so this model must change with the implementation. It was left untouched because this ticket writes new files only.
- `tests/CapsuleLayoutTests/GeometryTests.swift`, `expandsUpwardWhenNoRoomAboveShiftsDownJustEnoughThenReturns`, asserts that the bar moves down when there is no room above. W4-1 says the card uses the other direction instead. It was left untouched for the same reason.

## Gate

`swift build` passes. `python3 scripts/check-no-comments.py --changed main` reports no violations. The full `swift test` run fails only on the new W4-1 tests listed above.
