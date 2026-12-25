# Using Amapoani

Open the capsule with **Command–Control–A**, or choose **Show Capsule** from its menu-bar icon. **Settings → Shortcuts** also offers **Option–Shift–Space** and **Control–Shift–Space**. Once you enable the built-in [microphone key](microphone-key.md), it can toggle the capsule as well.

The summon shortcut and the microphone key hide a visible capsule when it is idle or reading. While a Dictation is recording or paused they are the same as **Stop**: the recording ends and the text is inserted as usual, and the capsule stays open. While the text is being prepared or inserted, they hide the capsule as soon as the text is safe: inserted in the other app, or in the draft if the Dictation was started there or there was no text field. If the text could not be inserted in the other app, the capsule stays open with it in the draft and the next press hides it. If transcription fails, the capsule stays with **Retry** and **Discard**. Quit follows the same rule: the first Quit stops the recording, and the next Quit ends the app; a Quit pressed while the text is being prepared or inserted is dropped if the text is only in the draft. **Escape** on a failed recording hides the capsule but keeps the recording, so the next summon shows **Retry** and **Discard**, and **Return** retries.

The capsule takes the keyboard when it opens: at launch, from the menu, on reopening and with the shortcut. The exception is a launch where models are missing, because Settings opens instead. The app you came from keeps its selection and cursor. Clicking another window gives that window the keyboard again.

## Read aloud

Select text in another app, open the capsule, and click the speaker or press **Control–S**. While the capsule is visible, **Control–S** works from any app and reads what is selected there at that moment. If there is no readable selection, Amapoani reads the draft. **Control–S** again, or **Escape**, stops the reading from any app. It takes a snapshot when playback starts, so editing the draft while listening to a selection leaves the audio and Follow Along text intact.

In **Follow Along**, click a passage to seek, or drag the timeline. Switch between **Follow Along** and **Draft** from the capsule’s context menu or press **Control–E** to open the editable draft during playback. Collapse the capsule for **Compact Playback** with less screen space.

After you edit the draft while a reading is paused, Play continues at the same word of the edited text. When the engine has not reported word times yet, it starts at the sentence where it stopped. The skip list and the language chosen for each sentence still apply from that point, and the first sound is as fast as for a new reading.

### Skip text when reading aloud

Open **Settings → Speech**, find **Symbols and words to skip when reading**, and choose **Edit Skip List…**. Enter individual characters to skip, such as `• # ★`, or add one whole word or phrase per line. Terms ignore case. For example, `subscribe` skips “Subscribe” but keeps “subscriber.”

The list applies to new readings from an external selection, the draft, or the macOS Service. Follow Along shows the filtered text, while the draft keeps the original text. If nothing readable remains after filtering, Amapoani reports that there is no text to read. Clear both fields and save to turn filtering off.

## Dictate

1. To dictate into another app, place the caret in its text field before opening the capsule, then click the microphone or press **Control–D**. While the capsule is visible, **Control–D** works from any app and the words go to the text field you are in at that moment. **Control–D** again, or **Escape**, stops and inserts the text. Pressed during a reading, **Control–D** stops the reading and starts dictating. When recording starts, the capsule takes the keyboard, however you started it, so **Space**, **Return** and **Escape** work at once. The text still goes to the field you were in, and that app gets the keyboard back when it is inserted. If you click into another app while recording, the keyboard stays there; stop with **Control–D**, **Escape**, the global shortcut or the capsule’s Stop button. Reading from another app never takes the keyboard.
2. Pause if needed with **Space**, or press **Return** to finish recording.
3. Your words go to the app where you started, even if you expand or collapse the capsule while recording: expanding only changes the view. Amapoani checks the original app, field, and caret before inserting. Only a Dictation started with the cursor in the open draft stays in the draft. If the target is still valid, it inserts the text automatically. If the target changed or insertion fails, the capsule expands and keeps the text in the draft so nothing is lost.
4. In **Expanded Dictation**, words appear in the draft as you speak. You can edit them before stopping: they are inserted as edited, and leave the draft once inserted. Text that was in the draft before, or that you typed apart from the dictated words, stays there and is not inserted. Text typed directly against the dictated words counts as part of them. Your edits stay intact, and new words always continue right after the last dictated words, wherever you click or edit. Your cursor and selection stay on their text while words arrive. To dictate somewhere else, stop, click there, and start a new dictation.

**Escape** never throws a recording away: it stops and inserts, like **Control–D**. While Amapoani is reading or recording, an Escape pressed in another app does this too, and that app does not receive it. If recognition fails, Amapoani keeps the recording so you can choose **Retry** or **Discard**; **Retry** tries again even after several crashes, and **Escape** only hides it.

### Replace words when dictating

Open **Settings → Speech**, find **Words to replace when dictating**, and choose **Edit Replacements…**. Each row has **When I say** and **Write**, for example `hello` and `hi`. Whole words or phrases match in any case, the longest one wins, and each word is replaced once. Punctuation stays, and a capital at the start of a sentence is kept. Replacements apply to the live words and to the inserted text, never to text you type. A phrase split by a long pause is not replaced.

## Keyboard shortcuts

| Default | Action |
| --- | --- |
| Command–Control–A | Open or hide the capsule (default; change it in Settings) |
| Control–S | Read aloud, or stop reading; ignored while dictating; works from any app while the capsule is visible |
| Control–D | Start dictation, or stop and insert; during a reading it stops the reading first; works from any app while the capsule is visible |
| Control–E | Edit the draft |
| Control–C | Copy the draft in the small capsule, including during reading and dictation; shows “Copied” |
| Control–K | Clear the draft (disabled during dictation) |
| Control–T | Expand or collapse the draft, also while reading or dictating; works from any app while the capsule is visible and leaves the keyboard where it is |
| Space | Pause or resume dictation or playback |
| Return | Finish dictation or stop playback |
| Escape | From any app: stop reading, or stop dictating and insert. Otherwise, when the capsule has the keyboard: hide it; while text is being inserted it hides afterwards, and a kept failed recording stays |
| Control–Z / Control–Shift–Z | Undo or redo in the small capsule or the editor |
| Control–V | Paste: replaces the draft in the small capsule, inserts at the cursor when expanded, and always inserts during Dictation |

Command keys in the small capsule are passed once to the app in front, after the capsule gives up the keyboard, with their original key code and modifiers so the layout does not change them; key repeats are not passed. **Command–Q** there goes to the app in front and never quits Amapoani, while **Command–Control–A** still summons. In **Follow Along**, Command–C still copies and other Command keys do nothing. The Paste button and **Control–V** always agree.

Use **Settings → Shortcuts** to choose the global shortcut, switch the shared action modifier to Option, or change an action letter. The letters for Read, Dictate and Expand or Collapse follow your changes at once. While the capsule is visible, other apps do not receive these three shortcuts; hide it to use them there. They work the same in the expanded editor. Holding a key down counts as one press. Standard text editing commands work in the editor.

## Settings reference

| Tab | Controls |
| --- | --- |
| **Capsule** | Theme, app icon, capsule size, starting position, preferred expansion, keep models loaded, and idle timeout |
| **Shortcuts** | Global shortcut, microphone-key setup, shared modifier, and action letters |
| **Speech** | Language, English and Spanish voices, voice samples, speed, pauses, word replacements, the skip list, and session limits |
| **Models** | Kokoro v3 and Parakeet Ultra setup, download pause and resume, removal, shared model folder, and search locations |
| **Access** | Browser Accessibility, clipboard access, Reveal in Finder, and the optional microphone check |

![Capsule settings showing theme, placement and model memory controls](images/settings-capsule.png)

The capsule opens at the bottom center by default. Drag the shell to move it. In **Capsule**, **Theme** is Light, Dark or **System**, which follows macOS at once whenever it switches. Choose where the capsule should start and how large it is, from 85% to 160%. **Preferred expansion** decides where the draft opens: **Automatic** opens upward when there is room and otherwise toward the side with more room, while **Upward** and **Downward** always open that way and move the capsule just enough to fit.

Amapoani has no Dock icon. **App icon** shows the chosen icon beside the menu; **Blue** and **Red** also color the menu-bar icon, and **Automatic** leaves it in the system color.

![Speech settings showing language, voices, reading speed and session limits](images/settings-speech.png)

Choose **Auto**, **EN**, or **ES** from the capsule’s context menu, the menu-bar menu, or **Settings → Speech**. Automatic mode detects English and Spanish per paragraph for reading and uses Parakeet Ultra for multilingual dictation. In **Speech**, preview any of the six Kokoro v3 voices, set reading speed, or choose natural or compressed pauses. The default session limits are 30 minutes of reading and 10 minutes of dictation.

## Models and memory

Amapoani runs locally on Apple Silicon using **Kokoro v3** for reading and **Parakeet Ultra** for dictation. Open **Settings → Models** to download and prepare each model once. Preparation can take a few minutes the first time, happens again only after a macOS update, and leaves the other capability usable. Every copy of Amapoani uses the same folder, `~/Library/Application Support/Local Speech Models`, unless you choose another one. A complete model folder moved there, including its hidden files, is recognised without a new download.

Speech workers unload automatically after the idle timeout (5 minutes by default) when the capsule is hidden, and reload on the next use. Turn on **Keep models loaded when the capsule closes** to skip idle unloading.
