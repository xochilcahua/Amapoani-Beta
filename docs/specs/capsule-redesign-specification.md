# Desktop Capsule Redesign Specification (Whisper + Kokoro)

This document summarizes all UI/UX decisions and changes from the original floating capsule design to the new flat minimalist specification. Use `capsule_prototype.html` as the visual and behavioral reference.

---

## 1. Visual Direction & Core Principles

* **Pure 2D Flat Minimalism:** Remove all skeuomorphic/pseudo-tactile clutter—no circular icon halos, no pill-inside-a-pill nesting, no frosted glass, and no bulky button tiles.
* **Tighter Geometry (Less Pill-Shaped):** Replace the full-pill shape and awkward "T-shaped" drawer ears with a single unified rectangle using **`border-radius: 6px`**. When expanded, the card extends vertically at a consistent width (`360px`), separated from the control bar by a `1px` solid horizontal divider.
* **Crisper Elevation & Edge Definition:** Keep a subtle drop shadow, but tighten its spread and pair it with a crisp `1px` solid border so the capsule never dissolves into white documents or dark editors.
  * **Light Mode:** `#FFFFFF` background, `#111318` foreground, `#C8CBD0` `1px` border, `0 1px 2px rgba(0,0,0,0.14), 0 4px 10px -2px rgba(0,0,0,0.16)` shadow.
  * **Dark Mode:** `#15171B` background, `#F4F5F7` foreground, `#3C3F46` `1px` border, `0 2px 4px rgba(0,0,0,0.55), 0 6px 14px -2px rgba(0,0,0,0.45)` shadow.
* **Idle Visibility ("Edge Ticks"):** In the compact Idle state, render two subtle **`2px` vertical edge ticks** (`top: 8px; bottom: 8px`) flush against the inner edges—**red (`#D93829` / `#F05246`) on the left** (Whisper/Mic side) and **blue (`#2563EB` / `#60A5FA`) on the right** (Kokoro/Speaker side). Keep the icons themselves bare monochrome (`1.6px` stroke, `28×28px` hit area, `4px` square hover tint).
* **Bottom-Anchored Expansion:** Anchor the floating window to its bottom edge so expanding and collapsing grows upward cleanly without jumping or compounding height.

---

## 2. Removed / Consolidated Features

| Original Design | New Design |
| :--- | :--- |
| Permanent wide "Type or paste a draft" bar in Idle | **Removed.** Idle shrinks to a `116×38px` micro-capsule (`Mic`, `Paste`, `Speaker`). |
| Dedicated **Review Transcript** mode (`Discard`, `Record Again`, `Edit`, `Read Aloud`, `Insert`) | **Removed.** Stopping dictation auto-inserts / opens directly into the Expanded Drafting & Editing card. |
| Separate **Read-Along**, **Edit**, and **Collapse** buttons in Playback | **Merged.** Clicking anywhere in the Read-Along text pauses playback and switches to inline editing. Only a single minimal chevron (`^` / `v`) toggles expand/collapse. |
| `Auto` language/voice dropdown in the main bar | **Removed from main bar.** Move to a right-click context menu or app settings. |
| Mic icon + red dot inside Dictating modes | **Removed.** The flush `3px` red left stripe is the sole dictation indicator. |
| Top-floating Copy & Trash icons above the text box | **Moved & Replaced.** Copy and a minimalist **`×`** (Clear) icon live on the right side of the expanded bottom bar, next to the collapse chevron. |
| Chunky media scrubber with circular thumb & `-0:04` countdown | **Replaced.** Use a flush `2px` bottom progress hairline that expands to `4px` with a draggable dot on hover, and show elapsed/total time (`MM:SS / MM:SS`). |

---

## 3. State-by-State Specification

### State 1: Idle (Resting)

* **Size:** `116px × 38px`
* **Visuals:** Bare monochrome icons with no vertical separators; `2px` red left edge tick and `2px` blue right edge tick.
* **Controls:** `[ Mic ]  [ Paste ]  [ Speaker ]`
* **Behavior:**
  * **Mic:** Starts Whisper dictation in Compact mode.
  * **Paste:** Immediately reads the system clipboard, populates the draft buffer, and opens **State 5 (Expanded Drafting / Read-Along)**.
  * **Speaker:** Starts Kokoro playback in Compact mode (or opens Expanded Drafting if no text is selected/loaded).

### State 2: Dictating (Compact)

* **Size:** `210px × 38px`
* **Visuals:** Flush `3px` solid red stripe along the entire left edge. No mic icon.
* **Controls:**
  * **Left:** `[ Pause/Play ] [ Stop ]` followed by elapsed time (`MM:SS` in tabular monospace).
  * **Right:** `[ ^ ]` (Minimal upward chevron to expand).
* **Behavior:** Clicking **Stop (`■`)** ends recording and immediately routes into **State 5 (Expanded Drafting / Editing)** with the transcript loaded.

### State 3: Dictating (Expanded / Live Edit)

* **Size:** `360px` wide; height grows dynamically with content.
* **Visuals:** Flush `3px` solid red stripe along the entire left edge of the card.
* **Top Area:** Live editable `<textarea>` showing the Whisper transcript as it streams. Auto-grows vertically (`min-height: 64px`, `max-height: 260px`) so the user can see and edit the full message while dictating.
* **Bottom Bar:** Separated by a `1px` divider. Left: `[ Pause/Play ] [ Stop ]  MM:SS`. Right: `[ v ]` (Collapse chevron).

### State 4: Playback (Compact)

* **Size:** `256px × 38px`
* **Controls:**
  * **Left:** `[ Pause/Play ] [ Stop ]` followed by elapsed/total time (`MM:SS / MM:SS`, tabular monospace).
  * **Right:** `[ ^ ]` (Expand chevron).
* **Progress Bar:** Flush `2px` blue hairline along the bottom edge. On hover, expands to `4px` and reveals a `9px` circular blue scrub dot for dragging/seeking.

### State 5: Read-Along / Drafting / Inline Edit (Expanded)

* **Size:** `360px` wide.
* **Top Area:** Fixed-bound scrollable container (`min-height: 72px`, `max-height: 108px`, \~3–4 lines max) with a subtle `4px` scrollbar.
  * **While Playing (Read-Along):** Renders spoken words at `100%` opacity and unspoken words at `40%` opacity (no heavy blue highlight box). Clicking anywhere in the text pauses playback and switches seamlessly to the editable `<textarea>`.
  * **While Paused (Drafting/Editing):** Standard editable `<textarea>` with the exact same `72px–108px` height bounds.
* **Bottom Bar:** Separated by a `1px` divider.
  * **Left:** `[ Pause/Play ] [ Stop ]  MM:SS / MM:SS`
  * **Right:** `[ Copy ] [ × (Clear) ] [ v (Collapse) ]`
* **Progress Bar:** Same flush `2px` hover-to-scrub bottom bar as Compact Playback (hidden when text/duration is empty).