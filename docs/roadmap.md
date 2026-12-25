# Amapoani 2.0 — Implementation Roadmap & Ticket Plan

Fifteen tickets in six waves. Follow [orchestration/SKILL.md](orchestration/SKILL.md). Model choices and measurements: [ADR-0006](adr/0006-parakeet-ultra-and-kokoro-v3.md) and the [bake-off](specs/speech-bakeoff-2026-12-23.md).

## Rules for every ticket

**Standard gate.** Every "Done when" list includes these lines, on the exact commit that will merge:

- [ ] `swift build` and `swift test` pass from a clean build, with no new warnings.
- [ ] The ticket's own test filter passes, and its tests were committed failing first. Swift tests use Swift Testing (`import Testing`), so they run with Xcode or the Command Line Tools.
- [ ] `python3 scripts/check-no-comments.py --changed main` reports 0 violations.
- [ ] At least 3 planted faults (5 at Level 4 and 5) each fail a test.
- [ ] Evidence is in `evidence/<ticket>/`, made by a committed script.

**Where code goes.** New code goes in `Sources/` and `tests/`. `app/`, `core/` and `speech/` are read-only references until T5-1, so the current app keeps building. Swift tests live in `tests/<Target>/`, because macOS treats `Tests/` and `tests/` as one folder. Only T0-1 edits `Package.swift`; a worker that needs a change there stops and reports it.

**Timing limits** apply to this M4 Pro, in a release build, with warm caches, as the median of 9 runs unless stated. They sit above the bake-off figures to allow for normal load.

**Models.** *Free* is `opencode/deepseek-v4.1-flash-free@high`; *Go* is `opencode-go/deepseek-v4.1-flash@high`; *Helium* and *Neon* are the Antigravity models, and *Sonnet* and *Opus* are Claude sub-agents. When a free quota ends, the same session continues on Go. DeepSeek is the default everywhere and free models do what they can; the Antigravity and Claude models only help with harder work ([roster](agents/roster.md)). Effort is medium by default and never above high.

**Pushing.** Nothing is pushed without the owner's yes. Until then hosted CI cannot run, so macOS 15 stays unverified: this Mac runs macOS 27.

| Wave | Tickets | Outcome |
| --- | --- | --- |
| 0 | T0-1, T0-2 | Gates, package skeleton, safe worker rules |
| 1 | T1-1, T1-2, T1-3 | State, desktop access and speech engines, each proven alone |
| 2 | T2-1, T2-2, T2-3, T2-4 | Audio, worker processes, model setup, Capsule views |
| 3 | T3-1, T3-2, T3-3 | Reading, Dictation and a launchable app |
| 4 | T4-1 | Settings, wiring and live checks |
| 5 | T5-1, T5-2 | Old code removed, signed build |

---

## Wave 0 — Toolkit

### T0-1: Gates, SwiftPM skeleton and build hygiene
- **Goal:** Every later ticket can be built, tested and checked by script.
- **Done when:**
  - [x] `scripts/check-no-comments.py` finds planted `//`, `/* */`, `///` and `#` comments in Swift, Python and shell, and ignores strings such as `"https://example.com"`, shebangs, attributes, `#if`, `#selector` and `// swift-tools-version:`. It has `--changed <ref>` and full modes.
  - [x] `Package.swift` declares every target and test target named below, with FluidAudio pinned to exactly 0.18.8 and `Package.resolved` committed. Unused FluidAudio traits are off where the build allows; evidence shows binary size with and without them.
  - [x] `scripts/build.sh` removes its staging folder on success, failure and interrupt (P0-2). `scripts/map-microphone-key.sh` is deleted (P0-3).
  - [ ] `.github/workflows/checks.yml` builds and tests on macOS 15 arm64, with actions pinned to commits (P0-1). Unverified until a push is approved.
- **Files:** `Package.swift`, `Package.resolved`, `Sources/*/Placeholder.swift`, `tests/*/PlaceholderTests.swift`, `scripts/check-no-comments.py`, `scripts/build.sh`, `scripts/map-microphone-key.sh`, `.github/workflows/checks.yml`, `tests/scripts/test_check_no_comments.py`.
- **Targets:** libraries `AmapoaniCore`, `AmapoaniSpeech`, `AmapoaniDesktop`, `AmapoaniUI`, `AmapoaniFeatures`; executables `AHAMPO` and `ahampo-speech`; tests `AmapoaniCoreTests`, `AmapoaniSpeechTests`, `AudioEngineTests`, `ModelLibraryTests`, `AmapoaniDesktopTests`, `SpeechWorkerTests`, `CapsuleLayoutTests`, `ReadingTests`, `DictationTests`, `AppShellTests`, `SettingsTests`.
- **Routing:** Level 2 | Free | Test author: no | Blocked by: none.

### T0-2: One set of command rules for OpenCode and Antigravity
- **Goal:** Both worker systems allow and refuse the same commands, from one file.
- **Done when:**
  - [x] `scripts/agent-rules.json` holds the shared allow and deny lists; `scripts/oc-task` and the new `scripts/agy-task` both read it.
  - [x] A test runs 12 sample commands through both rule translations with identical verdicts. Push, `gh`, `sudo`, `security`, `open`, `osascript` and signing are refused.
  - [x] `scripts/agy-task` calls the official `~/.gemini/bin/agy` with per-session settings and closed input, never `--dangerously-skip-permissions`, never edits `~/.gemini/settings.json`, and prints `response` and `denied_actions`.
  - [x] A live smoke test edits one file and runs one allowed test in a scratch worktree. If `agy` ignores session settings, the worker reports that and stops; the owner decides about a user-level rule.
- **Files:** `scripts/agent-rules.json`, `scripts/oc-task`, `scripts/oc-task.json`, `scripts/agy-task`, `tests/scripts/test_agent_rules.py`.
- **Routing:** Level 2 | Go | Test author: no | Blocked by: none.

**Wave 0 check:** a fresh DeepSeek session reviews each ticket, then Helium gives both one short audit. This is also the pipeline smoke test.

---

## Wave 1 — Foundations

### T1-1: `InteractionStore`, preferences and shared contracts
- **Goal:** One typed owner of all Capsule state, plus the protocols that later tickets build against.
- **Done when:**
  - [x] Tests cover every allowed and refused transition among the five Capsule states ([ADR-0004](adr/0004-minimalist-five-state-capsule-and-smart-delivery.md)), and 10,000 random event sequences never crash or reach an invalid state.
  - [x] Text rules hold: Dictation enters the Draft at the cursor, or at the end if there is none; the Paste button replaces the whole Draft; Command–V inserts at the cursor or replaces the selection; one Undo reverses each. Edits made during Dictation are never overwritten.
  - [x] Preferences of `-1`, `0`, `999`, a wrong type or a missing key give a valid value (P3-3). Existing keys, stored choices and `ReadingVoice` raw values are unchanged, proven against a fixture from the current app. With nothing stored, the voices are Heart and Alex.
  - [x] Closing punctuation such as `”`, `’`, `»`, `…` and `—` adds no stray space (P3-5).
  - [x] The skip list and the editable Capsule shortcuts work as today, with the same stored keys. The existing `tests/regressions/reading-filter.swift` and `capsule-shortcuts.swift` cases pass, moved to Swift Testing.
  - [x] `ReadingCoordinating`, `DictationCoordinating`, `CapsuleViewState` and `CapsuleAction` compile and are frozen for Waves 2–4.
- **Files:** `Sources/AmapoaniCore/**`, `tests/AmapoaniCoreTests/**`.
- **Routing:** Level 3 | Go | Test author: yes, Free | Blocked by: T0-1.

### T1-2: Selection, Delivery, clipboard and microphone key
- **Goal:** Selections are read and text is delivered reliably in Antigravity, `gemini.google.com`, browsers, Electron and native apps.
- **Done when:**
  - [x] Electron and Chromium apps are detected by their frameworks. The 2.5 s retry runs only once per new process; later failures return within 100 ms (P4-4, P5-2, [GoogleIntegration.md](specs/GoogleIntegration.md) #1).
  - [x] An empty text-field selection falls through to the page selection and never triggers Copy in an empty editor (#2). Parent search reaches 64 levels, tested on a mock tree 40 deep (#3).
  - [x] Clipboard writes are serialised. A failed snapshot is reported, never hidden, and 1,000 concurrent attempts never lose the original contents (P5-1).
  - [x] The microphone key works on external Apple keyboards, adds and removes only our own mapping, and quitting waits at most 500 ms (P5-2).
  - [ ] A probe program records live results in Antigravity and `gemini.google.com`, using disposable text. The orchestrator runs it with the owner, who grants any permission.
- **Files:** `Sources/AmapoaniDesktop/**`, `tests/AmapoaniDesktopTests/**`, `scripts/probe-selection.sh`.
- **Routing:** Level 4 | Go; Neon Medium for live accessibility puzzles | Test author: yes | Blocked by: T0-1.

### T1-3: Speech library with Parakeet Ultra and Kokoro v3
- **Goal:** `AmapoaniSpeech` turns text into timed audio and audio into text, reusable by CUE.
- **Done when:**
  - [x] `SpeechSynthesizer` streams 24 kHz mono audio with a source-text range and time for each spoken word. "$2,450", "3:30 PM" and "12%" map back to the characters the user sees, and ranges always ascend, never overlap and stay in bounds.
  - [x] `SpeechTranscriber` takes 16 kHz mono audio and returns text with word times.
  - [x] English and Spanish are chosen per paragraph; a short paragraph inherits the previous language. German and other text returns `unsupportedLanguage` and is never spoken by the wrong voice.
  - [x] Missing files return `missingAssets` with no network request, proven by a blocked network. Empty, symbol-only, emoji-only and 100,000-character input behaves as documented.
  - [x] On the bake-off passages, first sound is at most 150 ms for sentences up to 130 characters and 400 ms for the long ones. Parakeet's 95th percentile is at most 250 ms.
  - [x] On the bake-off clip list, word error rate is at most 0.5 points above the recorded result per language, with the same scorer.
  - [x] Evidence compares speed and disk size with and without Kokoro's folded generator, so T2-3 downloads the smallest set that keeps the speed.
- **Files:** `Sources/AmapoaniSpeech/Engines/**`, `Sources/AmapoaniSpeech/Contracts/**`, `tests/AmapoaniSpeechTests/**`, `scripts/bench-speech/**`.
- **Routing:** Level 5 | Go, starting from the working bake-off code; Neon Medium only if it gets stuck | Test author: no | Blocked by: T0-1.

**Wave 1 audit:** done by Neon Medium on 2026-12-23. Five faults reported, four confirmed and fixed. The live probe of T1-2 waits for the owner.

---

## Wave 2 — Audio, processes, models and views

### T2-1: Audio capture and playback
- **Goal:** Clean recording at any volume, and smooth playback and scrubbing.
- **Done when:**
  - [x] Resampling uses a persistent `AVAudioConverter`. A 10 kHz tone at 48 kHz is attenuated by at least 50 dB, and 44.1 kHz chunks give the expected length within 2 samples with no click at the joins (P1-1).
  - [x] The audio callback allocates no memory and holds its lock under 50 µs at the 99th percentile (P1-2, P4-2).
  - [x] **Quiet speech is kept.** The fixed volume threshold is gone (P1-3). All 90 bake-off English clips reach the engine and return text. Only digital silence and recordings under 0.3 s are refused before the engine.
  - [ ] Silence, white noise and 5 real room recordings (fan, keyboard, street, café, empty room) insert no text. If room noise produces words, the worker reports it with numbers before adding any filter.
  - [ ] Unplugging or switching an audio device during recording or playback recovers without a crash or lost audio already captured (P1-4).
  - [x] Playback stores 16-bit audio, refuses mismatched sample rates and queues at most 3 chunks. 200 rapid seeks end within 50 ms of the target position (P1-5).
- **Files:** `Sources/AmapoaniSpeech/Audio/**`, `tests/AudioEngineTests/**`.
- **Routing:** Level 4 | Go | Test author: yes, Free | Blocked by: T1-3.

### T2-2: Speech workers, pool and idle unload
- **Goal:** Each engine runs in a process that can be stopped, restarted and unloaded safely.
- **Done when:**
  - [x] `ahampo-speech` serves `reading` or `dictation` over framed messages, without `DYLD_LIBRARY_PATH`. Truncated, oversized and random messages end in an error, never a hang (P2-1).
  - [x] Cancelling during start-up prevents the spawn. A hung worker is gone within 500 ms (P2-2). A crashed worker is replaced, and the next request succeeds (P2-3).
  - [x] Reading audio reaches the app as it is made. The process boundary adds at most 30 ms to first sound.
  - [x] Both workers unload after 5 minutes hidden, counted correctly across sleep, and stay loaded with Keep Loaded or while the Capsule is visible (P3-1, [ADR-0003](adr/0003-disposable-swift-speech-workers-and-idle-unload.md)).
  - [ ] Evidence records memory before and after unload, and reload time. It also states whether rebuilding or re-signing the app repeats first-time preparation.
- **Files:** `Sources/ahampo-speech/**`, `Sources/AmapoaniSpeech/Workers/**`, `tests/SpeechWorkerTests/**`.
- **Routing:** Level 4 | Go | Test author: yes | Blocked by: T1-3.

### T2-3: Model library and first-time preparation
- **Goal:** Models are downloaded, verified and prepared once, visibly and without touching anyone else's files.
- **Done when:**
  - [ ] Both models download at the pinned revisions, without an account, to their own subfolders of `~/Library/Application Support/Local Speech Models`. An interrupted download resumes; a corrupt file is rejected and leaves the working copy intact.
  - [x] A before-and-after hash of every other file in a fixture folder is identical, including Whisper and Kokoro v1.0 files.
  - [x] Preparation runs right after download with progress states `downloading`, `verifying`, `preparing`, `ready` and `failed`. It reruns after a system update, and one capability can be used while the other prepares.
  - [x] Hashes are cached by path, device, inode, size and time; no hashing runs on the main thread (P4-1). URL sessions are released (P3-4).
  - [x] Bundled voice samples are regenerated with Kokoro v3 as `.m4a` (P4-3).
- **Files:** `Sources/AmapoaniSpeech/Models/**`, `Sources/AmapoaniUI/Resources/VoiceSamples/**`, `tests/ModelLibraryTests/**`.
- **Routing:** Level 3 | Go | Test author: no | Blocked by: T1-3.

### T2-4: Five-state Capsule views
- **Goal:** Native AppKit views draw any `CapsuleViewState` and emit `CapsuleAction`, with no engine or app code.
- **Done when:**
  - [x] All five states match the sizes and behaviour in the [Capsule specification](specs/capsule-redesign-specification.md), light and dark. The bottom edge moves 0 px on expand and collapse.
  - [x] Screenshots of all ten combinations are compared with the [HTML prototype](specs/Minimalist-Desktop-Capsule-Prototype.html); every visible difference is listed for the owner.
  - [x] The panel never takes focus in Idle or Compact, and takes it only for inline editing.
  - [x] Every control has a VoiceOver name, a logical order and a keyboard route. Reduce Motion and Increase Contrast are respected.
  - [x] Follow Along updates a 20,000-character passage in under 4 ms per word step.
  - [x] The Capsule stays on screen for every edge, scale and display removal case.
- **Files:** `Sources/AmapoaniUI/Capsule/**`, `tests/CapsuleLayoutTests/**`, `scripts/capsule-screenshots.sh`.
- **Routing:** Level 4 | Go; Helium High compares screenshots | Test author: no | Blocked by: T1-1.

**Wave 2 audit:** one fresh Neon Medium audit of T2-1, T2-2 and T2-3; a second, visual one of T2-4. Done on 2026-12-23: three faults in the code and two in the pictures, all confirmed and fixed in T2-6 and T2-5. Still open, with the owner: real room recordings, real unplugging, the real download, and the first load after re-signing.

---

## Wave 3 — Features and app

### T3-1: Reading
- **Goal:** One click reads the Selection, or the Draft, with Follow Along.
- **Done when:**
  - [x] Tests cover Selection, Draft fallback, empty, pause, resume, stop, seek, speed, edit-then-play and natural end, all with fake engines.
  - [x] With real engines, sound starts within 400 ms of the action when loaded, and within 2.5 s after an idle unload.
  - [x] Highlighted words stay within 100 ms of the audio over a 5-minute passage, including after seeks and speed changes.
  - [x] Phrases join without clicks or audible gaps beyond the intended pause. Measured in the samples; the owner listens in Wave 4.
  - [x] German text shows the "not available yet" message and keeps the Draft.
  - [x] While a Selection is read, the text box is a note-taking Draft: 1,000 random edits there never pause or change the Reading. Follow Along for a Selection is a context-menu switch.
  - [x] The skip list, natural or compressed pauses and the reading time limit work as in the [user guide](guide.md). Follow Along shows the filtered text; the Draft keeps the original.
  - [x] Every spoken word reaches Follow Along, including the last words of a passage when the engine gives no timing for them.
- **Files:** `Sources/AmapoaniFeatures/Reading/**`, `tests/ReadingTests/**`.
- **Routing:** Level 4 | Go | Test author: yes | Blocked by: T1-1, T1-2, T2-1, T2-2.

### T3-2: Dictation
- **Goal:** Speech becomes text at the right place, live when expanded.
- **Done when:**
  - [x] Compact Dictation delivers to the verified Destination, or opens the Draft with the text kept when there is none or Delivery fails.
  - [x] Expanded Dictation shows words within 1 s of speech and commits a segment after a pause or 20 s. User edits survive 1,000 random edit and segment interleavings.
  - [x] Live text and the final text of the same recording differ in at most 2 % of words on the bake-off clips. Missed, accepted by the owner on 23 December: they are only the first guess.
  - [x] Two failed previews in a row do not stop later ones (P3-2). A Service request during Delivery is refused safely (P3-5).
  - [x] Stop to delivered text takes at most 500 ms for a 10-second recording when loaded.
  - [x] If the engine fails, the app retries once by itself. If that fails too, the recording is kept, with Retry and Discard.
  - [x] The dictation time limit ends a recording normally and keeps its text.
- **Files:** `Sources/AmapoaniFeatures/Dictation/**`, `tests/DictationTests/**`.
- **Routing:** Level 4 | Go | Test author: yes | Blocked by: T1-1, T1-2, T2-1, T2-2.

### T3-3: App shell and bundle
- **Goal:** A launchable app built against the frozen protocols, so it does not wait for T3-1 or T3-2.
- **Done when:**
  - [x] The app delegate is under 250 lines and owns no audio, worker or model state (P6-3).
  - [x] Shortcuts, menu-bar menu, Capsule context menu, macOS Service, launch handoff and single-instance behaviour pass their tests with fake coordinators.
  - [x] `scripts/bundle-app.sh` makes a preview app that contains `ahampo-speech` and the SwiftPM resource bundles, launches from another folder and passes `codesign --verify --deep --strict`.
  - [ ] The Capsule appears within 100 ms of the shortcut. Measured with fakes only; the live check is in T4-1.
- **Files:** `Sources/AHAMPO/**`, `Sources/AmapoaniFeatures/Shell/**`, `tests/AppShellTests/**`, `scripts/bundle-app.sh`.
- **Routing:** Level 3 | Go | Test author: no | Blocked by: T1-1, T1-2, T2-4.

**Wave 3 audit:** joined with the Wave 4 audit by Opus, because the whole app is ready at the same time.

**With the owner, before Wave 4:** rehearse signing on a copy of the app with the existing "AHAMPO Local Development" certificate, and confirm the choice for T5-2. The owner enters any password.

---

## Wave 4 — Whole app

Changed on 23 December: T4-1 became three parts, so that two can run at once and stronger models can take larger pieces. One test writer (not a programmer of this wave) writes the tests of the parts W4-1 and W4-3 first.

### W4-1: The owner's answers
- **Done when:**
  - [x] After the global shortcut the Capsule has the keyboard in every state: Command-V and Control-V paste, Control-D dictates, Control-S reads, Return finishes, Escape cancels or hides. Hiding or inserting gives the keyboard back to the app used before.
  - [x] While a Dictation runs, Undo takes back the user's last edit and keeps every dictated word; Redo brings the edit back. After the Dictation, one Undo removes it, as before.
  - [x] The stored setting "expand upward or downward" works: the bar stays where it is and the card grows in the chosen direction, or in the other one when there is no room.
  - [x] When the Dictation time limit is reached, a soft sound plays after recording has ended, and the text is kept.
- **Routing:** Helium High | Test writer: SubQ | Blocked by: T3-1.

### W4-2: Settings window
- **Done when:** the Settings lines of T4-1 below, against protocols and with pictures of every page in light and dark.
- **Routing:** Helium High | Blocked by: T3-1.

### W4-3: Wiring
- **Done when:** the remaining lines of T4-1 below: real coordinators, one model library, one worker pool, first launch.
- **Routing:** Neon Medium | Test writer: SubQ | Blocked by: T3-2, W4-1, W4-2.

### W4-4: The owner's changes to the journey list
- **Done when:**
  - [x] Control keys only in the small Capsule; a Command key there reaches the app in front, which has the keyboard again.
  - [x] Command-Control-A is a summon choice and the default for new users; it shows and hides.
  - [x] Play after an edit continues at the same place of the edited text.
  - [x] A soft, low sound with the message when there is nothing to read.
  - [x] Paste button and Control-V act alike: replace when small, insert when expanded, always insert during a Dictation.
- **Routing:** Helium High | Test writer: SubQ | Blocked by: W4-3.

### W4-5: Fixes from the audit of the whole app
- **Done when:**
  - [x] A voice sample never ends a Dictation or a recording kept for Retry.
  - [x] Escape after Stop loses no words.
  - [x] The main app gives back the memory used for checking the models.
  - [x] A message never survives hiding the Capsule.
  - [ ] (live check open) The keyboard returns to the other app after an insertion, without calling `resignKey()` directly.
  - [x] No engine stays loaded while hidden after a microphone check; a hung engine is stopped and Retry offered; a cancelled preview does not stop a start that others wait for.
- **Routing:** Neon Medium | Test writer: SubQ | Audit: Opus | Blocked by: W4-3.

### W4-6: Where dictated words go after an edit or a click
- **Done when:**
  - [x] The rule in the journey row `dictate-into-draft` holds for text, live words, Undo and Redo.
- **Routing:** Neon Medium | Test writer: SubQ | Blocked by: W4-4, W4-5.

### W4-7: Fixes from the second audit
- **Done when:**
  - [x] Command keys in the small Capsule go before the menu to the app in front, with the original key; Command-Q there never quits Amapoani.
  - [x] Only Discard deletes a recording kept for Retry; Retry always really tries again.
  - [x] Play after an edit continues at the last known word, also after a pause between sentences or a moved time bar.
  - [x] A late insertion never puts the words in both places.
  - [x] Hiding or quitting while recording is Stop; the next press hides or quits.
- **Routing:** SubQ (code) | Test writer: SubQ, another session | Audit: Opus.

### T4-1: Settings, wiring and live checks
- **Goal:** The complete preview app works in real use.
- **Done when:**
  - [ ] Real coordinators replace the fakes, with one model library and one worker pool. Settings callbacks are connected once.
  - [ ] Settings shows each model's state, size and progress; voices with samples; speed; language; idle minutes (1–60); and Keep Loaded. It has no token field.
  - [ ] Every setting in the [user guide](guide.md) still exists and works, including theme, app icon, position, shortcuts, microphone key, skip list, pauses, session limits and the Access page. Anything dropped is listed for the owner first. The guide is updated.
  - [ ] Menus with any stored index open safely (P3-3). Adding a folder clears only that folder's detached models (P3-5). Opening Settings never blocks the main thread for more than 50 ms.
  - [ ] A new user can go from first launch to first Reading and first Dictation without documentation, and sees why the app is waiting during preparation.
  - [ ] Every row of the approved [journey contract v2](../tests/journeys/contract-v2-draft.md) passes in the preview app.
  - [ ] Settings offers the macOS clipboard permission, as today: without "always allow" the app does not read the clipboard, because macOS would interrupt the user with a prompt.
- **Files:** `Sources/AmapoaniUI/Settings/**`, `Sources/AHAMPO/Composition.swift`, `tests/SettingsTests/**`, `evidence/T4-1/**`.
- **Routing:** Level 3 | Go; Helium High for guided live checks | Test author: no | Blocked by: T2-3, T3-1, T3-2, T3-3, and the owner's approval of the contract.

**Wave 4 audit:** one fresh audit by Opus, before the build goes to the owner. Every finding comes with the smallest fix.

---

## Wave 5 — Cutover and release build

These two tickets run one after the other, because both change the build scripts.

### T5-1: Remove old code, sweep comments, update documents
- **Goal:** One codebase, with no trace of the old runtime.
- **Done when:**
  - [ ] `app/`, `core/`, `speech/`, the old regression tests and Whisper, sherpa-onnx and Cargo build steps are deleted (P6-1, P6-2). Each old test's case is listed beside the new test that covers it, or the reason it no longer applies.
  - [ ] `python3 scripts/check-no-comments.py` reports 0 violations in the whole repository.
  - [ ] `THIRD_PARTY.md` and `licenses/` cover FluidAudio, its bundled libraries, Kokoro and Parakeet Ultra with the CC BY 4.0 credit. A planted missing notice fails the licence check.
  - [ ] Architecture, build, guide and setup documents match the new app; every command in them runs.
- **Files:** the deletions above, `docs/{architecture,build,guide,setup}.md`, `README.md`, `THIRD_PARTY.md`, `licenses/**`, `scripts/**`, `.github/workflows/checks.yml`.
- **Routing:** Level 2 | Free | Test author: no | Blocked by: T4-1.

### T5-2: Signed build, upgrade test and disk image
- **Goal:** An app that installs over the current one and keeps its permissions from then on.
- **Done when:**
  - [ ] `scripts/package-dmg.sh` never replaces a stable signature with an ad hoc one. It takes the identity chosen by the owner and refuses to package if it is missing.
  - [ ] The app uses Hardened Runtime with only the entitlements it needs, and `codesign --verify --deep --strict` passes.
  - [ ] Two consecutive builds installed over each other keep Accessibility and Microphone access. Moving from today's ad hoc app may need one last grant, done with the owner.
  - [ ] Preferences and model files from the current version survive the upgrade, tested on a copy first.
  - [ ] The journey contract passes again on the signed app. Evidence has a before-and-after table of first sound, dictation time, launch time, memory and app size.
- **Files:** `scripts/package-dmg.sh`, `scripts/install-build.py`, `scripts/bundle-app.sh`, `evidence/T5-2/**`.
- **Routing:** Level 4 | Go; signing steps by the orchestrator with the owner | Test author: no | Blocked by: T5-1.

**Final audit:** two fresh Neon Medium audits that do not see each other's verdicts, because replacing the installed app is hard to undo.

---

## Outside this plan

- **Better Spanish voice.** ZONOS3 scored best but missed the agreed 4. After T4-1, consider it as an optional voice for macOS 26, behind `SpeechSynthesizer`.
- **German Reading.** Needs an engine that the owner likes; none has qualified yet.
- **CUE.** When Wave 5 passes, update the `amapoani-to-cue-speech-backend` note in `shared_context`: CUE can adopt `AmapoaniSpeech` with Parakeet Ultra and Kokoro v3.
