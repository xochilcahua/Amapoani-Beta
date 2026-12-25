# T1-2 evidence

`bash evidence/T1-2/run-gate.sh` runs the gate from a clean build, then runs `faults.py` and writes `gate.txt` and `faults.txt`.

The live probe (`scripts/probe-selection.sh`) was not run here. The orchestrator runs it with the owner after granting Accessibility and Clipboard access.

## Criteria to tests

| Criterion | Test |
| --- | --- |
| Electron and CEF detected by frameworks; Chromium/Chrome woken | `electronIsDetectedFromBundleFrameworks`, `cefIsDetectedFromBundleFrameworks`, `chromeIsDetectedAndWoken` |
| Retry only once per process launch, 100 ms later failures, PID reuse | `wakeUpRetryRunsOncePerProcessAndAgainAfterPIDReuse` |
| Empty text field falls through to page selection without Copy | `emptyComposerWithHighlightedPageTextReturnsPageText`, `emptyComposerWithoutPageSelectionReturnsEmptyWithoutCopy` |
| Parent search reaches 64 levels, ends on cycles | `parentChainFortyLevelsDeepFindsWebSelection`, `parentChainSixtyFiveLevelsDeepEndsCleanly`, `cyclicParentTreeEndsCleanly` |
| Password fields, Secure Input and missing permission refused | `passwordFieldSelectionIsRefused`, `secureInputRefusesSelectionReading`, `missingAccessibilityTrustReportsPermissionMissing`, `secureInputBlocksCaptureCheckAndDelivery`, `protectedFieldCannotBeCaptured` |
| Clipboard serialised under 1,000 concurrent operations | `concurrentTemporaryWritesNeverLoseOriginalClipboard` |
| Multi-item clipboard restored, outside changes kept | `severalItemsAndTypesAreRestoredAfterCapture`, `outsideClipboardChangeIsKept` |
| Protected and failed clipboard snapshots reported, untouched | `protectedClipboardIsReportedAndUntouched`, `failedSnapshotIsReportedAndUntouched`, `clipboardReadAndCopyRespectProtection`, `protectedClipboardReportsProtectionAndLeavesClipboardUntouched`, `failedClipboardSnapshotReportsSnapshotFailure` |
| Gecko page markers verified by Copy and restored | `geckoPageMarkerIsVerifiedByCopyAndRestored`, `geckoStaleMarkerMismatchDoesNotReturnCopyText` |
| Delivery rechecks Destination and reports outcomes | `sameFieldDeliversAndDestinationSurvivesEndedScope`, `changedFieldContentsRejectsDelivery`, `changedFocusedFieldRejectsDelivery`, `closedApplicationRejectsDelivery`, `movedCursorRejectsDelivery`, `unverifiableInsertionReportsUnverified` |
| Destination handles survive scope end and release with Destination | `destinationRetentionIsHeldOnlyWhileDestinationLives` |
| Accessibility calls run off the main thread | `accessibilityCallsRunOffMainThread` |
| Microphone key matches vendor, merges/removes only own pair, bounded quit | `matchingPropertiesTargetAppleKeyboardsOnly`, `configureAddsOwnPairWhileKeepingExistingMappings`, `configureRemovesOnlyOwnPairAndKeepsExistingMappings`, `releaseOnQuitWaitsAtMostFiveHundredMillisecondsWhenHIDUtilityHangs`, `microphoneKeyLeavesStateAloneWhenHIDFails` |
| Global shortcut key bindings | `shortcutsBindAndRouteSummonAndMicrophoneKeys` |

## Carried over and dropped

Carried over: Gecko page markers and Copy fallback, selection Copy fallback, Chromium/Electron wake, password/Secure Input guards, clipboard restoration and protected clipboard refusal, vendor-based Apple keyboard matching and owned pair handling.

Moved to T1-1: skip lists.

Dropped here: activation-time Gecko pre-warm and last-external-app memory, because the frozen `Applications` protocol has no activation stream. Selection validates the current frontmost app and destination focus on every operation.

## Review follow-up

- Gecko activation warm-up and last-external memory: `geckoActivationWarmsOncePerProcessOffMainWithPermission`, `geckoActivationDoesNotWarmWithoutAccessibilityPermission`, `readingUsesRememberedExternalAppWhenAmapoaniIsFrontmost`, `deliveryWorksWhenAmapoaniIsFrontmost`, `geckoMarkerRangeTextIsReadAndVerified`, `fieldWebSelectionFallbackReadsMarkerWhenRangeStringFails`, `fieldWebSelectionFallbackReadsMarkerWhenSelectionRangeIsMissing`.
- Delivery focus recheck after menu search: `deliveryChecksFocusAgainAfterMenuSearchBeforePasting`.
- Microphone ownership and unowned conflict: `microphoneKeyRecordsOwnershipBeforeSetAndClearsAfterFailure`, `microphoneKeyDoesNotClaimUnownedExistingPair`, `microphoneKeyHonorsOwnershipMarkerWhenAbortingHalfAppliedMapping`.
- Clipboard capture exits, user Copy and SystemPasteboard writes: `evidence/T1-2/clipboard-paths.md`, plus `outsideClipboardChangeIsKeptWithOwnershipResult`, `accessibilityCallsRunOffMainThread`, `captureDestinationUsesCaptureTimeLimit`.

## Final re-check

- Already-front Gecko warm-up at reader start and retry until `AXRole == AXApplication`: `geckoAlreadyFrontmostAtStartupIsWarmed`, `geckoWarmTimeoutIsRetriedOnNextActivation`.
- Single pasteboard replacement with owner snapshot restored on failure: `temporaryTextWriteFailureRestoresOriginalWithFake`, `temporaryTextWriteFailureRestoresOriginalWithSystemPasteboard`.
