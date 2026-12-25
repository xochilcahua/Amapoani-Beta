# Overnight Log, 23 December 2026

The owner is asleep and asked for work to continue. Easily reversed judgement calls are made and listed here. Everything else waits.

## Decisions for the owner

1. **Dictation into a Draft that has text but no cursor.** Today's app starts a new line; the design says only "at the end". Kept as today: a new line.
2. **Undo after a long Dictation.** One Undo removes the whole Dictation, not only its last part, as in the journey list. Your own edits in between are separate steps.
3. **Discard after two failed transcriptions.** It drops the recording, but text that already appeared in the Draft stays.
4. **Cancelling a Dictation.** While recording, Cancel discards it, as today. In the short moment after Stop, while text is being recognised or inserted, Cancel keeps the words already recognised in the Draft.
5. **The old "expand upward / downward" setting.** The new Capsule always grows upward, and moves down just enough when there is no room above. Recommendation: remove the setting from the window. Until you decide, the stored value is kept and nothing is removed.
6. **macOS 15 and 26.** On these versions Kokoro uses another path with more files, and nobody can test it here, because this Mac runs macOS 27. Choose: keep supporting them untested and say so in the release notes, find someone with such a Mac, or require macOS 27. Recommendation: keep them, marked as untested, until someone has tried it.
7. **Keyboard focus of the small Capsule.** The approved plan says that the Capsule takes the keyboard only while you edit in the big text box. In today's app it also takes it after the shortcut, and that is why Control–D (dictate), Return (finish) and Escape work there. With the plan as written, those keys would not work in the small Capsule. Recommendation: keep today's behaviour after the keyboard shortcut, and leave the keyboard alone when you click with the mouse. Both ways are being built, so that you can try them one after the other; until you decide, the plan's way is on.
8. **The word being read now.** In Follow Along, words already read are dark and words still to come are pale, as in the design. The current word does not stand out from the ones before it. It can stay so, or the current word can get its own mark. Recommendation: try it as it is first.
9. **Two limits I set for live words are missed.** While you talk, the words shown are a first guess, replaced a moment later by the final text. The limit was 2 % of words changing; an independent count found 2.7 % in English and 5.3 % in Spanish (measured another way, 5.1 % and 8.8 %). The other limit was one second until a word appears; the median is 0.02 s, but one word in the quietest clip took 1.08 s. No fault was found in our code: the engine hears the start of a sentence differently before it hears the rest. The final text is not affected. Recommendation: accept both and judge by using it; the alternative is to show live words later, when they are more certain.

### Answers of 23 December, about 12:00

1. New line at the end when there is no cursor: kept.
2. Undo of a whole Dictation: fine, because Redo exists. **New:** while a Dictation runs, Undo takes back the edit the owner made, never the dictated words.
3. Discard keeps the Draft: agreed.
4. Stop keeps everything already recognised. Escape during recording discards the recording, confirmed.
5. Expand upward or downward: **keep the setting**, unless it turns out to be very hard; then it moves to the next version.
6. macOS 15 and 26: keep while it costs almost nothing, marked untested; drop it when it becomes a burden.
7. **After the shortcut the small Capsule takes the keyboard**, so that paste, Control-D, Control-S, Return and Escape work at once. This replaces the plan's rule and is the default.
8. The current word: fine as it is.
9. Live words may change late, even after Stop, as long as the owner's own edits stay.
- When the Dictation time runs out, a pleasant sound tells the owner.
- From Wave 4 on, one test writer who is not the programmer writes the tests of the whole wave.
- All other judgement calls: agreed.

### Answers of 23 December, about 13:20 (journey list approved)

- The Capsule's own keys use Control only. Command stays with the other apps. In the open text box the normal Mac editing keys keep working, as in every text field.
- The summon shortcut becomes Command-Control-A for new users; the microphone key is preferred when it is switched on. The older shortcuts stay as choices, and a stored choice does not change.
- Play after an edit continues from the same place. This replaces the earlier rule that it starts again.
- Clicking or editing never pauses a Dictation.
- A soft, low sound when there is nothing to read.
- Paste button and Control-V: replace when small, insert when expanded. My addition: while a Dictation runs they always insert, so that no spoken word is lost.

My addition: Escape discards only while recording, not after Stop. (What the shortcut does during a Dictation: see the answer of about 14:45.)

### Answer of 23 December, about 14:00

While a Dictation runs, its words always continue right after its last dictated words. Clicking, moving the cursor or editing anywhere never changes that place. To dictate somewhere else, the user stops, puts the cursor there and starts a new Dictation. (The owner's own words replaced my more complicated rule about clicks.)

### Answer of 23 December, about 14:45

Hiding or quitting while recording (summon shortcut, microphone key, menu, Quit) is the same as Stop: the recording ends and the text is inserted as usual. The Capsule and the app stay open. The next press hides or quits, because nothing is being recorded then. Pressed again while the text is still being prepared or inserted, it hides or quits as soon as the text has arrived. If the transcription fails, the Capsule stays with Retry and Discard. Escape while recording still discards, as confirmed before. Not answered: whether Quit should ask while a failed recording waits for Retry. It stays as it is; bring it up after the owner's test.

## Judgement calls made

| Call | Why | To reverse |
| --- | --- | --- |
| Kokoro's small file set is the default: 179 MB to download on macOS 27, or 455 MB on macOS 15 and 26. With Parakeet, 811 MB or 1.09 GB in all. | Every speed limit is met. For 12 sentences the lengths and transcripts are identical, and the measured difference in sound is slight. Nobody has listened yet: the pairs are in `work/for-owner/kokoro-small-vs-large/`. | One setting in the engine and the download list. |
| From Wave 2 on, the author writes the failing tests and a fresh reviewer attacks the result, instead of a separate test author. | In T1-2 the review found six faults that 49 separately written tests had missed. This saves time and tokens. | Add a test author to any later ticket. |
| Recordings stay in full precision in memory: about 230 MB for a full 60-minute Dictation, a few MB for a normal one. | Half the memory is possible with 16-bit samples, but it would roughen very quiet speech, which is how the owner dictates. | One type in the audio store. |
| Capsule: system fonts instead of Inter and JetBrains Mono; the normal macOS scroll bar; Retry before Discard; the card widens while it shows a message, so that the message can be read in full. | The prototype loads its fonts from the web, and it has no messages. In the first pictures the messages were cut off. | Constants in the Capsule theme and layout. |
| At about 09:00 OpenCode Go reached its weekly limit (resets in 4 days 9 hours), and the free DeepSeek quota is used up as well. T2-2, T3-1, T3-2 and the Capsule re-check continue on SubQ Savant (free, on OpenCode); T3-3 went to Gemini Helium High. "Extra Usage" was not turned on, because it costs money. | Both are on the approved list in the roster. The new model is unproven here, so I check its work more closely. | Move a session back to DeepSeek when the limit resets. |
| Text in a language that the app cannot read is refused only when that is clear: at least four words, and the language is certain. Short or unclear lines are read in the language of the text around them, as today. | Without this, short English lines and addresses were taken for Hungarian or Indonesian and refused. | One rule in the Reading code. |
| A sentence in a language the app cannot read, inside an English or Spanish text, is read with the voice of the text around it. Only a text that is foreign as a whole is refused, before anything is heard. | One German quote stopped a whole article in the middle. | One rule in the Reading code. |
| A long Dictation is split a little later inside a pause than before. The exact point is being measured. | One recording split very close to a word. | One number. |

## Needs the owner at the Mac

1. T1-2 live check: reading and inserting text in Antigravity, `gemini.google.com`, Zen and Safari. macOS may ask for Accessibility access.
2. Signing rehearsal on a copy of the app, before T5-2.
3. Approval of `tests/journeys/contract-v2-draft.md`, then the live journeys in Wave 4.
4. Permission to push, for the macOS 15 build on GitHub.
- T2-1: real microphone and speakers, unplugging a headset while recording and while reading, and five short room recordings without speech for `evidence/T2-1/check-room-recordings.sh`.
- T2-3: one real download of both models into an empty folder. Its tests use a local server, and the first version listed Kokoro files that do not exist online. This is fixed, and all 99 files match the public lists. Five voice files (13 MB) have never been downloaded, so their conversion is proven only on made-up copies.
- Signing rehearsal (T5-2): also time the first Reading after the app is signed again. The first load of a model takes about 13 s at a new path and 1.4 s afterwards. Whether a new signature repeats it has not been tested.

## Not done without the owner

Pushing, installing or replacing the app, signing with the real certificate, granting permissions, and deleting any existing model.
