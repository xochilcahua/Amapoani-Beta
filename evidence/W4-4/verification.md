# W4-4 verification

Model: SubQ Savant 1.4 Free. Branch `t/W4-4`.

## Criterion to test

| Criterion | Tests |
| --- | --- |
| 1. Play after an edit continues at the same word | `ContinueAfterEditTests` (`editAfterThePlaceKeepsTheSameWord`, `editBeforeThePlaceMovesTheSameWord`, `editAcrossThePlaceStartsAtTheChangedPart`, `deletingTheRestEndsQuietly`, `followAlongShowsTheWholeEditedTextFromThePlace`, `thePlaceIsMappedInTheFilteredTextTheReaderUses`, `emojiAndCombinedCharactersKeepTheWordBoundary`, `secondEditAndPlayMapsAgainFromTheNewPlace`), `ContinueAfterEditSentenceTests.withoutWordTimesResumeStartsAtCurrentSentence`, `ReadingFromPlaceTests` (3), `ReadingFromPlaceLanguageTests.readingFromMiddleKeepsLanguagePerSentence` |
| 2. Control keys only in the small Capsule; Command keys reach the app in front | `ControlOnlyKeysTests` (`commandKeysInTheSmallCapsuleGoToTheAppInFront`, `controlKeysKeepWorkingInTheSmallCapsule`, `undoAndRedoInTheSmallCapsuleAreControlZAndControlShiftZ`, `textBoxKeepsMacEditingKeys`, `followAlongTakesOnlyCommandC`), `OwnerChangesTests.commandKeyFromTheSmallCapsuleReachesTheAppInFrontOnce`, `FocusAccessibilityTests.keyboardRoutesExistForEveryControlAndMapToActions` |
| 3. Paste button and Control-V agree | `OwnerPasteTests` (`pasteModeReplacesOnlyInTheSmallCapsuleWithoutDictation`, `replacePasteSwapsTheWholeDraftAndOneUndoRestoresIt`, `insertPasteUsesTheCursorTheSelectionOrTheEnd`, `pasteWhileDictatingInsertsAndKeepsEveryDictatedWord`), `ControlOnlyKeysTests` (`pasteButtonAndControlVAgree`, `textBoxPasteAndControlVAgree`) |
| 4. Command-Control-A is the third choice and the default | `OwnerChangesTests.summonShortcutHasAThirdStoredChoiceAndKeepsTheOldOnes`, `CapsuleShortcutsTests` (three summon options), `PreferencesTests` (default shortcut), `AdditionalTests` (shortcut key code) |
| 5. Summon and microphone hide only when idle or reading | `OwnerChangesTests` (`summonShortcutAgainHidesTheCapsuleWhileReading`, `summonAndMicrophoneKeepDictationAndFocusCapsuleInEveryDictationPhase`), `AppShellTests` (summon and microphone while visible but not key) |
| 6. Soft sound with nothing to read | `OwnerChangesTests` (`nothingToReadAsksForOneSoftSoundWithTheMessage`, `emptyingTheDraftAfterAPauseAsksForOneSound`, `noSoundWhenThereIsTextPermissionIsMissingOrAModelIsNotSetUp`) |
| 7. Contradicting old lines changed | `CompactKeysTests`, `OwnerKeyTests`, `CapsuleShortcutsTests`, `PreferencesTests`, `AppShellTests` 84-87 |
| 8. Guide | `docs/guide.md`: keys, summon shortcut, Paste, Play after an edit |
| 9. Shortcut deadline test is not load dependent | `CompactKeysAndDeadlineTests.shortcutTakesKeyboardWithin150msWhenCaptureHangsAndKeepsLateAnswer`: injected clock proves focus is not requested at deadline - 1 ns and is requested at deadline, while capture still hangs; a real-time check allows deadline + measured main-actor baseline + 50 ms |

## Additional old tests adjusted

These tests stated the old rules and failed after the change. Only the contradicting expectations changed.

- `FocusAccessibilityTests.keyboardRoutesExistForEveryControlAndMapToActions`: the Paste hint is `⌃V`, and Command-V, Command-Z and Command-Q in the small Capsule now pass to the app in front instead of doing nothing.
- `RobustnessTests.viewHandlesKeyWithoutStateAndIgnoresDisabledActions`: Command-Q and Command-Z in Idle now record pass-to-front actions.
- `ReviewRound2Tests.focusPolicyAfterShortcutFocusesOnShortcutCaptureAndSpeechStart`, `ReviewRound3Tests.expandedCapsuleShownAgainFocusesEditorInBothPolicies`, `OwnerFocusTests.hidingAndInsertingGiveTheKeyboardBack`: the first summon now hides a visible Idle Capsule under rule 5. The tests hide first (or keep the already visible Capsule) so their focus and keyboard-release intent is unchanged.

## Ten parallel-mode AppShellTests runs

All ten runs of `swift test --filter AppShellTests` passed, each `101 tests in 12 suites`. Swift Testing runs them in parallel by default.

## Only a live check can prove

- A real `CGEvent` reaches the frontmost app once, and does nothing without Accessibility permission or another app.
- The real global shortcut Command-Control-A registers, shows and hides, and the failure message appears when registration is refused.
- The Pop sound is audible, low and short, and clearly different from the Tink time-limit sound.
- The real pasteboard, real focus return, real microphone key, and real Dictation delivery.

The live adapters were compiled and connected but never run against the owner's desktop.
