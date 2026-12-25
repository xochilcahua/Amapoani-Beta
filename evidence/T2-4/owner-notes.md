# T2-4 owner notes

Pictures: `evidence/T2-4/screenshots/overview.png` shows every rendered state and phase in light (left) and dark (right) at 2x. Individual PNGs are beside it, named by state or phase and appearance. Regenerate with `./scripts/capsule-screenshots.sh`.

The HTML prototype was not rendered: this machine has no approved browser tool for offscreen HTML capture, and no new software was downloaded. `evidence/T2-4/comparison.md` lists the prototype and Capsule sizes and colours side by side.

## Visible differences from the prototype

- Typeface: the prototype loads Inter and JetBrains Mono from the network; the native views use the system font and the system monospaced font because the app makes no network requests and bundles no font. The owner decided system fonts stay.
- Icons: the prototype uses inline SVG paths; the native views draw matching paths with AppKit. Retry and Discard are new drawn icons because they are not in the prototype, with Retry before Discard.
- Shadow: the prototype uses two CSS shadows with blur and negative spread; the native views approximate them with two Core Graphics shadows over a slightly inset rounded path, so the falloff is close but not pixel-identical.
- Scrollbar: the prototype draws a 4 px CSS scrollbar; the native text view uses the system overlay scroller and only shows it while scrolling, so it is absent from static screenshots. The owner decided the system scroller stays.
- Motion: hover and active tints are immediate instead of 110–130 ms CSS transitions; Reduce Motion therefore has nothing to suppress. Increase Contrast strengthens borders, muted text and unspoken opacity.
- Progress hairline: the 2 px track and 4 px hover track match the prototype, and the 9 px scrub dot is drawn while hovering or dragging. It is not shown in the static pictures.
- The prototype's demo uses a fixed 560 px outer shell and different sample copy; the native views use the specified state widths and sample copy.

## New designs not in the prototype

- **Message line:** a quiet 11 pt muted line. While any message is shown the card widens as needed up to 360 pt and the text wraps to at most three lines; the bottom edge and horizontal centre stay in place unless a screen edge forces a clamp. Without a message the specified sizes are unchanged.
- **Failed transcription:** Retry and Discard icons sit at the left of the bottom row, Retry first, with the message line above. Retry is shown disabled if the store does not allow it yet. Expanded failure keeps the editable text above the message line.
- **Loading:** the timer slot shows muted "Loading…" and unavailable playback controls stay in place but dimmed.
- **Finishing and Delivering:** the timer slot shows muted "Finishing…" or "Delivering…"; disabled controls dim, and the destination label is in the Finish tooltip and accessibility help.
- **Selection reading notes:** the expanded text box shows the Draft for notes while the progress hairline and transport stay active for the Selection.
- **Context menu:** Voice, Speed presets, Language, Draft or Follow Along, and Settings. Its contents come from `CapsuleMenuModel`.
- **Empty draft:** the placeholder is "Type or paste text to read aloud…"; live expanded dictation shows "Listening…".
- **Live preview:** provisional dictation words are drawn dimmed at `previewLocation` without entering the Draft, Copy, undo or the VoiceOver text value. Compact states do not show the preview. The live preview pictures are `state-expanded-preview` and `state-expanded-preview-middle`; in the middle case the following Draft text moves right to make room while text storage keeps only the Draft.
- **Draft and Follow Along text box:** grows with its text from 72 pt to 108 pt, then scrolls whole lines with the 10 pt top and bottom insets kept.

## Decided by the owner

- System fonts stay (no bundled web fonts).
- The system overlay scroller stays.
- Retry appears before Discard.

## Question for the owner

1. **Preferred expansion setting.** The old "Upward / Downward" preference is still stored in `capsuleExpansion`, but the new Capsule always grows upward and only moves down just enough when there is no room above, then returns when collapsed. Should Settings hide or remove that setting, or should Downward have a distinct meaning in the new design?
