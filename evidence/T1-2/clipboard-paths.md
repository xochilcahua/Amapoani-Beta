# Clipboard paths for T1-2 review fixes

## `enqueueCapture` exits after Copy

| Exit | Clipboard after Copy | Expected result | Expected clipboard | Test |
| --- | --- | --- | --- | --- |
| Snapshot protected | No Copy | `.protected(reason)` | Unchanged | `protectedClipboardIsReportedAndUntouched` |
| Snapshot failed | No Copy | `.snapshotFailed` | Unchanged | `failedSnapshotIsReportedAndUntouched` |
| Focus false before Copy | No Copy | `.failed` | Unchanged | `captureDoesNotCopyWhenFocusLostBeforeCopy` |
| Cancelled before Copy | No Copy | `.failed` | Unchanged | `captureDoesNotPressCopyWhenCancelled` |
| Focus false while waiting, no change | Unchanged | `.failed` | Unchanged | `captureRestoresNothingWhenFocusLostBeforeCopyChanges` |
| Cancelled while waiting, no change | Unchanged | `.failed` | Unchanged | `captureDoesNotRestoreWhenCancelledBeforeCopyChanges` |
| Deadline with no change | Unchanged | `.failed` | Unchanged | `captureReturnsFailedWhenCopyNeverChangesClipboard` |
| Copy returns false, clipboard changed | Changed by Copy | `.failed` | Original | `captureRestoresOriginalWhenCopyReturnsFalseAfterChange` |
| Copy returns false, clipboard unchanged | Unchanged | `.failed` | Unchanged | `captureDoesNotWriteWhenCopyReturnsFalseWithoutChange` |
| Copy changed, lost focus | Changed by Copy | `.failed` | Original | `captureRestoresOriginalWhenFocusLostAfterCopy` |
| Copy changed, cancelled | Changed by Copy | `.failed` | Original | `captureRestoresOriginalWhenCancelledAfterCopy` |
| Copy changed, text unreadable | Changed by Copy | `.failed` | Original | `captureRestoresOriginalWhenCopiedTextIsUnreadable` |
| Copy changed, expected mismatch | Changed by Copy | `.failed` | Original | `geckoStaleMarkerMismatchDoesNotReturnCopyText` |
| Copy changed, expected match | Changed by Copy | `.text` | Original | `severalItemsAndTypesAreRestoredAfterCapture` |
| Copy changed, external change after detection | External | `.failed` | External | `captureKeepsExternalClipboardChangeAfterCopy` |
| Copy changed, success path restore conflict | External | `.failed` | External | same |

## `enqueueCopyText` (user Copy)

| Clipboard state | Expected result | Expected clipboard | Test |
| --- | --- | --- | --- |
| Empty | `.copied` | New text | `copyWritesTextAndReadReturnsText` |
| Ordinary items | `.copied` | New text | `copyReplacesOrdinaryClipboardWithoutReading` |
| Concealed / oversized / promised | `.copied` | New text | `copyReplacesAnyClipboardWithoutSnapshot` |
| Restricted / failed read | `.copied` | New text | `copyReplacesAnyClipboardWithoutSnapshot` |
| Clear change-count mismatch | `.failed` | External change kept | `copyDoesNotOverwriteConcurrentChange` |
| Write failure | `.failed` | Whatever pasteboard holds | `copyReportsWriteFailure` |

`enqueueCopyText` never calls `Pasteboard.read()`.

## `SystemPasteboard.write`

| Case | Expected result | Expected clipboard | Test |
| --- | --- | --- | --- |
| Expected count matches | `.written` | New snapshot | `systemPasteboardWriteDoesNotClearTwice` |
| Expected count mismatch | `.changeCountMismatch` | Unchanged | `systemPasteboardWriteRejectsStaleChangeCount` |
| `writeObjects` fails | `.failed` | Original restored | `systemPasteboardWriteRestoresOriginalOnFailure` |

## Replacement failure

| Case | Expected result | Expected clipboard | Test |
| --- | --- | --- | --- |
| Fake pasteboard write fails after clear | `.failed` | Owner original restored | `temporaryTextWriteFailureRestoresOriginalWithFake` |
| Unique NSPasteboard write fails after clear | `.failed` | Owner original restored | `temporaryTextWriteFailureRestoresOriginalWithSystemPasteboard` |
