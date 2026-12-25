# Amapoani live user journeys, version 2 (draft)

**Status: approved by the owner on 23 December 2026, with the changes below.** It then replaces [contract.md](contract.md), which describes the old Capsule. Use disposable text only, record the app's hash first, and restore the user's clipboard and windows afterwards.

| Case | What must happen |
| --- | --- |
| idle | The summon shortcut, or the microphone key, shows a small Capsule with Microphone, Paste and Speaker, and hides it again. The Capsule's own keys use Control: Control-V pastes, Control-D dictates, Control-S reads, Control-C copies; Escape hides. Command keys belong to the app in front: pressed while the small Capsule is open, they reach that app. The app keeps its Selection, and gets the keyboard back when the Capsule hides or inserts text. |
| read-dictate-anywhere | Decided by the owner on 23 December 2026: while the Capsule is visible, Control-S, Control-D and Control-T (or the letters and modifier chosen in Settings) work from any app, also when another window has the keyboard. Each press acts once and holding a key does nothing more. They toggle: Control-S reads, and stops a reading; Control-D starts a Dictation, stops and inserts a running one, and during a reading stops it first and then dictates; Control-T expands or collapses in every state and never moves the keyboard. Control-S is ignored while recording, and both Control-S and Control-D while text is being prepared or inserted or a failed recording is kept. Escape stops a reading, or stops and inserts a Dictation, from any app, and only then is it taken from other apps. Reading takes the selection of the app in front at that moment, and Dictation goes to that app's current field. Hiding the Capsule gives the keys back to other apps. In the expanded editor they behave the same. |
| dictate-keyboard | Decided by the owner on 23 December 2026: when recording starts, however it was started, the Capsule takes the keyboard, so Return finishes and inserts, Space pauses and Escape stops and inserts. The field and cursor are remembered first; the text goes there and that app gets the keyboard back after insertion. If the user clicks into another app, the keyboard stays there and the Capsule never takes it back by itself. After a microphone permission prompt the Capsule takes the keyboard when recording really starts, unless the user has clicked elsewhere since answering. Reading from another app never takes the keyboard. |
| read-selection | With text highlighted, one Speaker click reads exactly that text. The highlight and focus stay, and an existing Draft is unchanged. |
| read-draft | With nothing highlighted, the same click reads the Draft. |
| read-empty | With neither, a short quiet message appears with a soft, low sound. No window, menu or permission prompt opens. |
| reselect | After highlighting something else, the next click reads the new text, never the old. |
| follow-along | Spoken words are bright, later words dim, in step with the voice. Numbers and dates highlight as written. |
| transport | Pause, resume, seek and stop work in Compact and Expanded. The time shown matches the sound. |
| notes-while-listening | While text from another app is read, the text box is the Draft. Typing there never pauses or changes the reading. |
| click-to-edit | While the Draft is read, clicking the text pauses and allows editing. Play continues from the same place, also after an edit, and reads the edited text from there on. During a Dictation, clicking and editing never pause it. |
| dictate-compact | Speech is inserted once at the cursor of the app used. The Capsule returns to Idle. |
| dictate-fallback | With no text field, or if insertion fails, the words open in the Draft. Nothing is lost. |
| dictate-expanded | Words appear while speaking. An edit made meanwhile stays as the user wrote it. |
| dictate-destination | Decided by the owner on 23 December 2026: a Dictation started from the small Capsule, or while another app has the keyboard, is inserted into that app's field, whether the Capsule is small or expanded when it stops and however it is stopped, also by the time limit. Expanding only changes the view, and the view stays as the user set it. Words edited before stopping are inserted as edited and leave the Draft; earlier Draft text and text typed apart from the dictated words stay and are not inserted. If the field changed or insertion fails, the words stay in the Draft, once. Undo afterwards never brings the inserted words back. |
| dictate-into-draft | This applies when the cursor is in the open Draft at the start; the words then stay in the Draft. New Dictation enters at the Draft's cursor, or at the end if there is none. While a Dictation runs, its words always continue right after its last dictated words. Clicking, moving the cursor or editing anywhere never changes that place. To dictate somewhere else, the user stops, puts the cursor there and starts a new Dictation. |
| dictate-retry | If transcription fails, the app tries once more by itself. After a second failure the recording is kept, with Retry and Discard. |
| dictate-quiet | Soft speech is transcribed. Silence and background noise insert nothing. |
| dictate-languages | English, Spanish and German are each transcribed in their own language, as is one recording that switches from English to Spanish. |
| paste | The Paste button and Control-V do the same. Small Capsule: they replace the Draft. Expanded: they insert at the cursor, replace the highlighted part, or add at the end if there is no cursor. |
| undo | One Undo reverses a Dictation, a Paste or a Clear. Redo brings it back. During a Dictation, Undo takes back only the user's own edit, never the dictated words. |
| dictate-cancel | Stop keeps every word. Escape or Control-D while recording is the same as Stop and never discards (decided by the owner on 23 December 2026). Hiding or quitting while recording (summon shortcut, microphone key, menu, Quit) is the same as Stop: the recording ends and the text is inserted as usual. The Capsule and the app stay open. The next press hides or quits, because nothing is being recorded then. Pressed again while the text is still being prepared or inserted, it hides or quits as soon as the text has arrived in the other app. It also hides, but does not quit, once the words are in the Draft because the Dictation was started there or there was no field to insert into. If insertion failed, it stays open to show the words in the Draft, and the next press hides or quits. If the transcription fails, the Capsule stays with Retry and Discard. |
| time-limit | When the Dictation time runs out, a soft sound plays and the words are inserted where the Dictation was started, as with Stop, or kept in the Draft if that is where it started or insertion fails. |
| direction | With the setting "downward", the card opens below the bar, and the bar does not move. |
| copy-clear | Copy takes the whole Draft. Clear empties it. |
| notes-temporary | The Draft survives hiding the Capsule for less than 5 minutes. It is cleared when the models unload, unless Keep Loaded is on. |
| languages | English and Spanish are read by their own voices. German shows "not available yet" and keeps the text. |
| first-launch | A new user sees download and preparation progress, and can use each feature as soon as it is ready. |
| offline | With models ready and the network off, reading and Dictation work normally. |
| sleep-unload | After 5 minutes hidden the engines leave memory, also across sleep. The next use works without a visible error. |
| device-change | Unplugging headphones or a microphone during use causes no crash and loses no recorded speech. |
| permissions | Without Accessibility access the app explains it and offers one button. A normal click never opens a system prompt. |
| accessibility | Every action works by keyboard and is named and ordered sensibly in VoiceOver. |
| appearance | All five states are readable and unclipped in light and dark. |

**Where:** Antigravity, `gemini.google.com` in Zen and Safari, and TextEdit run the reading, Dictation and Delivery cases. Chrome, Firefox and Helium get a quick check of `read-selection` and `dictate-compact`.

**Passing:** Every case needs a time-stamped log, screenshot, recording or written observation. A failed, blocked or skipped case fails the gate. Scripts judge exact text and timing; the owner judges how it sounds, looks and feels.
