# T2-4 exit and failure paths

| Type | Exit or failure path | Test |
| --- | --- | --- |
| `CapsulePlacement.place` | No screens, zero or negative size, non-finite size, zero/negative usable frame | `placementFailurePathsReturnNil` |
| `CapsulePlacement.place` | Screen removed, anchor off every screen, mouse/main fallback, tiny scaled displays, every edge | `removedDisplayFallsBackToRemainingScreen`, `staysOnScreenForEveryEdgeScaleAndTinyDisplay`, `expandsUpwardWhenNoRoomAboveShiftsDownJustEnoughThenReturns` |
| `CapsulePlacementController` | No screens, display removed, drag past edge, reset anchor, preferred downward ignored | `placementControllerWithoutScreensReturnsNil`, `positionControllerDragsClampsAndSurvivesDisplayRemoval` |
| `CapsuleView.update` | Repeated identical state, elapsed-only updates, wrong-order transitions, reentrant update during size change | `updateIsIdempotentAndChangesOnlyWhatDiffers`, `updateHandlesWrongOrderAndReentrantCalls` |
| `CapsuleView.update` | Text composition in progress defers store text; same state reapplied after composition ends | `typingKeepsCursorAndScrollAndProtectsMarkedText` |
| `CapsuleView.update` | Invalid spoken range, cursor and selection out of bounds; empty draft and empty dictation placeholders | `invalidRangesAreClampedAndEmptyDraftShowsPlaceholder` |
| `CapsuleView` delegates | Hidden editor ignores edits; delegate calls from another text view ignored; programmatic updates emit nothing | `programmaticUpdatesAndWrongDelegateObjectsEmitNothing` |
| `CapsuleView` actions | Key without applied state, unknown key, disabled command, composing and repeat keys | `viewHandlesKeyWithoutStateAndIgnoresDisabledActions`, `keyboardRoutesExistForEveryControlAndMapToActions` |
| `CapsuleButton` | Disabled press, accessibility press disabled, called twice, hidden | `buttonPressIsIgnoredWhenDisabledAndCanBeCalledTwice` |
| `CapsuleScrubberView` | Zero total, disabled, non-finite fraction, fractions outside 0...1, extreme deltas, accessibility increment/decrement | `scrubberFailurePathsAndAccessibility` |
| `CapsuleMenu` | Empty voices, invalid or duplicate speed presets, out-of-range speed, disabled Settings, no handler | `menuFailurePathsAreSafe` |
| `CapsuleSnapshot` | Invalid scale, negative or non-finite scale, missing directory, directory target leaves no partial file, huge text bounded | `snapshotWriteSucceedsAndFailuresLeaveNoPartialFile`, `snapshotHugeTextStaysBoundedAndViewHandlesIt` |
| `CapsulePanel` | Never visible or key in tests; focus allowed only for inline editing; frame round-trip with shadow inset; action forwarding | `panelNeverTakesFocusInIdleOrCompactAndOnlyForInlineEditing`, `panelForwardsActionsAndKeepsShadowFrameWhenHidden` |
| `CapsuleTextView` | Allows no private undo; undo, redo and paste emit store actions; paste leaves text unchanged | `undoRedoAndPasteGoToTheStore` |
| `CapsuleView` preview | Dimmed preview drawn without entering text storage, Copy, undo or VoiceOver value; typing sends only the Draft; hidden while compact | `previewTextIsDrawnOutsideStorageAndTypingSendsOnlyDraft` |
| `CapsuleMenu` mode items | Selection reading switches via `showFollowAlong` and `showDraft` | `readingSourceAndFollowAlongDraftMenuActions` |
| `CapsuleView` scroll | Follow Along stops auto-scrolling after a user scroll for 3 seconds, then resumes | `followAlongScrollsToSpokenWordUnlessUserScrolledInLastThreeSeconds` |
| `CapsuleView` echo queue | Late store echo ignored; segments between keys win; composition kept | `lateStoreEchoDoesNotEraseNewerTyping`, `storeSegmentsBetweenKeystrokesWinOverOlderEchoes`, `lateEchoAndCompositionKeepMarkedText` |
| `CapsuleTextView` preview | Middle preview reflows following text in drawing; clicks map to Draft; storage and actions stay Draft-only | `previewInMiddleMovesFollowingTextInDrawingAndMapsClicks` |
| `CapsuleView` hit testing | Buttons win over scrubber overlap; scrubber keeps free bottom edge | `scrubberFreeBottomEdgeAndButtonsWinHitTesting` |
| `CapsuleKeyboard` | Space and Return play/pause/stop unless editing text | `spaceAndReturnWorkUnlessEditingText` |
| `CapsulePlacement` | Collapse at screen edges returns to old x | `placementReturnsToOldXAfterCollapseAtEdges` |
