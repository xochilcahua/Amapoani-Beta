# W4-4 red record

Branch `t/W4-4`, base `main` at `09d4b62`, model SubQ Savant 1.4 Free.

30 new tests: 25 fail on purpose and 5 already pass. The full `swift test` fails only on the new tests below.
Already passing: `uneditedDraftResumesTheSameReading`, `emptyingTheDraftReportsNothingToRead`, `replacePasteSwapsTheWholeDraftAndOneUndoRestoresIt`, `insertPasteUsesTheCursorTheSelectionOrTheEnd`, `noSoundWhenThereIsTextPermissionIsMissingOrAModelIsNotSetUp`.

## Stubs added to Sources

- `Sources/AmapoaniCore/ReadingResume.swift`: `ReadingResumePoint`.
- `Sources/AmapoaniCore/CapsulePasteRouting.swift`: `CapsulePasteMode` and `CapsulePasteRouting.mode(for:)`, which returns `nil`.
- `Sources/AmapoaniCore/Domain.swift`: `SummonShortcut.commandControlA` with raw value 2.
- `Sources/AmapoaniCore/CapsuleAction.swift`: `passCommandKeyToFront(key:modifiers:)`.
- `Sources/AmapoaniCore/InteractionState.swift`: `ReadingRequest.resumeFromUTF16`, `ReadingRequest.resumeElapsedMilliseconds` and `InteractionState.draftResumePoint`.
- `Sources/AmapoaniFeatures/Shell/ShellContracts.swift`: `CommandKeyPassing`, plus the optional `commandKeyPassing` and `readingSound` dependency slots.
- `Sources/AmapoaniFeatures/Reading/ReadingContracts.swift`: `ReadingSoundPlaying`.
- `Sources/AmapoaniFeatures/Shell/AppShell.swift`: the new action case does nothing yet.

## Point 1: Continue after an edit

`tests/AmapoaniCoreTests/ContinueAfterEditTests.swift`: 10 tests, 8 failing.

| Test | Why it fails |
| --- | --- |
| `uneditedDraftResumesTheSameReading` | Already passes: an unchanged Draft resumes the same task. |
| `editAfterThePlaceKeepsTheSameWord` | No resume point is recorded. |
| `editBeforeThePlaceMovesTheSameWord` | No resume point is recorded. |
| `editAcrossThePlaceStartsAtTheChangedPart` | No resume point is recorded. |
| `deletingTheRestEndsQuietly` | It still asks for a new Reading instead of stopping quietly. |
| `emptyingTheDraftReportsNothingToRead` | Already passes: it stops and shows the message. |
| `followAlongShowsTheWholeEditedTextFromThePlace` | No resume point, so the edited text and its place cannot be shown. |
| `thePlaceIsMappedInTheFilteredTextTheReaderUses` | No resume point is recorded. |
| `emojiAndCombinedCharactersKeepTheWordBoundary` | No resume point is recorded. |
| `secondEditAndPlayMapsAgainFromTheNewPlace` | No resume point is recorded after the second edit. |

`tests/ReadingTests/ReadingFromPlaceTests.swift`: 3 tests, all failing.

| Test | Why it fails |
| --- | --- |
| `readingFromAPlaceAsksForTheWordAtAndAfterIt` | The engine is asked for the whole text from `alpha`, not from `gamma`. |
| `readingFromAPlaceContinuesTheTimeShown` | The time shown restarts at zero instead of continuing from 4 s. |
| `readingFromAPlaceInFilteredTextStartsAtTheKeptWord` | The engine is asked for the whole filtered text, not from `three`. |

## Point 2: Control only

`tests/CapsuleLayoutTests/ControlOnlyKeysTests.swift`: 6 tests, all failing.

| Test | Why it fails |
| --- | --- |
| `commandKeysInTheSmallCapsuleGoToTheAppInFront` | Command keys are handled by the Capsule, or dropped, instead of handed to the app in front. |
| `controlKeysKeepWorkingInTheSmallCapsule` | Control-V in compact playback pastes at the cursor instead of replacing the Draft. |
| `undoAndRedoInTheSmallCapsuleAreControlZAndControlShiftZ` | Control-Z and Control-Shift-Z do nothing; Command-Z is still taken by the Capsule. |
| `textBoxKeepsMacEditingKeys` | Control-Z in the text box does nothing. |
| `pasteButtonAndControlVAgree` | `CapsulePasteRouting.mode(for:)` is empty, so the button and Control-V cannot be compared. |
| `textBoxPasteAndControlVAgree` | `CapsulePasteRouting.mode(for:)` is empty, so the text box paste and Control-V cannot be compared. |

`tests/AppShellTests/OwnerChangesTests.swift`, `commandKeyFromTheSmallCapsuleReachesTheAppInFrontOnce`: the shell neither gives the keyboard back nor passes the key on, once.

## Point 3: Paste

`tests/AmapoaniCoreTests/OwnerPasteTests.swift`: 4 tests, 2 failing.

| Test | Why it fails |
| --- | --- |
| `pasteModeReplacesOnlyInTheSmallCapsuleWithoutDictation` | `CapsulePasteRouting.mode(for:)` returns `nil` in every state. |
| `replacePasteSwapsTheWholeDraftAndOneUndoRestoresIt` | Already passes. |
| `insertPasteUsesTheCursorTheSelectionOrTheEnd` | Already passes. |
| `pasteWhileDictatingInsertsAndKeepsEveryDictatedWord` | No paste mode is chosen while a Dictation runs. |

## Point 4: Summon

`tests/AppShellTests/OwnerChangesTests.swift`, 3 tests.

| Test | Why it fails |
| --- | --- |
| `summonShortcutHasAThirdStoredChoiceAndKeepsTheOldOnes` | The default without a stored value is still Option-Shift-Space. Stored 0, 1 and 2 already read back correctly. |
| `summonShortcutAgainHidesTheCapsuleWhileReading` | A second press leaves the Capsule visible with the Reading running. |
| `summonShortcutAgainHidesTheCapsuleWhileDictating` | A second press leaves the Capsule visible with the Dictation running. |

## Point 5: Sound with nothing to read

`tests/AppShellTests/OwnerChangesTests.swift`, 2 tests.

| Test | Why it fails |
| --- | --- |
| `nothingToReadAsksForOneSoftSoundWithTheMessage` | The message appears but no sound is asked for. |
| `emptyingTheDraftAfterAPauseAsksForOneSound` | The message appears but no sound is asked for. |
| `noSoundWhenThereIsTextPermissionIsMissingOrAModelIsNotSetUp` | Already passes, because no sound is ever asked for. |

## Point 6: Dictation while clicking and editing

Already covered by `tests/DictationTests/EditingAndWiringTests.swift`, `userEditsSurviveOneThousandRandomEditAndSegmentInterleavings`. Nothing was added.

## Contradictions with committed tests

These tests state the old rules. They were left untouched.

- `tests/CapsuleLayoutTests/CompactKeysTests.swift`: line 47 (Command-C copies), lines 48-49 (Command-Z undoes, Command-Shift-Z redoes), line 68 (Command-C with an empty Draft does nothing), lines 70-71 (Command-Z and Command-Shift-Z with an empty Draft do nothing), lines 86-87 (Command-C copies when the shared modifier is Option). Command keys now go to the app in front.
- `tests/CapsuleLayoutTests/OwnerKeyTests.swift`: line 40 (Command-V pastes in every state), line 41 (Command-V and Control-V are equal in every state; in compact playback Control-V now replaces the Draft).
- `tests/CapsuleLayoutTests/CapsuleShortcutsTests.swift`: line 102 (`summonOptions.count == 2`; there are now three).
- `tests/AmapoaniCoreTests/PreferencesTests.swift`: lines 77, 202, 213, 272 and 304 (the default shortcut is expected to be Option-Shift-Space; it is now Command-Control-A when nothing is stored).
- `tests/AppShellTests/AppShellTests.swift`: lines 84-87 (a summon while the Capsule is visible but not key stays visible; it now hides).

## Unsure

- Point 2: Command keys in an expanded read-only Follow Along were not named, so they stay as before and are not tested.
- Point 3: I read "small: replaces the Draft" as including Compact Playback. Only Control-V can reach it now, because Command-V is handed on.
- Point 4: I read "whatever it is doing" as hiding and cancelling a running Reading or Dictation. A Dictation that is already being delivered stays, as `dismiss()` does today.
- Point 1: the place is taken from the last spoken word range. When there is no such range, nothing is specified and nothing is tested.

## Gate

`swift build` passes. The full `swift test` fails only on the new tests above. `python3 scripts/check-no-comments.py --changed main` reports no violations.
