# Amapoani 2.0 Code Audit (2026-12-24)

Written by Gemini 4 Neon through Antigravity, by reading the code only. Claude then checked part of it against the code; the result is below and wins over the findings where they differ. Line numbers belong to version 2.0 as first published and can be slightly off.

## Check of the findings

| Finding | Result of the check |
| --- | --- |
| B1, B2, B5, P1, S3, R3, R4 | Confirmed in the code. None was reproduced in the running app. |
| B4 | Harmless. FluidAudio loads a missing voice on first use, so at most the first sentence with Dora starts a little later. |
| R2 | Confirmed for the signing options and the preview identifier. It matters for a public download, not for daily use. |
| S1 | One more dependency: `tests/CapsuleLayoutTests/AppMessageReadabilityTests.swift` reads `app/main.swift`. Move those messages into the test first. |
| S7 | Wrong that nothing uses `evidence/`. `MinimalAssetSetTests` reads `evidence/T1-3`, `ModelLibraryReviewTests` reads `evidence/T2-3/voice-rows-fixed.json`, and two scripts write there. Move those files to `tests/` before deleting the rest. |
| U2 | Easier than described for English. FluidAudio 0.18.8 has `KokoroAneManager.setEnglishCustomLexicon`, which corrects a word by its phonemes without changing the displayed text. No such function was found for Spanish. |
| All others | Not checked. Confirm them before changing code. |

## Summary

Amapoani 2.0 is well-structured around a pure `InteractionStore`, isolated speech workers, and strict clipboard safety, but has a few real defects, idle-CPU waste, broken v2 packaging scripts, and ~6,670 lines of removable v1/scaffolding code.

Five most valuable actions, in order:
1. **Fix Follow Along paragraph-pause drift (`B1`)** — add paragraph silence duration to `run.totalAudioDuration` in `ReadingCoordinator.swift` so multi-paragraph highlighting stays in sync.
2. **Replace `ParentWatch` 20–45 ms polling with `kqueue` (`P1`)** — eliminates 44–100 idle wakeups/sec from resident speech workers, especially with `Keep Loaded` on.
3. **Fix v2 bundling and DMG packaging (`R2`, `R3`)** — add `--options runtime` (Hardened Runtime), add a production `local.ahampo.capsule` bundle mode, move `app/Info.plist`, and remove v1 sherpa/onnx `rm` lines from `package-dmg.sh`.
4. **Remove v1 legacy code and `evidence/` (`S1`, `S2`, `S7`)** — deletes ~6,671 lines of unused v1/scaffolding code and ~10.1 MB of dead assets and ticket logs once `app/Info.plist` and the legacy Linux CI job are updated.
5. **Prepare `AmapoaniSpeech` and `Domain` for future updates (`P2`, `U2`–`U4`)** — lazily load Kokoro language managers and decouple `ReadingVoice` / `SpeechLanguage` from hardcoded 2-language enums before adding new voices, languages, or a pronunciation dictionary.

---

## 1. Bugs

### B1. Follow Along highlighting drifts earlier after every paragraph break
- **Severity:** High | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniFeatures/Reading/ReadingCoordinator.swift:368-407, 432, 471-478, 535-545, 641`
- **What is wrong:** When a phrase ends a paragraph, `ReadingCoordinator.synthesize` appends 100–430 ms of silence via `appendAudio(run, samples: samples, sampleRate: phraseRate, words: [])` (lines 471–478). `appendAudio` advances `run.emittedAudioDuration` and `playback.duration`, but `run.totalAudioDuration` is never incremented by that silence duration. The next paragraph computes word timestamps from `phraseStart = run.totalAudioDuration` (line 368), while `emitProgress` looks up words against `playback.position` (line 641), which includes all appended silence frames.
- **How it shows:** Steps: read any text with two or more paragraphs while Follow Along is visible. Word highlighting runs 100–430 ms early after the first paragraph break, 200–860 ms early after the second, and 1.5–2+ seconds early after five paragraphs. The reading duration cap (`capSeconds - run.totalAudioDuration`) also undercounts playback time by the sum of paragraph pauses.
- **Suggested change:** Add `run.totalAudioDuration += Double(allowed) / Double(phraseRate)` immediately after appending paragraph silence (lines 471–478), or derive `phraseStart` from `run.emittedAudioDuration` after flushing `smoother.finish()`.

### B2. Cancelled model preparation and worker shutdown busy-spin at 100% CPU
- **Severity:** Medium | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniSpeech/Workers/WorkerModelPreparer.swift:60-72, 173-182` and `Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift:928-953`
- **What is wrong:** `WorkerModelPreparer.waitForExit` and `SpeechEnginePoolCore.waitForExit`/`waitUntil` poll in a `while` loop calling `try? await Task.sleep(nanoseconds: ...)` until `ContinuousClock.now >= deadline`. When executed from an already-cancelled task (for example, cancelling model setup in `WorkerModelPreparer.prepare`, where the `catch` block calls `Self.stop` while `Task.isCancelled` is true), `Task.sleep` throws `CancellationError` immediately without yielding or sleeping, turning the loop into a tight 100% CPU spin until the deadline expires (up to 3.3 s in `WorkerModelPreparer`).
- **How it shows:** Steps: start model preparation in Settings and click Cancel while `ahampo-speech` is compiling Core ML models (or unload a slow-exiting worker from a cancelled task). One CPU core spikes to 100% for up to 3.3 seconds.
- **Suggested change:** Wait on `Process.terminationHandler` (resuming a continuation with a timeout task) instead of polling with `try? await Task.sleep` inside a cancelled task.

### B3. Tail words of a clause are computed and discarded in Kokoro synthesizer
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniSpeech/Engines/KokoroSpeechSynthesizer.swift:339-348`
- **What is wrong:** After the `for try await result in stream` loop finishes for a clause, if `nextNormalized < normalizedCount`, lines 339–348 interpolate timestamps into `normalizedTimes[index]` for the remaining tokens and then never emit `SpeechWord`s for the unemitted `alignedGroups`. The computed timestamps are discarded at the end of the loop iteration.
- **How it shows:** Steps: read a multi-clause text where Kokoro's phoneme timeline stops short of `normalizedCount` on an earlier clause. The trailing words of that clause are skipped in Follow Along (unlike the final clause of the document, which `ReadingCoordinator.completeMissingWords` patches).
- **Suggested change:** Emit remaining unemitted `alignedGroups` after the fallback interpolation (or remove the dead interpolation block if `ReadingCoordinator` handles gaps).

### B4. `ef_dora` is marked preloaded in Kokoro without being preloaded
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniSpeech/Engines/KokoroSpeechSynthesizer.swift:133-145, 222-235`
- **What is wrong:** `loadEverything()` initializes `spanish` with `preloadVoices: [KokoroVoiceCatalog.defaultSpanishVoice]` (`em_alex`), yet inserts `"ef_dora"` into `loadedVoices` (line 142). When a synthesis request selects `ef_dora`, the lazy-preload loop at line 222 (`where !loadedVoices.contains(voice)`) skips `manager.initialize(preloadVoices: [voice])`.
- **How it shows:** Suspected first-utterance stall or voice-not-loaded error when switching the Spanish voice to Dora (`ef_dora`), depending on whether FluidAudio 0.18.8's `synthesizeStreaming` lazy-loads unpreloaded voices on demand.
- **Suggested change:** Remove `"ef_dora"` from the initial `loadedVoices` set (or add it to `preloadVoices` if eager loading is intended).

### B5. Accessibility permission polling timer runs indefinitely if user declines
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AHAMPO/SettingsAdapters.swift:72-86`
- **What is wrong:** `LiveAccessAdapter.requestAccessibility()` starts a 1-second repeating `Timer` that only invalidates when `accessibility.isTrusted` becomes `true`. If the user clicks the button and closes Settings without granting Accessibility, the timer continues firing every second for the rest of the process lifetime, calling `onAccessChanged` -> `settingsController.refreshPreferences()`.
- **How it shows:** Steps: open Settings -> Access without Accessibility granted, click Request Accessibility, dismiss the macOS prompt, and close Settings. The app wakes the main thread every second indefinitely to rebuild the Settings state snapshot.
- **Suggested change:** Stop polling after a bounded window (e.g., 60–120 s) or when Settings closes, and re-check on window open / app activation.

### B6. Cancelled transcription request IDs accumulate in `cancelledTranscribe`
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniSpeech/Workers/SpeechWorkerPool.swift:257-263, 881-889`
- **What is wrong:** In `cancelTranscription`, if `activeTranscribe.removeValue(forKey: requestID)` is `nil` (because the transcription already finished just before task cancellation ran), `requestID` is inserted into `roles[role]?.cancelledTranscribe` and never removed until the worker exits or unloads.
- **How it shows:** Slow unbounded growth of `cancelledTranscribe: Set<UInt64>` during long `Keep Loaded` sessions where live preview tasks are frequently cancelled right as they complete.
- **Suggested change:** Track whether `requestID` was already completed or cap/prune IDs below `nextRequestID` once `withCheckedThrowingContinuation` has registered the request.

---

## 2. Speed and Memory

### P1. `ParentWatch` polls in an infinite 20–45 ms loop in every resident worker
- **Severity:** High | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/ahampo-speech/ParentWatch.swift:21-51`
- **What is wrong:** Each `ahampo-speech` child process runs a dedicated thread that loops forever calling `poll(&descriptor, 1, 25)` + `usleep(20_000)` (~22–50 wakeups/sec per worker). When both Reading and Dictation workers are resident (for 5 minutes after every use, or continuously with `Keep Loaded`), the two workers wake the CPU 44–100 times per second while completely idle.
- **How it shows:** Elevated idle wakeups and laptop battery drain whenever workers are resident.
- **Suggested change:** Replace the polling loop with a blocking `kqueue` watching `EVFILT_PROC` (`NOTE_EXIT`) on `originalParent` and `EVFILT_READ` on `STDIN_FILENO` for zero idle wakeups.

### P2. Kokoro worker eagerly loads and prewarms both English and Spanish models at startup
- **Severity:** Medium | **Effort:** Medium | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniSpeech/Engines/KokoroSpeechSynthesizer.swift:123-138`
- **What is wrong:** `loadEverything()` unconditionally creates, initializes, and prewarms (`[.stages, .baseAlbert]`) two separate `KokoroAneManager` instances (`english` and `spanish`) before reporting `.ready`, even when the user only reads one language.
- **How it shows:** Roughly doubles Kokoro worker cold-start time and resident Core ML memory footprint for single-language sessions, and will scale linearly if more languages are added.
- **Suggested change:** Load the default/requested language manager first and lazily initialize additional language managers on first request for that language.

### P3. Five redundant cross-process Accessibility verification passes during Dictation delivery
- **Severity:** Medium | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniFeatures/Dictation/DictationCoordinator.swift:851-862` and `Sources/AmapoaniDesktop/Delivery.swift:273, 292, 313, 330`
- **What is wrong:** A single `.paste` delivery runs full destination verification (`verify`, ~12+ cross-process AX IPC calls including a parent walk up to 64 levels) five separate times: in `DictationCoordinator.runDelivery` (`checkDestination`), at the top of `DestinationOperations.deliver`, in `deliverInScope`, and twice inside `enqueueTemporaryText` (plus three additional `focusMatches` checks).
- **How it shows:** Noticeable delay between stopping dictation and text appearing in browser/Electron text fields, and redundant AX IPC load on the target application.
- **Suggested change:** Remove the duplicate `checkDestination` pre-calls in `DictationCoordinator.runDelivery` and `DestinationOperations.deliver`, keeping only one verification before borrowing the clipboard and one immediately before `AXPress` on Paste.

### P4. `ForwardingSpeechSynthesizer` uses an unbounded stream, defeating 10 s backpressure
- **Severity:** Medium | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AHAMPO/SpeechRuntime.swift:163-184` and `Sources/AmapoaniSpeech/Workers/SpeechWorkerSynthesisChannel.swift:150-161`
- **What is wrong:** `WorkerSpeechSynthesizer` sets `bufferingPolicy: .bufferingOldest(1)` so `SpeechWorkerSynthesisChannel` can enforce a 10-second audio buffer limit. `ForwardingSpeechSynthesizer` wraps it in a default `AsyncThrowingStream` (`.unbounded`), draining chunks as fast as the worker produces them. In addition, `SpeechWorkerSynthesisChannel.pump()` polls with `Task.sleep(nanoseconds: 5_000_000)` (200 Hz) whenever `.dropped` occurs.
- **How it shows:** Extra PCM audio buffered in memory when paused mid-phrase, and 200 Hz polling wakeups whenever backpressure actually engages.
- **Suggested change:** Return the underlying stream directly or use `.bufferingOldest(1)` with a demand signal instead of 5 ms polling.

### P5. `AppShell.replaced(_:)` reloads `UserDefaults` and recompiles `NSRegularExpression` on every live preview
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniFeatures/Shell/AppShell.swift:841-843, 875-885`
- **What is wrong:** Every live dictation preview (~every 300 ms) and segment calls `DictationReplacements.load(from: dependencies.defaults).apply(to: text)` on `@MainActor`, reading `UserDefaults`, normalizing, sorting, and compiling a fresh `NSRegularExpression`.
- **How it shows:** Avoidable main-thread CPU and allocations during live expanded dictation when replacement pairs exist.
- **Suggested change:** Cache the `DictationReplacements` instance on `AppShell` and reload it in `handlePreferencesChanged()`.

### P6. Repeated full-buffer audio copies across capture, framing, and playback
- **Severity:** Low | **Effort:** Medium | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniSpeech/Audio/AudioCapturePipeline.swift:444-451`, `Sources/AmapoaniSpeech/Workers/SpeechWorkerProtocol.swift:155-162`, `Sources/AmapoaniSpeech/Audio/AudioPlayback.swift:88-93`, `Sources/AmapoaniSpeech/Audio/AVAudioDevices.swift:263-267`
- **What is wrong:** (1) `CapturePipeline.drain()` allocates a `[Float]` from `drainBuffer`, copies into `AVAudioPCMBuffer`, allocates another `[Float]` from `outputBuffer`, then copies into `SampleChunk`. (2) `SpeechWorkerFrame.audio` copies `ArraySlice<Float>` into `Array(samples)`, copies that into `payload: Data`, and `encoded()` copies `payload` into another `Data` (~115 MB transient for a 10-minute recording). (3) `AudioPlayback` converts `Float` -> `Int16` on append and `AVAudioOutputDevice.schedule` converts `Int16` -> `Float` on playback.
- **How it shows:** Higher transient heap spikes on long dictations and avoidable per-sample work during capture and playback.
- **Suggested change:** Pass `UnsafeBufferPointer` / `ArraySlice` directly into `AudioResampler` and `appendSamples`, and write frame headers + payload without copying `payload` again.

### P7. Serial model downloads with a new `URLSession` per file and 3x receipt rewrites
- **Severity:** Low | **Effort:** Medium | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniSpeech/Models/ModelHTTP.swift:48-87` and `Sources/AmapoaniSpeech/Models/ModelLibrary.swift:1020-1042, 1483-1490, 1973`
- **What is wrong:** `ModelLibrary` downloads files strictly sequentially; `ModelHTTP.downloadOnce` creates a new `URLSession` and `OperationQueue` per file (~80+ files, losing HTTP/2 multiplexing and TLS session reuse); and each file rewrites `.receipt.json` atomically three times.
- **How it shows:** Slower first-time model setup across many small Core ML manifest/metadata files.
- **Suggested change:** Reuse one ephemeral `URLSession` across a download batch and allow bounded concurrency (e.g., 3–4 files).

### P8. Duplicate selection read on summon followed by Read Aloud
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniFeatures/Shell/AppShell.swift:1043-1055, 1152-1193`
- **What is wrong:** Showing the Capsule triggers `captureInvocation`, which calls `readSelectionWithTimeout()` on `DesktopSelectionReader`. Pressing Read Aloud immediately calls `readSelectionWithTimeout()` again without reusing the in-flight or just-completed invocation selection, queuing behind the first call on the `DesktopSelectionReader` actor.
- **How it shows:** Extra latency when pressing Control-S right after summoning the Capsule, especially on Electron/Chromium apps waking Accessibility.
- **Suggested change:** Reuse the in-flight invocation selection when still valid, or remove eager `readSelection` from `captureInvocation` and read selection only when Read Aloud is triggered.

### P9. O(N^2) linear `CFEqual` scan under lock when registering AX elements
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniDesktop/SystemBackends.swift:101-118`
- **What is wrong:** `SystemAccessibilityTree.registerElement` linearly scans every entry in `state.elements` calling `CFEqual(entry.element, element)` while holding `NSLock`. During `visibleWebArea` traversal (up to 220 nodes plus children), this performs tens of thousands of `CFEqual` checks under the lock.
- **How it shows:** Extra latency during `visibleWebArea` scans in complex browser/Electron windows.
- **Suggested change:** Index `AXUIElement` handles in a dictionary keyed by `CFHash(element)` (with `CFEqual` bucket check) instead of a full linear scan.

---

## 3. Smaller Code Base

Checked against `Package.swift`, `.github/workflows/checks.yml`, `scripts/`, and `tests/` before marking anything unused.

### S1. Legacy version 1 Swift app (`app/`) — **4,885 lines** (+ 2.1 MB duplicated resources)
- **Severity:** Medium | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `app/*.swift` (19 files, 4,879 lines), `app/Core.h` (6 lines), `app/Resources/` (~2.1 MB)
- **What is wrong:** Unused by `Package.swift`, `scripts/bundle-app.sh`, and `.github/workflows/checks.yml`. Only referenced by legacy `scripts/build.sh` — **with one exception**: `app/Info.plist` (28 lines) is still copied by `scripts/bundle-app.sh:88` and `scripts/package-dmg.sh:15`.
- **How it shows:** Two complete copies of the macOS app and all icons/voice samples live in the repo; `check-no-comments.py` must special-case `LEGACY_DIRS` to ignore it.
- **Suggested change:** Move `app/Info.plist` to `Sources/AHAMPO/Info.plist` (or `Packaging/Info.plist`), update `bundle-app.sh` and `package-dmg.sh`, and delete `app/`.

### S2. Legacy version 1 Rust core, C++ worker, and v1-only tests/scripts — **1,100 lines**
- **Severity:** Medium | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `speech/worker.cpp` (212 lines), `core/src/lib.rs` (293 lines), `tests/acceptance/core_probe.py` (113 lines), `tests/regressions/session.py` (70 lines), `tests/regressions/*.swift` (6 files, 285 lines), `scripts/build.sh` (70 lines), `scripts/bootstrap-macos.sh` (57 lines)
- **What is wrong:** None of these are used by v2 SwiftPM targets or `bundle-app.sh`. However, `.github/workflows/checks.yml:12-23` still runs a `core` Linux job that builds `core/Cargo.toml` and runs `core_probe.py` + `session.py`, and `tests/scripts/test_build_hygiene.py:56-271` (`BuildTrapTests`) still tests `scripts/build.sh`. `tests/regressions/*.swift` are not wired into `Package.swift` or CI at all.
- **How it shows:** CI spends a Linux job building and testing a Rust FFI crate that the shipping app no longer links.
- **Suggested change:** Remove the legacy `core` job from `.github/workflows/checks.yml`, retarget `BuildTrapTests` to `scripts/bundle-app.sh`, remove `bash scripts/build.sh` from `scripts/agent-rules.json` / `test_agent_rules.py`, and delete `core/`, `speech/`, `tests/regressions/`, `tests/acceptance/core_probe.py`, `scripts/build.sh`, and `scripts/bootstrap-macos.sh`.

### S3. Unused `ReadingFilter` range-mapping machinery — **~230 lines**
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniCore/ReadingFilter.swift:3-59, 102-349` and `Sources/AmapoaniFeatures/Reading/ReadingPreparation.swift:41`
- **What is wrong:** `ReadingPreparation.swift:41` calls `current.filter.filter(text).text` and discards `.parts`. The entire `ReadingFilterPart` / `FilteredReadingText.originalRanges(forOutputRange:)` / `normalizeMapped` / `buildParts` / `fallbackParts` subsystem (~230 lines) has no production caller (only `ReadingFilterTests`).
- **How it shows:** Extra complexity and double work (`filter()` runs both the mapped pass and `apply(to:)` to cross-check it) when only the filtered string is used.
- **Suggested change:** Use `apply(to:)` directly and remove `ReadingFilterPart` / `FilteredReadingText` unless Follow Along is changed to display unfiltered original text.

### S4. Wave-0 placeholder files — **41 lines**
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniCore/Placeholder.swift` (5), `Sources/AmapoaniDesktop/Placeholder.swift` (3), `Sources/AmapoaniFeatures/Placeholder.swift` (3), `Sources/AmapoaniSpeech/Placeholder.swift` (3), `Sources/AmapoaniUI/Placeholder.swift` (3), and 4 `tests/*/PlaceholderTests.swift` files (6 lines each = 24)
- **What is wrong:** Empty Wave-0 scaffolding enums and tests left behind after all targets were populated.
- **How it shows:** 9 dead files with no runtime purpose.
- **Suggested change:** Delete all 9 files.

### S5. Duplicated once-gates and single-user micro-files — **~65 lines** (8 fewer files)
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:**
  - Duplicate mutex boolean gates: `TimeoutOnceGate` (`AppShell.swift:7-17`), `OnceResumeGate` (`InvocationDestinationOwner.swift:17-27`), `DeliveryRace` (`DictationCoordinator.swift:7-17`) (~25 lines duplicated).
  - Micro-files with one caller that can be merged into their sibling/caller: `TimeLimitSound.swift` (15), `NothingToReadSound.swift` (15), `CapsulePasteRouting.swift` (17), `CommandKeyForwarding.swift` (20), `CapsuleCommandKeyInterception.swift` (33), `AudioLog.swift` (8), `AppLog.swift` (9), `ExternalApplicationTracker.swift` (23) (~40 lines of boilerplate saved).
- **What is wrong:** Small, identical helpers and 8–33 line files add indirection without abstraction value.
- **How it shows:** Extra files to navigate when tracing simple flows.
- **Suggested change:** Consolidate the three once-gates into one helper in `AmapoaniCore` and fold the 8 micro-files into their owning files.

### S6. Fragmented audit-round test files and oversized source files — **~350 lines** (test consolidation) + **1,568 lines** moved out of production binary
- **Severity:** Low | **Effort:** Medium | **Confidence:** Confirmed by reading
- **Location:**
  - Production binary test harness: `Sources/AHAMPO/SelfTest.swift` (625 lines) + `Sources/AHAMPO/SelfTestRealModels.swift` (943 lines) = 1,568 lines compiled directly into the shipping `AHAMPO` binary (plus ~200 lines of `FakeWorkerOptions` in `Sources/ahampo-speech/`).
  - Fragmented audit-fix tests: 24+ small `*AuditFixTests.swift` / `*SecondAuditTests.swift` / `*ThirdAuditTests.swift` / `ReviewRound*Tests.swift` files (23–115 lines each) that repeat harness setup (~350 lines of duplicate scaffolding).
  - Oversized source files (maintainability targets, 0 net lines saved by splitting): `ModelLibrary.swift` (2,132), `SettingsWindowController.swift` (1,821), `CapsuleView.swift` (1,718), `AppShell.swift` (1,574), `InteractionReducer.swift` (1,303), `DictationCoordinator.swift` (1,111), `SpeechWorkerPool.swift` (1,098).
- **How it shows:** Production `AHAMPO` binary carries 1,568 lines of self-test code; test suites are hard to search because regressions for one feature are split across 4–6 chronological audit files.
- **Suggested change:** Move `SelfTest*.swift` to a dedicated dev/CI target (or `#if DEBUG` / separate executable), merge small audit-round tests into their feature test files, and split `ModelLibrary.swift` and `SettingsWindowController.swift` by responsibility.

### S7. Historical `evidence/` and superseded `docs/` — **~8.5 MB**
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `evidence/T0-1` through `evidence/W4-8` (22 folders, 8.0 MB); superseded docs in `docs/handoff/0001`–`0003`, `docs/specs/backend-audit-and-agent-fix-specification.md`, `docs/specs/local-voice-stack-upgrade-guide-m4-pro-linux.md`, `docs/specs/Minimalist-Desktop-Capsule-Prototype.html`, and `docs/orchestration/`.
- **What is wrong:** `evidence/` alone is nearly 4x larger than `Sources/` (2.1 MB) and is not referenced by builds, tests, or CI.
- **How it shows:** Repo bloat and outdated specs (e.g., Phonon 40M, Linux/whisper guides) that contradict ADRs 0001–0008.
- **Suggested change:** Archive or delete `evidence/` and superseded v1/rewrite specs, keeping `GLOSSARY.md`, `docs/adr/`, `docs/guide.md`, `docs/architecture.md`, `docs/microphone-key.md`, `docs/selection-integration.md`, and current handoffs.

**Total estimated reduction:** **~6,671 lines** of code/tests/scripts deleted (4,885 + 1,100 + 230 + 41 + 65 + 350), **1,568 lines** moved out of the shipping `AHAMPO` binary, and **~10.1 MB** of dead assets/evidence removed.

---

## 4. Risk

### R1. Six catalog files verify with SHA-1 (`.gitBlobOid`) instead of SHA-256
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AmapoaniSpeech/Models/ModelCatalog.swift:48-55, 83` and `Sources/AmapoaniSpeech/Models/ModelHashCache.swift:89-123`
- **What is wrong:** Five Kokoro voice JSON files (`af_bella`, `am_michael`, `bf_emma`, `ef_dora`, `em_alex`) and `KokoroSourceGenerator.mlpackage/Manifest.json` verify with `Insecure.SHA1()` (`.gitBlobOid`), while all other non-LFS catalog files already use `.sha256` (and the converted `.bin` voice files already have SHA-256 digests in `voiceBinDigests`).
- **How it shows:** Weaker integrity check (SHA-1) on those six downloaded files compared to SHA-256 on the rest of the catalog.
- **Suggested change:** Replace those six entries with SHA-256 digests and remove `freshGitBlobOid` / `Insecure.SHA1`.

### R2. `bundle-app.sh` omits Hardened Runtime and only builds preview bundle IDs
- **Severity:** High | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `scripts/bundle-app.sh:88-103`
- **What is wrong:** (1) `codesign` is invoked without `--options runtime` (Hardened Runtime), contradicting ADR-0003 and blocking notarization/Gatekeeper distribution. (2) Lines 89–95 unconditionally overwrite `CFBundleIdentifier` to `local.ahampo.preview` and delete `NSServices`, even when a real signing identity (`AMAPOANI_SIGN_IDENTITY`) is supplied — there is no release mode in `bundle-app.sh` that produces `local.ahampo.capsule` with Services intact.
- **How it shows:** Signed v2 builds lack Hardened Runtime, lose macOS Services ("Read Selection in Amapoani"), and cannot target the production `local.ahampo.capsule` TCC identity without manual plist edits.
- **Suggested change:** Add `--options runtime` (with appropriate entitlements if needed for audio input) and a `--release` / `AMAPOANI_RELEASE=1` mode that preserves `local.ahampo.capsule` and `NSServices` while setting `LSMinimumSystemVersion` to `15.0`.

### R3. `package-dmg.sh` is broken for v2 and ships ad-hoc unsigned bundles
- **Severity:** Medium | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `scripts/package-dmg.sh:9-20`
- **What is wrong:** Line 18 runs `rm "$app/Contents/Frameworks/libsherpa-onnx-c-api.dylib" "$app/Contents/Frameworks/libonnxruntime.dylib"` under `set -e`; those v1 dylibs do not exist in v2, so DMG packaging fails immediately. It also requires `Signature=adhoc` and re-signs with `--sign -` (no Developer ID, no Hardened Runtime, no notarization).
- **How it shows:** Running `scripts/package-dmg.sh` on a v2 bundle aborts with `No such file or directory`.
- **Suggested change:** Update `package-dmg.sh` for v2 (remove the v1 dylib `rm` line, copy the moved `Info.plist`, and support Developer ID + Hardened Runtime signing when packaging releases).

### R4. `CommandKeyPasser` posts synthetic `CGEvent` keystrokes without checking Secure Input
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/AHAMPO/CommandKeyPasser.swift:10-23`
- **What is wrong:** When forwarding a Command shortcut from the compact Capsule to the frontmost app, `SystemCommandKeyPasser.passCommandKey` checks `AXIsProcessTrusted()` and `frontmostTarget()`, but does not check `IsSecureEventInputEnabled()` (unlike `DesktopDeliverer` and `DesktopSelectionReader`).
- **How it shows:** If Secure Input is active in the frontmost app, Amapoani still attempts to post synthetic `CGEvent` key-down/key-up events to that PID.
- **Suggested change:** Guard with `guard !IsSecureEventInputEnabled() else { return }` at the start of `passCommandKey`.

### R5. Production `ahampo-speech` binary exposes test-only fake modes that write arbitrary files
- **Severity:** Low | **Effort:** Small | **Confidence:** Confirmed by reading
- **Location:** `Sources/ahampo-speech/main.swift:35-79` and `Sources/ahampo-speech/WorkerServer.swift:320-341`
- **What is wrong:** `ahampo-speech` ships `fake-reading` / `fake-dictation` CLI modes (`--record-launch <path>`, `--crash-on-request-once <path>`, `--hang-start`) in the release binary, which create/append files at caller-supplied paths. (Same-user privilege, so not a privilege escalation, but unnecessary surface in a signed app helper.)
- **How it shows:** Anyone on the system can invoke the signed `ahampo-speech` helper with test flags.
- **Suggested change:** Gate fake modes behind `#if DEBUG` (used by `swift test`) so release builds only accept `reading` and `dictation`.

---

## 5. Preparation for Planned Updates

### U1. Google Antigravity integration (5a)
- **Rough size:** Small (low urgency; copy/paste and shortcuts already work well for the owner)
- **Where the change belongs:** `Sources/AmapoaniDesktop/DesktopAX.swift:318-347` (`visibleWebArea`), `Sources/AmapoaniDesktop/SelectionReading.swift:206-236, 296-305, 454-466` (`wakeKind`, `probe`, `knownChromiumBundleIdentifiers`), and `Sources/AmapoaniDesktop/Delivery.swift:202-209`.
- **What stands in the way:**
  1. Good news: all three v1 root causes from `docs/specs/GoogleIntegration.md` are **already implemented** in v2 (`AXManualAccessibility` / `AXEnhancedUserInterface` wake in `SelectionReading.swift:206-236`, zero-length caret fallthrough in `SelectionReading.swift:264-305`, and `maximumParentDepth = 64` in `Contracts.swift:335`).
  2. Remaining gap: `DesktopAX.visibleWebArea` (`DesktopAX.swift:318-347`) returns only the **single largest** `AXWebArea` and `continue`s without descending into child `AXWebArea`s (`line 336`). In multi-pane Electron apps (like Antigravity's editor + chat sidebar + nested webviews), a selection in a smaller or nested `AXWebArea` is missed.
  3. Similarly, `probe` (`SelectionReading.swift:296-305`) does not check other `AXWebArea`s in the window if `containingWebArea(field)` returns `.empty`.
  4. Electron wake-up only runs after the first failed probe (`SelectionReading.swift:158-183`), adding 0.18–2.5 s latency on the first read after launching Antigravity.
  5. Live verification against Antigravity and `gemini.google.com` remains manual (`docs/adr/0008`).

### U2. Words that are pronounced wrongly / user pronunciation dictionary (5b)
- **Rough size:** Medium (Small for plain-text respelling with Follow Along mapping; Medium-Large if true IPA phoneme overrides inside FluidAudio are also wanted)
- **Where the change belongs:**
  - `Sources/AmapoaniCore/` — new `ReadingPronunciations` type modeled on `Sources/AmapoaniCore/DictationReplacements.swift` (which already implements whole-word boundaries, Unicode precomposition, longest-first regex matching, and `UserDefaults` storage).
  - `Sources/AmapoaniUI/Settings/` — reuse `DictationReplacementEditor.swift` (116 lines, already a two-column table) for a "Pronunciation" sheet in `SettingsWindowController.swift`.
  - `Sources/AmapoaniSpeech/Contracts/SpeechContracts.swift` (`SynthesisRequest`) and `Sources/AmapoaniSpeech/Engines/KokoroSpeechSynthesizer.swift:245-268` + `SpeechTextAlignment.swift:21-98` (apply replacements before sending text to Kokoro while keeping original display text intact).
- **What stands in the way:**
  1. **Follow Along display vs. spoken text:** `ReadingPreparation.swift:41` currently mutates `ReadingRequest.text` directly for `ReadingFilter`. Doing the same for pronunciations would display phonetic respellings (e.g., `"koo-ber-net-eez"`) in Follow Along. Rewriting must happen *after* snapshot capture (inside `KokoroSpeechSynthesizer.produce`), with an explicit UTF-16 range map back to `sentence.text` because `SourceTextAligner.align` (`SpeechTextAlignment.swift:21-98`) matches by alphanumeric key and will lose exact word alignment when spellings diverge.
  2. **FluidAudio Kokoro front end:** `KokoroSpeechSynthesizer` calls `manager.synthesizeStreaming(text:voice:speed:)` (`KokoroSpeechSynthesizer.swift:245`) with plain text; FluidAudio runs its own `us_lexicon_cache.json` / `es_lexicon_cache.json` and G2P internally. Plain-text respellings work with zero FluidAudio changes; true IPA overrides require checking FluidAudio 0.18.8's lexicon API or patching a user overlay lexicon before `KokoroAneManager` initializes.
  3. **CUE compatibility:** Adding an optional field with a default value to `SynthesisRequest` keeps the `ahampo-speech` JSON frame backward-compatible with CUE (`docs/handoff/0006`).

### U3. A better reading voice or model (5c)
- **Rough size:** Large for a new/second TTS engine (Small if only exposing more of the 28 English / 3 Spanish voices already in `KokoroVoiceCatalog`)
- **Where the change belongs:**
  - `Sources/AmapoaniSpeech/Engines/` — new `SpeechSynthesizer` actor alongside `KokoroSpeechSynthesizer.swift`, plus engine selection in `Sources/ahampo-speech/main.swift:26-34` and `WorkerOptions.swift`.
  - `Sources/AmapoaniSpeech/Models/` — `ModelCatalog.swift`, `ModelContracts.swift`, `ModelLibrary.swift` (extend `ModelCapability` or add per-engine asset sets).
  - `Sources/AmapoaniCore/Domain.swift:32-84` (`ReadingVoice`), `Preferences.swift`, `Sources/AmapoaniUI/Settings/SettingsWindowController.swift`, and `Sources/AHAMPO/SettingsAdapters.swift` (`VoiceSamples/*.m4a`).
- **What stands in the way:**
  1. **`ReadingVoice` is a closed Kokoro-specific enum** (`Domain.swift:32-84`) with hardcoded `UInt8` raw values (`heart = 3`, `alex = 29`), Kokoro filenames (`af_heart`), and Kokoro `.bin` SHA-256 digests. Adding voices from another engine requires moving to string/structured voice IDs while migrating existing `UInt8` `UserDefaults` values (`readingVoice`, `spanishReadingVoice`).
  2. **Single-model `ModelLibrary` assumption:** `ModelCapability` has only `.reading` and `.dictation`, each mapping to one `ModelAssetSet` and one folder. Supporting an optional second TTS model (such as ZONOS3-Mini for Spanish, per ADR-0006) requires multi-model/per-engine catalog entries and Settings UI.
  3. **Word timings for Follow Along:** `ReadingCoordinator.swift:395-410` depends on per-word timestamps in `SpeechAudioChunk.words`. Any new engine that does not emit phoneme/word durations will need forced alignment or sentence-level fallback.
  4. **Dependency & OS gating:** `Package.swift:21` pins `FluidAudio` to `exact: "0.18.8"`, and candidates like ZONOS3-Mini require macOS 26 (ADR-0006).
  5. **CUE coordination:** Changes to `ahampo-speech` CLI arguments, protocol frames, or `.receipt.json` format must be mirrored in CUE (`docs/handoff/0006`).

### U4. More languages for reading aloud and dictation (5d)
- **Rough size:** Small for Dictation only; Large for Reading aloud
- **Where the change belongs:**
  - Language enums (currently **two separate closed enums**): `Sources/AmapoaniCore/Domain.swift:3-29` (`AmapoaniCore.SpeechLanguage`: `.automatic`, `.english`, `.spanish`) and `Sources/AmapoaniSpeech/Contracts/SpeechContracts.swift:3-7` (`AmapoaniSpeech.SpeechLanguage`: `.english`, `.spanish`, `.german`).
  - Dictation: `ParakeetSpeechTranscriber.swift:127-133`, `DictationCoordinator.swift:987-997`, `ForeignLanguageGuard.swift:8`, `SettingsAdapters.swift:216-221`.
  - Reading: `ReadingLanguage.swift:15-108`, `ReadingCoordinator.swift:309-355`, `SpeechTextPlanner.swift:188-196`, `KokoroAssets.swift:62-67`, `KokoroSpeechSynthesizer.swift:22-23, 123-145, 389-395`, `ModelCatalog.swift`, `Preferences.swift`, `SettingsWindowController.swift:54-56`, `ShellMenu.swift`.
- **What stands in the way:**
  1. **Dictation is nearly ready:** Parakeet Ultra already supports 25 European languages. The only blockers are expanding both `SpeechLanguage` enums, updating the 3 language `switch`es, and adding the new `NLLanguage` codes to `ForeignLanguageGuard.supported` (`ForeignLanguageGuard.swift:8`) — otherwise `ForeignLanguageGuard` treats valid dictation in new languages as hallucinations and re-transcribes amplified audio.
  2. **Reading has pervasive 2-language hardcoding:** `ReadingLanguageDetector`, `SpeechTextPlanner.mapLanguage`, `ReadingCoordinator` (`englishVoice`/`spanishVoice`), `KokoroSpeechSynthesizer` (`englishManager`/`spanishManager`), `Preferences` (`readingVoice`/`spanishReadingVoice`), and `SettingsWindowController` (`englishVoicePopup`/`spanishVoicePopup`) all assume exactly English and Spanish.
  3. **Memory/startup scaling:** Fixing `P2` (lazy per-language `KokoroAneManager` loading) is a prerequisite before adding more Kokoro languages; otherwise startup time and RAM scale linearly with every added language.
  4. **Model coverage:** `KokoroVoiceCatalog.otherVoices` (`SpeechContracts.swift:82-88`) lists French, Italian, Portuguese, Japanese, Chinese, and Hindi voices, but **not German**; each new Kokoro language also needs FluidAudio `KokoroAneManager(variant:)` support and its lexicon cache in `ModelCatalog`/`KokoroAssets`, while German requires a second TTS engine (`U3`).

---

## What Was Not Checked

- **No runtime execution or tests:** Per the audit brief, the app was not launched, `swift test` / `swift build` were not run, and no network calls were made. All findings are static analysis ("confirmed by reading" or "suspected").
- **FluidAudio 0.18.8 internals:** Because files outside this repository (`.build/checkouts/FluidAudio`) were not inspected, FluidAudio's internal behavior for unpreloaded Kokoro voices (`B4`), available `KokoroAneManager` language variants, and custom lexicon/IPA hooks (`U2`, `U4`) could not be verified directly.
- **Full bodies of `CapsuleView.swift` (lines 351–1718) and `SettingsWindowController.swift` (lines 351–1821):** Only the headers, state-update entry points, appearance hooks, and sheet builders were read in full; deeper layout/drawing submethods inside those two UI files were not read line-by-line.
- **Individual test files in `tests/`:** Test files were checked by name, line count, and CI references (plus full reads of `test_build_hygiene.py` and `test_agent_rules.py`), not line-by-line across all ~45,000 lines of Swift tests.
- **Live desktop behavior:** Accessibility, `NSPanel` focus, clipboard restoration, and `hidutil` microphone-key remapping were not tested live against Antigravity, `gemini.google.com`, Firefox/Zen, or macOS 15.4+ pasteboard prompts.
- **External CUE repository:** Wire-compatibility constraints for CUE were taken from `docs/handoff/0006-resume-shortcuts.md` rather than reading the separate CUE repo.
