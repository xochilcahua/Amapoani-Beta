# W4-1 keyboard map

Checked against `docs/guide.md`, `Sources/AmapoaniUI/Capsule/CapsuleKeyboard.swift`, and `Sources/AmapoaniFeatures/Shell/AppShell.swift` with default focus policy `afterShortcut` and default shared modifier `Control`. When the user switches the shared modifier to `Option` in Settings → Shortcuts, the letter shortcuts follow `Option` instead of `Control`.

| Key | Idle | Compact Dictation | Compact Playback | Expanded (Draft / Follow Along / Dictation) |
| --- | --- | --- | --- | --- |
| Option–Shift–Space (global) | Hide if Capsule is key window or still awaiting shortcut focus; otherwise show and focus (within 120 ms even if capture hangs) | Show and focus panel | Show and focus panel | Show and focus editor (if editable) or panel |
| Control–S | Read aloud (Selection, else Draft) | Ignored | Ignored | Read Draft when expanded idle; ignored during active reading or dictation |
| Control–D | Start dictation | Ignored | Ignored | Ignored (no separate review mode in Amapoani 2.0) |
| Control–E | Open expanded Draft and focus editor | Ignored | Switch to Draft and focus editor | Switch to Draft and focus editor (when reading) |
| Control–C / Command–C | Copy whole Draft with `"Copied"` message (ignored when empty) | Copy whole Draft with `"Copied"` message (ignored when empty) | Copy whole Draft with `"Copied"` message (ignored when empty) | Copy Draft when `.copy` is enabled (`Command–C` uses native editor when editing) |
| Control–K | Clear Draft (ignored when empty) | Disabled during dictation | Clear Draft (ignored when empty) | Clear Draft when `.clear` is enabled (disabled during dictation) |
| Control–T | Expand/collapse (when `.expandCollapse` enabled) | Toggle expansion | Toggle expansion | Collapse |
| Command–Z | Undo last Draft edit when available (ignored when empty and nothing to undo) | Undo last user edit when available | Undo last Draft edit when available | Undo last Draft edit when text editor is editable (during dictation: undoes last user edit, keeps dictated words) |
| Command–Shift–Z | Redo Draft edit when available | Redo user edit when available | Redo Draft edit when available | Redo Draft edit when text editor is editable |
| Command–V | Paste (replace whole Draft) | Paste at cursor | Paste at cursor | Paste at cursor when text editor is editable |
| Control–V | Paste (replace whole Draft) | Paste at cursor | Paste at cursor | Paste at cursor when text editor is editable |
| Return | Ignored | Finish dictation (or Retry when failed) | Stop playback | Finish dictation / Retry when failed / Stop playback (when not editing text; inserts newline when editing text) |
| Space | Ignored | Pause / resume dictation | Pause / resume playback | Read Draft (idle) / pause or resume (active) when not editing text; inserts space when editing text |
| Escape | Hide and `releaseKeyboard()` | Cancel dictation (or Discard when failed) | Cancel reading | Cancel dictation / Discard when failed / Cancel reading / Hide when idle |
| Left / Right | Ignored | Ignored | Seek −5 s / +5 s | Seek −5 s / +5 s when not editing text and playback has duration |
| Command–Return | Ignored | Ignored | Ignored | Not mapped (no separate transcript review mode in Amapoani 2.0; Draft editing inserts directly) |

Notes:
- Launch, menu-bar **Show Capsule**, Services, and app reopen do not take the keyboard.
- After the global shortcut (or microphone key shortcut), `AppShell` starts Destination and Selection capture and takes keyboard focus as soon as capture finishes or after at most 120 ms (≤ 150 ms) if capture hangs. Late captures remain valid for the app used before because `InvocationDestinationOwner` checks `focusLossCount`, and both `DesktopSelectionReader` and `DesktopDeliverer` query `AXFocusedUIElement`/`AXFocusedWindow` on that app's `AXUIElementCreateApplication(pid)` handle (not system-wide).
- Pressing the shortcut again quickly or hiding within 150 ms cancels the pending focus deadline and calls `releaseKeyboard()`.
- `releaseKeyboard()` resigns key focus on the non-activating panel without calling `NSRunningApplication.activate`, unless `beginInlineEditing()` activated `NSApp`, in which case it calls `previousApplication.activate()` without `.activateAllWindows`.
