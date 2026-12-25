# T3-1 Reading

One click reads the Selection, or the Draft, with Follow Along.

## What was built

`Sources/AmapoaniFeatures/Reading/`:

| File | Holds |
| --- | --- |
| `ReadingContracts.swift` | `ReadingClock`, `ReadingSettings`, `ReadingPreparation`, `ReadingMessages` and the `ReadingPlayback` seam that `AudioPlayback` already satisfies |
| `ReadingPreparation.swift` | `ReadingRequestPreparing`, the one prepare step the shell calls: text and source in, a filtered `ReadingRequest` with its language and voice, or a message out |
| `ReadingLanguage.swift` | `ReadingLanguageDetector` (certainty rules) and `ReadingPhraseSplitter` (plans up front, text and offset map on demand) |
| `ReadingCoordinator.swift` | `ReadingCoordinator: ReadingCoordinating`: streams phrases into playback with a bounded look-ahead and reports `playing`, `progress`, `finished` and `failed` with the task ID |
| `ReadingFakes.swift` | `ManualReadingClock`, `StaticSelectionReader`, `FakeReadingPlayback` and `FakeReadingSynthesizer` for tests and later tickets |

The coordinator keeps no interaction state and never edits the Draft. It is handed a `SpeechSynthesizer`, a `ReadingPlayback`, a clock and a settings closure. The shell decides which text is read, reads the Selection once, and calls `ReadingRequestPreparing` for every way a Reading starts (Selection, Draft, macOS Service, request-draft). The coordinator never reads the Selection.

## Behaviour and where it comes from

- **Selection, else Draft.** The shell reads the Selection on each Read Aloud, uses it when it is readable and not blank, otherwise the Draft, otherwise a quiet message (or the permission message when Accessibility is missing).
- **Filter.** The prepare step applies `ReadingFilter`. If nothing readable remains the message is "There’s no text to read after applying your skip list." Follow Along text is the filtered text; the Draft keeps the original because nothing writes it.
- **Language.** Auto uses the old app's Spanish thresholds, but refuses a language only when it is clear: at least four words, the top language at 0.85 or more, English and Spanish both under 0.10, and the text not mostly capitalized names or an address. Measured counts: 40 of 40 short English lines read as English, 40 of 40 short Spanish lines as Spanish, 0 of 10 addresses, names, numbers, URLs and foreign greetings refused, and 9 of 9 German, French, Italian and Portuguese sentences and paragraphs refused (3 German, 2 French, 2 Italian, 2 Portuguese). Only `primary` can refuse, before synthesis starts. `phrase` is non-throwing: an unsupported phrase is read in the previous phrase's language, or the primary language at the start, so a German, French or Japanese quote inside an English or Spanish article never stops it.
- **German** shows "German reading is not available yet." and keeps the Draft.
- **Order.** `start` plans phrases, detects each phrase language just before it is needed, prepares the engine, then requests phrases one at a time. The first chunk is appended and played at once; synthesis continues while audio plays.
- **Look-ahead.** Synthesis waits while `playback.duration - playback.position >= 60 s`. A seek past the generated audio is left to `AudioPlayback`'s pending seek, which resolves when enough audio exists.
- **Progress.** The ticker restarts whenever new words arrive and wakes at the next word start, at most every 240 ms, and not while paused. Words are kept sorted and each is reported once. Ranges are UTF-16 ranges in the filtered text.
- **Untimed words.** Any visible word the engine gave no timing for is spread between the last timed word and the end of speech.
- **Speed** sets `playback.speed` at once. **Voice** is chosen when a reading starts, as in the old app.
- **Ending.** Stop, a new `start`, or any failure cancels synthesis, stops playback, cancels the ticker and ignores later reports from the old task.
- **Reading time limit, as the old app does it.** `app/main.swift` set `readingCap = readingMinutes * 60` when a reading began, stopped generating phrases once `track.end + 0.001 < readingCap` failed, clipped the last phrase to the cap in `Track.append`, and let playback end naturally. The coordinator stops requesting phrases at the limit, clips samples, cancels the stream and finishes when playback reaches the end. One difference: the old app showed "That passage is beyond the generated audio." for a seek past the cap; the frozen event has no notice, so such a seek is dropped at the end.
- **Paragraph pauses, as the old app does it.** The old worker appended a silent tail at a paragraph end: at least 430 ms (180 ms compressed) after trailing quiet samples, with a floor of 280 ms (100 ms). The coordinator reproduces it exactly.
- **Lazy splitting.** Phrase plans are made once; each phrase's text, offsets and language are built when requested, so a 100,000-character reading starts at once.

## Measurements with real Kokoro v3

From `real-engine.txt` (release build, commit `a40ed0e`, Kokoro v3 in process, no sound played). Load average `{ 5.21 5.10 5.53 }` at the start and `{ 8.40 7.06 6.29 }` at the end.

| Measure | Result | Limit |
| --- | --- | --- |
| First scheduled audio, engine loaded, median of 9 | 112.4 ms | 400 ms |
| First scheduled audio, fresh engine (idle unload), median of 9 | 1156.4 ms | 2500 ms |
| First scheduled audio, 100,000 characters, median of 3 | 139.2 ms (was 1322.9 before lazy splitting) | 400 ms |
| Largest word delay, real time, system clock, 3 runs of about 65 s with one seek each | median 0.00 ms, 95th percentile 0.00 ms, largest 10.00 ms | 100 ms |
| Largest word delay, sampled every 10 ms of played audio (305.2 s, 2 seeks, 3 speed changes) | 0.00 ms over 27,743 samples | 100 ms |
| Highlight interval error | 0.00 ms | 100 ms |
| Highlight position error against the playback frame | 0.5 ms | - |
| Words reaching Follow Along | 924 of 924 | all |
| Phrase join sample discontinuity | 0.0 | no click |
| Paragraph pause, natural / compressed | 280.0 / 100.0 ms | as the old app |
| Unintended gap at joins | 0.000 ms | no audible gap |

The real-time test uses `SystemReadingClock` and a fake output device advanced every 10 ms in real time from a detached task that hops to the main actor for each sample, so it sees a busy main actor. The manual-clock run alone cannot: the ticker and the sample are driven by the same clock. A fake busy engine, sampled every 10 ms, shows a largest word delay of 31.3 ms.

## Faults planted

`plant-faults.py` mutates one behaviour at a time and runs the test that should catch it; the tree is restored after each. See `faults.txt`: six faults, six caught.

## Thread sanitizer

`tsan.txt`: `swift test --sanitize=thread --filter Reading`, no ThreadSanitizer report. The flaky test at `ReadingPlaybackTests.swift` was the test's fault, not the code's: it slept a fixed 130 ms and then checked the stream's cancel count, which is too short under TSan. It now waits for the cancellation with a timeout. The cancellation itself was always propagated.

## Not verified

- Nobody has listened to it. Joins are measured as sample discontinuity and pause length, not by ear.
- macOS 15 is untested; this Mac runs macOS 27.
- The app shell, Capsule views and the worker pool are separate tickets; the real-engine measurements run the engine in process.
- Live Selection reading in other applications is T1-2's probe, not repeated here.
