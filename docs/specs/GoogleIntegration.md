## Issue
In Amapoani (`xochilcahua/Amapoani-Beta`), reading highlighted text directly from the active app fails in both the **Google Antigravity desktop app** and the **Gemini web page (`gemini.google.com`)**. Currently, the only workaround is to manually copy the text and paste it into Amapoani's draft box.

## Root Causes Identified in `app/Desktop.swift`
1. **Electron / Chromium apps aren't woken up for accessibility (lines 214–242):**
   Electron apps like Antigravity keep their web accessibility tree (`AXWebArea` / selected text) disabled until an accessibility client sets `AXManualAccessibility` and/or `AXEnhancedUserInterface` to `true` on the application's root `AXUIElement`. Currently, `Desktop.swift` only enables `AXEnhancedUserInterface` for a hardcoded set of browsers (`chromiumApplications`), so Antigravity never exposes its web selection.
2. **Focused text field short-circuits page selection (lines 263–265):**
   When `AXFocusedUIElement` is a text input (`AXTextArea`, `AXTextField`, etc.) with a collapsed caret (`range.length == 0`), `selection(in:checkPageMarkers:)` immediately returns `.empty` instead of falling through to check whether text is selected in the page's `AXWebArea`. In chat UIs like Gemini and Antigravity, the prompt composer often retains focus while the user highlights text in a response above it.
3. **Shallow `containingWebArea` parent walk (line 464):**
   `containingWebArea(_:in:)` stops walking `AXParent` after 16 levels. Deeply nested SPAs like Gemini (Angular/custom elements) and Antigravity (React/Electron) frequently nest response text 25–40+ levels below `AXWebArea`, causing `containingWebArea` to return `nil`.

## Proposed Fixes
1. **Wake up Electron/Chromium accessibility reliably:**
   - Support Antigravity's bundle ID and/or handle Electron/Chromium apps generally when initial selection lookup returns `.unavailable`, setting `AXManualAccessibility` (for Electron) and `AXEnhancedUserInterface` on the app root before retrying selection lookup.
2. **Fall through to `AXWebArea` on zero-length text-field selection:**
   - When a focused text field reports `range.length == 0`, check the containing/visible `AXWebArea` for a page selection before returning `.empty` (preserving the existing safeguard against triggering the Copy fallback on a genuinely empty editor selection).
3. **Increase `containingWebArea` traversal depth (and check `visibleWebArea` limits):**
   - Raise the parent-walk cap in `containingWebArea` (e.g., from 16 to 64) and verify during live testing whether `visibleWebArea` (currently capped at 220 nodes / 0.25s and selecting only the largest web area) needs adjustment when multiple `AXWebArea`s or iframes exist.
4. **Verify live and preserve existing guarantees:**
   - Test selection reading live against both the Antigravity desktop app and `gemini.google.com` to confirm no remaining AX/marker/Shadow DOM edge cases prevent capture.
   - Preserve Amapoani's existing clipboard-safety rules, Skip List filtering, and empty-selection behavior (no accidental copying of unselected lines).
