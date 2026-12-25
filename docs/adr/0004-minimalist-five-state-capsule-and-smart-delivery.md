# Minimalist Five-State Native AppKit Capsule and Smart Auto-Insert Delivery

We are rebuilding the Capsule UI natively in lightweight **AppKit** (no HTML/CSS/WebView) to match [Minimalist-Desktop-Capsule-Prototype.html](../specs/Minimalist-Desktop-Capsule-Prototype.html) across five states—Idle (`116×38`), Compact Dictation (`210×38`), Expanded Dictation (`360px` wide, auto-growing editable text), Compact Playback (`256×38`), and Expanded Follow-Along / Drafting (`360px` wide)—removing Review Transcript mode and adopting **Smart Auto-Insert** delivery.

## Context & Rationale
- The old Capsule carried visual clutter (permanent draft bar in Idle, Review Transcript screen, main-bar dropdowns, circular icon halos, chunky scrubber) and awkward T-shaped expansion.
- Native AppKit delivers instant launch, low memory, proper non-activating `NSPanel` focus preservation (essential for reading selections in Antigravity and `gemini.google.com`), and crisp macOS rendering.

## Behavioral Rules
- **Smart Auto-Insert:** Stopping Compact Dictation (`■`) automatically delivers into the verified external Destination and returns to Idle; expanding or editing inline does not change the Destination (owner, 23 December 2026); if no Destination exists, if the Dictation was started with the cursor in the open Draft, or if delivery fails/is unverified, the transcript lands in Expanded Drafting (State 5).
- **Live Editable Dictation (State 3):** Parakeet Ultra transcribes incremental segments; while a Dictation runs, its words always continue right after its last dictated words. Clicking, moving the cursor, or editing anywhere never changes that place and never loses user changes. Text typed or pasted exactly at the place stays before the next words. To dictate somewhere else, the user stops, puts the cursor there, and starts a new Dictation.
- **Follow Along (State 5):** Spoken words render at 100% opacity and unspoken words at 40%. Clicking anywhere in Follow Along text pauses playback and switches inline to the editable Draft; seeking happens via the flush `2px` bottom progress hairline (expanding to `4px` with a `9px` blue dot on hover). Pressing Play after editing re-synthesizes a fresh Reading snapshot from `00:00`; resuming without edits continues from the paused timestamp.
- **Notes while listening:** When Reading comes from an external Selection, the expanded text box is the Draft, a note-taking space. Clicking or typing there never pauses or changes the Reading. Follow Along for a Selection can be switched on from the context menu. The Follow Along rules above apply to a Reading of the Draft.
- **Failed transcription:** The app retries once by itself, silently. If that fails too, it keeps the recording and offers Retry and Discard. A recording without speech is not a failure.
- **Pause:** The Pause button keeps Follow Along on screen. Only a click on the text switches to editing.
- **Text entry in the Draft:** A new Dictation starts at the cursor, or at the end if there is none. The Paste button replaces the whole Draft. Command–V inserts at the cursor or replaces the highlighted part. One Undo reverses any of them.
- **Secondary Controls:** Voice, speed, optional language override (default Auto), and Settings live in both the Capsule right-click context menu and the menu-bar icon menu.

## Considered Options
- **Click on a Selection's text to pause and copy it into the Draft:** Rejected by the owner on 23 December 2026. The text is already visible in the other app, and the copy would displace the user's notes. The cost is that a Selection shows no word highlighting unless the user switches Follow Along on.
- **Discard a recording after the second failure:** Rejected. Up to 10 minutes of speech cannot be recovered, and two quick failures often share a cause, such as low memory, that is gone a minute later.
- **Dictation replaces the Draft:** Rejected. It inserts at the cursor, so that notes and Dictation can be mixed. Only the Paste button replaces everything.

## Consequences
- `GLOSSARY.md` is updated to reflect the new `Follow Along`, `Smart auto-insert`, and `Capsule` semantics.
- Existing `capsule-layout` tests are replaced with tests matching the five-state bottom-anchored geometry.
