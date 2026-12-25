# W4-8: four last fixes

All four faults were confirmed. Each test failed before the fix and passes after it.

| Fault | Test |
| --- | --- |
| A remembered hide or Quit ran although the words were only in the Draft | `StopOnHideSecondAuditTests.rememberedPressIsDroppedWhenWordsAreOnlyInTheDraft` |
| A seek into a pause kept the word from before the seek | `SeekIntoPauseThirdAuditTests` |
| The shortcut showed a kept failed recording without the keyboard | `OwnerFocusTests`, `shortcutShowsAKeptFailedRecordingWithTheKeyboard` |
| `InvocationDestinationOwner` did not pass on that the paste was sent | `invocationDestinationOwnerTellsWhenThePasteIsSent` |

One existing test changed: `OwnerChangesTests.summonWhileFinishingHidesAfterTheWordsArrive` expected the hide without a Destination. It now expects the Capsule to stay open with the Draft and the next press to hide it, and is named `summonWhileFinishingStaysOpenWhenTheWordsAreOnlyInTheDraft`.

The seek fault had two more forms, fixed with it: a seek before the first word now reports the first word, and a seek beyond the prepared audio reports its word once the audio is there.

A remembered hide or Quit is also dropped when the recording held no words, because nothing was inserted.
