# Protect the User's Clipboard, Even When Delivery Fails

Some apps accept text only through Paste, and some give up a Selection only through Copy. Amapoani then borrows the system clipboard. If it cannot save the clipboard's contents first, it does not touch the clipboard: Delivery or the Selection read fails, and the user is told why.

## Context & Rationale
- The dictated text is safe in the Draft when Delivery fails. Whatever was on the clipboard may exist nowhere else.
- The old app changed the clipboard from two places without coordination, and blamed "Original field changed" when the real cause was a protected clipboard.

## Considered Options
- **Always paste, and accept losing the old contents:** Rejected. It is more convenient, but it destroys something the user did not offer.
- **Accessibility only, never the clipboard:** Rejected. Several Electron and web editors do not accept inserted text that way.

## Consequences
- One owner, `ClipboardOwner`, does every clipboard operation in the app, one at a time. Each finishes before the next begins, including its waits.
- The clipboard counts as protected when it is marked concealed (as password managers do), is larger than 16 MB, or holds promised files.
- The original contents come back afterwards, unless another app has changed the clipboard meanwhile. The newer contents then stay.
- The clipboard is read only when macOS reports "always allow" for Amapoani. With any other setting macOS may show a prompt in the middle of a Dictation, so the clipboard counts as unavailable and Settings explains how to allow it.
- An empty Selection never triggers Copy, because some editors would copy the whole line.
- Nothing is read or inserted in a password field or while Secure Input is on.
- macOS services such as accessibility, the clipboard and `hidutil` sit behind protocols, so tests never touch the real ones. Live behaviour in Antigravity and Gemini still needs a check by hand.
