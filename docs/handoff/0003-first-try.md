# Your first try of Amapoani 2.0

Use text that does not matter. Write down anything that feels wrong; it does not need to be exact.

**Your notes:** add them at the bottom, or just tell me in the chat.

## Start

1. Quit the Amapoani you have running now (its menu-bar icon, then Quit). Otherwise the test version leaves the shortcut and the microphone key to it. Nothing of it is changed; you can open it again at any time.
2. Open the test version: `build/preview/Amapoani.app` in the project folder.
3. Settings opens at **Models**. Download both (about 811 MB). This is also the first test of a real download. Preparing takes about a minute the first time.
4. macOS asks for the **microphone** at the first Dictation. For reading highlighted text and inserting text it needs **Accessibility**: Settings → Access shows the button. The test version has its own permissions, separate from the old app.

## The first five minutes

| # | Try | What should happen |
| --- | --- | --- |
| 1 | In TextEdit, press Command–Control–A, Control–D, speak, press Return. Then type at once. | The text is inserted and your typing goes to TextEdit. **This is the most important one**: no test could prove it. |
| 2 | Highlight text in TextEdit, open the Capsule, press Control–S. | It reads exactly that text. |
| 3 | Open the Capsule over TextEdit and press Command–Z. | TextEdit undoes, not the Capsule. Do not try Command–Q first: it quits TextEdit. |
| 4 | While recording, press the shortcut. Press it again. | First it stops and inserts, then it hides. |
| 5 | Expand the Draft, dictate, and correct an earlier word while you keep talking. | Your cursor stays where you type; new words continue after the last dictated ones. |

## Then, in your own apps

- Reading and dictating in **Antigravity**, **Gemini in Zen** and **Safari**.
- Pause a reading of the Draft, change something, press Play: it goes on from the same place.
- Open the Capsule with nothing highlighted and an empty Draft, and press Control–S: a short message and a soft, low sound.
- Speak very softly. Speak English, Spanish, and both in one recording.
- Unplug your headphones while reading, and while recording.
- Leave the Capsule hidden for 5 minutes, then use it again.
- Set the Dictation limit to 1 minute in Settings → Speech and let it run out: a soft sound, and the words stay.

## Known, and left for the next version

- The 5-minute test run reports growing memory. The growth is in the test's pretend audio player (`AudioFakes.swift`, `scheduledSlices`), not in the app; the test should be corrected. Each engine shutdown leaves about 2 KB.
- Quitting while a failed recording waits for Retry loses it without asking.
- Undo can leave two words without a space between them.
- The word being read is highlighted as before; a finer highlight was put off.
- macOS 15 and 26 are not tested.
