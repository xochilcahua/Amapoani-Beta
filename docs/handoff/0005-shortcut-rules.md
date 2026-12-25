# Shortcut rules, decided 23 December 2026

The owner: "the shortcuts should toggle stuff". Every key does the same thing whether the Capsule or another app has the keyboard, as long as the Capsule is visible. No press is swallowed without a reason in the log.

| State | Control-D | Control-S | Control-T | Escape |
|---|---|---|---|---|
| Idle, small | Start Dictation | Read the selection, else the draft | Expand | Hide, only when the Capsule has the keyboard |
| Idle, expanded | Start Dictation: at the cursor in the draft if the Capsule has the keyboard, else into the other app | Read the draft or selection | Collapse | Hide, only when the Capsule has the keyboard |
| Recording or paused | Stop and insert | Ignored | Expand or collapse; recording goes on | Stop and insert |
| Finishing or inserting | Ignored | Ignored | Expand or collapse | Hides once the text is safe, only when the Capsule has the keyboard |
| Reading: loading, playing, paused | Stop reading, then start Dictation | Stop reading | Expand or collapse; reading goes on | Stop reading |
| Failed recording kept | Ignored; Retry and Discard stay | Ignored | Expand or collapse | Hides, keeps the recording |

- Control-D, Control-S and Control-T are system-wide while the Capsule is visible. Escape is system-wide only while reading or recording, and is given back at once afterwards.
- The letters and the modifier follow Settings.
- Control-T never moves the keyboard from one app to another.
- One press, one action. Key repeat does nothing: holding Escape stops the reading and does not also hide the Capsule.
- Escape no longer throws a recording away. This replaces the earlier decision.
- In the expanded text box, D, S and T with the modifier work as in the table; every other Mac editing key stays.

## Where dictated words go

Decided by the owner the same day, after the live trial: dictated words go to the app where the Dictation was started, also when the Capsule is expanded or collapsed while recording. Expanding only changes the view.

- Started while another app has the keyboard, or from the small Capsule: the destination is that app's field, whatever the view is when it stops.
- Started while the cursor is in the open draft: the words stay in the draft.
- Words edited before stopping are inserted as edited. Text that was in the draft before, or typed apart from the dictated words, stays in the draft and is not inserted.
- If the field has changed or insertion fails, the words stay in the draft, as before. Nothing is lost and nothing is inserted twice.
