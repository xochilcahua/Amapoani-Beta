# W4-6 red tests: where dictated words go

The owner's current rule for `dictate-into-draft`:

> New Dictation enters at the Draft's cursor, or at the end if there is none. While a Dictation runs, its words always continue right after its last dictated words. Clicking, moving the cursor or editing anywhere never changes that place. To dictate somewhere else, the user stops, puts the cursor there and starts a new Dictation.

This branch still holds the older journey row with the click-moves-the-place wording. The owner's message of 23 December 2026 supersedes it; `tests/journeys/` was not changed.

## New tests

`tests/AmapoaniCoreTests/DictationPlaceTests.swift` (13 tests)

`tests/DictationTests/DictationPlaceFlowTests.swift` (2 tests)

Run: `swift test --filter DictationPlace`

## Results against the current Sources

| Point | Test | Result | Current behaviour |
| --- | --- | --- | --- |
| 1 | `editBeforeTheDictatedWordsKeepsTheNextWordsAfterThem` | red | After an edit the place jumps to the end of the Draft: `Alpha! one Omega. two`. |
| 1 | `editAfterTheDictatedWordsKeepsTheNextWordsAfterThem` | red | Same jump: `Alpha. one Omega! two`. |
| 1 | `editInsideTheDictatedWordsKeepsTheNextWordsAfterTheirEnd` | red | Same jump: `Alpha. oneX Omega. two`. |
| 1 | `deletingTheDictatedWordsKeepsTheNextWordsWhereTheyWere` | red | Same jump: `Alpha. Omega. two`. |
| 2 | `clicksSelectionsAndCursorMovesNeverMoveThePlace` | green | Already correct. |
| 3 | `afterStoppingANewDictationStartsAtTheMovedCursor` | green | Already correct; the second Dictation starts at the cursor. |
| 5 | `liveWordsShowWhereTheFinalWordsWillGo` | red | The preview stays at the last dictated words after a click, then jumps to the end after an edit (`10` instead of `6`), and the final words land at the end. |
| 5 | `livePreviewStaysAfterTheLastDictatedWordsAfterAClickAndAnEdit` (flow) | red | `previewLocation` is `12` after the edit instead of `11`. |
| 6 | `undoDuringDictationKeepsThePlaceAfterTheDictatedWords` | red | Undo sets the place to the end: `Base one Tail two`. |
| 6 | `redoDuringDictationKeepsThePlaceAfterTheDictatedWords` | red | Redo sets the place to the end: `Base oneX Tail three`. |
| 6 | `pasteDuringDictationCountsAsAnEditAndKeepsThePlace` | red | Paste sets the place to the end: `Base one TailX two`. |
| 7 | `spacingAndCapitalsFollowTheCursorRulesAtThePlace` | green | Already correct. |
| 7 | `emojiAndCombinedCharactersKeepWholePlaces` | green | Already correct. |
| 8 | `thousandRandomDictationsKeepSegmentsAtTheirPlace` | red | Run 0, step 5: after an edit inside the dictated words the next word goes to the end of the Draft instead of after the last dictated words. |
| 3 | `afterStoppingANewDictationStartsAtTheClickedCursor` (flow) | green | Already correct. |

## Contradicting committed tests (not changed)

- `tests/AmapoaniCoreTests/OwnerUndoTests.swift`, `thousandRandomInterleavingsMatchTheUndoLogModel`: its `UndoLogModel` sets `lockedPrefix = text.utf16.count` in `userEdit`, `paste`, `undo` and `redoLast`. That is the old rule where an edit moves the place to the end of the Draft. The new rule keeps the place right after the last dictated words.

No other committed test asserts the old placement rule. `tests/AmapoaniCoreTests/ReviewTests.swift`, `previewTextIsSeparateFromDraftThroughEditsCopyAndUndo`, expects the preview at the cursor after an edit before any word was dictated; that case is not named by the rule and is left as it is.

## Unsure / left as in `app/`

- Before the first dictated word, the place still follows the cursor, as the old app and `ReviewTests` do.
- No new event or effect was added. Clicks are the existing `selectDraft`, and a segment boundary is the observable cut point.

## Result

The place is one mark (`lockedPrefixLength`). It is set at the start of a Dictation and at the end of each dictated segment; every edit, Paste, Clear, Undo and Redo only shifts it. Undo and Redo during a Dictation lift the words dictated after the edit, change the text beneath them, and put the words back at the mark, so dictated words are never taken back.

The editor view no longer reports a new cursor before the typed text during a Dictation. Without this, a space typed at the place in front of another space counted as typed after it.

Tests changed:

- `OwnerUndoTests`, `UndoLogModel`: the lines that moved the place to the end now shift it. Undo and Redo of the model replay the log as well: the model used stored positions that are only right while dictated words always land after every edit. With words entering before an earlier edit, it removed dictated characters.
- `thousandRandomDictationsKeepSegmentsAtTheirPlace`: its model put text typed exactly at the place after the next words, against the rule. It now follows the rule and selects the replaced range first, as the editor does.
- `livePreviewStaysAfterTheLastDictatedWordsAfterAClickAndAnEdit`: it typed `!` exactly at the place and expected the place before it, against the rule. The edit is now at the end of text that follows the place.
- `previewTextIsSeparateFromDraftThroughEditsCopyAndUndo` passes unchanged.

The random Undo test also passed once with 20,000 sequences.

## Follow-up: the cursor while words arrive

Dictated words, the final words after Stop, and Undo or Redo of dictated words keep the cursor and selection on their text. A cursor exactly at the place moves along to the end of the new words. Undo and Redo of an edit put the cursor at that edit.

While an accent or other marked text is open, the editor holds arriving words back and shows them once it is committed. Before this, the commit sent the old editor text and deleted the words that had arrived. `tests/CapsuleLayoutTests/DictationPlaceTypingTests.swift` drives the real `CapsuleView` and `CapsuleTextView` unshown, without a window; it was red before the change.

Test changed: `DraftModelTests`, `DraftModel`. Its model put the cursor after the dictated words and restored the old cursor on Undo of a Dictation, against this rule.

A selection that exists when a Dictation starts collapses to its end, the place, without changing the text. A second Dictation without a click then continues after the first one's words.

Known and left as they are:

- Undo of an edit that held the only space before dictated words can leave two words without a space between them (`one` + typed ` and ` + `two`, Undo, gives `onetwo`).
- Forward delete inside a run of identical characters that spans the place can leave the place one character off, because the editor reports only the resulting text.
