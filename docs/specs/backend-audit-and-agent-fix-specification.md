# Amapoani Backend Audit & Agent Execution Specification

> **For the Implementing Agent:** This document is a verified, backend-only remediation plan for Amapoani. Every issue below is grounded in exact file paths, line numbers, and code from the repository.
>
> **Strict Scope Boundary:**
>
> * **IN SCOPE:** Audio capture/DSP/playback (`app/Speech.swift`, `speech/worker.cpp`), session/lifecycle/concurrency (`app/main.swift`, `app/Session.swift`, `core/src/lib.rs`, `app/DictationPreview.swift`), model/runtime integrity & storage (`app/Models.swift`, `app/SpeechRuntime.swift`, `app/VoiceLibrary.swift`), desktop/OS adapters (`app/Desktop.swift`, `app/SelectionCopy.swift`, `app/MicrophoneKey.swift`), build/packaging/CI (`scripts/*`, `.github/workflows/checks.yml`), and backend architecture.
> * **OUT OF SCOPE (DO NOT MODIFY):** Visual styling, layout, colors, shadows, control placement, or UX copy in `app/Capsule.swift` and `app/Settings.swift` (another agent owns UI). Only touch `Settings.swift` or `Capsule.swift` where explicitly noted to prevent a backend crash or remove a synchronous main-thread I/O call.

---

## Execution Rules for the Agent

1. **Test-First Verification:** For every bug in Phases 1–3, write the failing reproduction test *first*, confirm it fails against the current code, apply the fix, and confirm it passes.
2. **Do Not Break TCC / User Preferences:** Do **not** rename `CFBundleIdentifier` (`local.ahampo.capsule`), `CFBundleExecutable` (`AHAMPO`), or existing `UserDefaults` keys. Changing them breaks macOS Accessibility/Microphone permissions and wipes user settings.
3. **Preserve Existing Regression Suites:** Keep all existing tests in `tests/regressions/` and `tests/acceptance/` passing unless an obsolete dead-code path is explicitly scheduled for deletion in Phase 6.

---

## Phase 0 — CI Blind Spots & Build Script Hygiene

### P0-1: Enable macOS Build & All 6 Swift Regression Suites in CI

* **Evidence:** `.github/workflows/checks.yml:25-37`
  * Line 26: `if: github.event_name == 'workflow_dispatch'` prevents the `macos-preview` job from ever running on `push` or `pull_request`.
  * Lines 35–37: CI only compiles and runs 3 of the 6 Swift regression files (`capsule-shortcuts.swift`, `reading-filter.swift`, `microphone-key.swift`). It completely skips `tests/regressions/capsule-layout.swift`, `tests/regressions/selection-copy.swift`, and `tests/regressions/main.swift`.
* **Fix:**
  1. Remove `if: github.event_name == 'workflow_dispatch'` (or gate only heavy steps if needed, ensuring Swift tests run on every PR/push).
  2. Add compilation and execution for `tests/regressions/selection-copy.swift` and `tests/regressions/main.swift` (and `capsule-layout.swift` if headless AppKit passes on `macos-15`).
* **Verification:** CI workflow executes all Swift regression suites on `push` / `pull_request`.

### P0-2: Fix Build Staging Leak & Enable C++ Compiler Warnings

* **Evidence:** `scripts/build.sh:31, 50`
  * Line 31: `trap 'rmdir "$stage" 2>/dev/null || true' EXIT` fails silently whenever a build fails mid-way (because `$stage` is non-empty), leaking multi-MB staging directories in `work/`.
  * Line 50: `clang++ -std=c++20 -O2 ...` compiles `speech/worker.cpp` with zero warning flags.
* **Fix:**
  1. Change line 31 to `trap 'rm -rf "$stage"' EXIT`.
  2. Add `-Wall -Wextra` to `clang++` on line 50 and fix any surfaced warnings.

### P0-3: Delete Dead Script `scripts/map-microphone-key.sh`

* **Evidence:** `scripts/map-microphone-key.sh` (37 lines, 1,680 bytes) has zero references anywhere in the repository. `docs/microphone-key.md:16` confirms the legacy login helper was retired and `app/MicrophoneKey.swift` invokes `/usr/bin/hidutil` directly.
* **Fix:** Delete `scripts/map-microphone-key.sh`.

---

## Phase 1 — Critical Audio, DSP & Playback Bugs

### P1-1 \[CRITICAL\]: Replace Nearest-Neighbor Decimation with `AVAudioConverter`

* **Evidence:** `app/Speech.swift:137-149`

  ```swift
  let scale = format.sampleRate / 16000
  for index in 0..<max(0, size) {
      self.frames.append(channel[min(count - 1, Int(Double(index) * scale))])
  }
  ```
* **Proof of Defect:**
  1. **Aliasing (Nyquist-Shannon violation):** Apple Silicon mics capture at 48 kHz (`scale = 3.0`). Taking every 3rd sample without a low-pass filter (< 8 kHz) folds 8–24 kHz energy (fricatives, clicks, room noise) into 0–8 kHz speech, degrading Whisper accuracy.
  2. **Phase drift on 44.1 kHz devices:** `2048 / 2.75625 = 743.03846`; truncating to `743` and resetting index to `0` on the next buffer injects periodic discontinuities.
* **Fix:**
  * Initialize a persistent `AVAudioConverter(from: format, to: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!)` inside `Capture.resume()` and convert each incoming tap buffer via `converter.convert(to:error:withInputFrom:)`.
* **Verification Test:** Feed a synthetic 48 kHz 10 kHz sine wave into the resampler; assert >= 50 dB attenuation in the 16 kHz output. Feed a 44.1 kHz 1 kHz sine wave across 10 consecutive 2048-frame buffers; assert output frame count matches `floor(totalIn * 16000 / 44100)` within `±2` samples with no boundary click.

### P1-2 \[CRITICAL\]: Eliminate Audio-Thread Heap Allocation & Main-Thread Lock Contention

* **Evidence:** `app/Speech.swift:139-149, 164-173`
  * `input.installTap` acquires `self.lock` (`NSLock`) and calls `self.frames.append(...)` (heap reallocation on the real-time audio callback thread).
  * `Capture.data()` acquires the same `self.lock` on the **main thread** (`main.swift:904`) to copy up to 230 MB (at 60-min max).
* **Fix:**
  * Store captured audio in fixed-size pre-allocated chunks (e.g., 16,000-sample blocks) or an SPSC ring buffer, so the audio tap never reallocates a monolithic array and `Capture.data()` never blocks the audio thread during a multi-MB `memcpy` (snapshot chunk references under a microsecond lock, then copy/stream outside the lock).

### P1-3 \[CRITICAL\]: Fix Global Average Energy Silence Gate in `speech/worker.cpp`

* **Evidence:** `speech/worker.cpp:58-64`

  ```cpp
  double energy = 0;
  for (float sample : audio) energy += sample * sample;
  if (audio.empty() || energy / audio.size() < 0.000002) {
      const uint8_t no_speech = 0;
      result(&no_speech, tagged ? 1 : 0);
      continue;
  }
  ```
* **Proof by Arithmetic:** 50 seconds of silence + 1 second of quiet speech at RMS `0.008` (`-42 dBFS`):

  $$
  \frac{16{,}000 \times 0.008^2}{816{,}000} = 1.255 \times 10^{-6} < 2.0 \times 10^{-6}
  $$

  The worker falsely returns `"No speech detected"` and discards the entire dictation.
* **Fix:** Compute **peak windowed mean-square energy** over 250 ms (`4,000`-sample) windows (with a final partial window). Only treat the recording as silence if *every* window is below `0.000002`.
* **Verification Test:** Pipe 50s of zeros + 1s of `0.011` amplitude sine/speech into `ahampo-speech dictation`; assert it passes the silence gate and invokes Whisper.

### P1-4 \[HIGH\]: Handle `AVAudioEngineConfigurationChange` in `Capture` and `Track`

* **Evidence:** `app/Speech.swift:118-281` has zero observers for `.AVAudioEngineConfigurationChange`.
* **Proof of Defect:** Connecting/disconnecting AirPods or a USB audio device stops `AVAudioEngine` and invalidates its hardware graph, silently freezing active dictation or playback.
* **Fix:**
  * Observe `NSNotification.Name.AVAudioEngineConfigurationChange` on both `Capture.engine` and `Track.engine`.
  * In `Capture`: if actively recording (`tap == true`), remove tap, reset/recreate `AVAudioConverter` for the new hardware format, reinstall tap, and restart engine.
  * In `Track`: if `format != nil`, reconnect `node` to `mainMixerNode` and re-seek to `playedTo` (resuming if previously playing).

### P1-5 \[HIGH\]: Prevent `Track.seek()` Thrashing & Guard Sample-Rate Mismatch

* **Evidence:** `app/Speech.swift:205-225, 254-272`
  * `Track.seek()` stops playback and loops over **every remaining chunk** in `chunks`, allocating and scheduling all of them on every continuous slider drag event.
  * `Track.append()` only connects `node` when `self.format == nil` (`line 218`), crashing with an Obj-C exception if a later chunk has a different sample rate.
* **Fix:**
  1. In `Track.append()`, guard `self.format == nil || self.format?.sampleRate == Double(rate)`.
  2. In `Track`, schedule a bounded sliding window (e.g., next 3 chunks) and enqueue the next chunk inside the `.dataPlayedBack` callback, rather than scheduling hundreds of buffers upfront on every seek.

---

## Phase 2 — Security, Runtime Integrity & Hardened Runtime

### P2-1 \[CRITICAL\]: Verify Sherpa-ONNX Dylibs, Remove `DYLD_LIBRARY_PATH`, Decouple Whisper

* **Evidence:**
  * `scripts/build.sh:50-53`: `ahampo-speech` links `-lsherpa-onnx-c-api` at load time (`LC_LOAD_DYLIB`).
  * `scripts/package-dmg.sh:18`: strips `libsherpa-onnx-c-api.dylib` and `libonnxruntime.dylib` from the DMG.
  * `app/SpeechRuntime.swift:24-28`: `complete(_:)` only checks `isRegularFile == true` — it **never verifies SHA-256** of the executable dylibs in user-writable `~/Library/Application Support/Amapoani/Speech Runtime/` before loading them.
  * `app/Speech.swift:27-31`: injects `DYLD_LIBRARY_PATH`, which is stripped by macOS Hardened Runtime (breaking future notarization).
  * `app/main.swift:824` & `app/Speech.swift:24`: Whisper dictation is artificially blocked until Sherpa-ONNX (the TTS library) is downloaded.
* **Fix:**
  1. In `scripts/build.sh`, stop linking `-lsherpa-onnx-c-api` into `ahampo-speech` (keep `-lwhisper` since `libwhisper.dylib` is bundled in `Contents/Frameworks`).
  2. In `speech/worker.cpp`, inside `reading()` only, load `libsherpa-onnx-c-api.dylib` dynamically via `dlopen(sherpa_dylib_path, RTLD_NOW | RTLD_LOCAL)` and resolve the \~6 `SherpaOnnx*` C symbols via `dlsym()`. Pass the verified dylib directory/path as an argument to `reading()`.
  3. In `app/SpeechRuntime.swift`, pin the exact SHA-256 digests of `libsherpa-onnx-c-api.dylib` and `libonnxruntime.dylib` and verify them (using the metadata-keyed hash cache from P4-1) before launching the reading worker.
  4. Remove `DYLD_LIBRARY_PATH` injection from `app/Speech.swift:27-31`.
  5. In `app/main.swift:416, 824, 1070`, do **not** require `models.runtime.libraryDirectory != nil` for `.dictation` / `.multilingualDictation` (Whisper uses bundled `libwhisper.dylib`).
* **Verification Test:** Sign `Amapoani.app` with `codesign --force --options runtime --sign -` (Hardened Runtime, no dyld entitlements), remove Sherpa dylibs from `Contents/Frameworks`, and verify `ahampo-speech dictation` runs cleanly without Sherpa installed, and `ahampo-speech reading` rejects a tampered dylib.

### P2-2 \[HIGH\]: Fix `Worker.shutdown()` Thread-Safety Race & Uncancellable Startup

* **Evidence:** `app/Speech.swift:15-57`
  * `Worker.init` hashes 353 MB synchronously on `queue` before calling `proc.run()`.
  * `shutdown()` calls `proc.isRunning` and `proc.terminate()` on the **main thread** (`line 53`) while `queue` mutates `proc`.
  * If `shutdown()` is called during hashing, `init` has no cancellation flag and spawns the process anyway.
  * If `ahampo-speech` hangs in C++ inference, `queue` is blocked in `read()` (`line 109`), so `shutdown()`'s `queue.async` never runs.
* **Fix:**
  * Protect worker lifecycle with an `NSLock`-guarded state (`initializing`, `running(pid_t)`, `cancelled`).
  * In `init`, check `cancelled` before `proc.run()` and before `read()`.
  * In `shutdown()`, mark `cancelled`, close `input.fileHandleForWriting`, and if `running(pid)`, send `kill(pid, SIGTERM)` (and escalate to `SIGKILL` after 500 ms on a separate utility queue if still alive).

### P2-3 \[HIGH\]: Evict Unhealthy Workers from `App.workers`

* **Evidence:** `app/main.swift:442, 1040, 1108`
  * `App.worker(_:)` returns a cached `Worker` without checking whether it crashed or failed startup.
  * `preview()` (`line 1040`) swallows errors with `try? reply.get()` and `micCheck()` (`line 1108`) does not evict a failed worker.
* **Fix:** Add a thread-safe `var isHealthy: Bool` to `Worker` (`startupError == nil && !cancelled && (initializing || proc.isRunning)`). Check `active.isHealthy` in `App.worker(_:)` and evict the worker on any `Worker` error in `preview()` and `micCheck()`.

---

## Phase 3 — Lifecycle, Concurrency & Crash Fixes

### P3-1 \[CRITICAL\]: Fix Sleep/Wake Permanent Idle-Unload Leak

* **Evidence:** `app/main.swift:395-413`, `app/Session.swift:79`
  * `uptimeMS()` uses `ProcessInfo.processInfo.systemUptime`, which pauses during macOS sleep.
  * `scheduleIdle()` schedules a one-shot `Timer`. If the Mac sleeps and wakes, the timer fires early relative to `systemUptime`, `session.apply("tick", ...).offload` returns `false`, and because there is **no `else { scheduleIdle() }`**, idle unloading is permanently disabled (leaking \~500 MB RAM + draft/transcript data).
* **Fix:**
  1. Replace `systemUptime` in `uptimeMS()` with `clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000` (advances during sleep on macOS).
  2. In `scheduleIdle()`'s timer callback, add `else { scheduleIdle() }` when `offload == false` and the capsule is still hidden.
  3. Observe `NSWorkspace.didWakeNotification` to re-evaluate idle expiry on wake.
* **Verification Test:** Unit test with injected clock: fire idle timer 1s before deadline -> assert timer reschedules and unloads at deadline.

### P3-2 \[HIGH\]: Fix `DictationPreview` Permanent Freeze After Two Failed Windows

* **Evidence:** `app/DictationPreview.swift:28-44`
  * After 2 consecutive `receive(nil, for: 0..<192_000)` calls, `retried` is `true`, `lastRequested` stays `192_000`, and `start` stays `0`. Every future `request()` computes `end = min(available, 192_000) == 192_000`, failing `guard end > lastRequested` forever.
* **Fix:** In `receive(nil, ...)`, when `frames.count == Self.window && retried`, advance `start = frames.upperBound` and reset `retried = false`.
* **Verification Test:** Call `request(available: 192_000, pause: false)` + `receive(nil, ...)` twice, then `request(available: 240_000, pause: false)` -> assert returns `192_000..<240_000`.

### P3-3 \[HIGH\]: Fix Instant Launch Crash on Malformed `UserDefaults`

* **Evidence:**
  * `app/main.swift:204-207`, `core/src/lib.rs:81, 280`, `app/Session.swift:39`: negative `idleMinutes` sends negative `idle_ms` to Rust `u64`, returning `NULL` and triggering `preconditionFailure`.
  * `app/Settings.swift:467`: `control.selectItem(at: prefs.integer(forKey: key))` throws `NSRangeException` if the stored integer is `< 0` or `>= items.count`.
* **Fix:**
  1. Add a centralized clamped preference reader (e.g., `Preference.idleMinutes`, `Preference.readingMinutes`, `Preference.dictationMinutes`) clamping all values to valid positive ranges (`1...60` / `1...120`).
  2. In `Settings.swift:467`, clamp the index to `0..<items.count` before `selectItem(at:)`.
* **Verification Test:** Write `-1` to `idleMinutes` and `99` to `appearance` in a test `UserDefaults` suite; verify zero crashes.

### P3-4 \[HIGH\]: Fix `URLSession` Memory Leaks

* **Evidence:** `app/Models.swift:201` and `app/SpeechRuntime.swift:32` create ephemeral `URLSession(configuration: .ephemeral)` instances without ever calling `finishTasksAndInvalidate()`.
* **Fix:** Call `session.finishTasksAndInvalidate()` immediately after `task.resume()` (or reuse one shared ephemeral `URLSession`).

### P3-5 \[MEDIUM\]: Fix Minor Backend Edge-Case Bugs

* **Orphaned int8 Kokoro Pack (`app/Models.swift:193-195`):** When installing full-precision `.reading`, if `owns(.reading, at: root.appendingPathComponent(compactPack))` is true, delete the owned `compactPack` and its receipt to reclaim \~145 MB.
* **Detached Models Wiped on Search Path Add (`app/Settings.swift:704`):** Only remove entries from `detachedModels` that reside inside the newly chosen `url`, not all detached models globally.
* **macOS Service Race (`app/main.swift:594-609`):** In `readSelectedText`, also guard `deliveryRequest == nil` and reset `editingTranscript = false`.
* **Follow Along Trailing-Newline Highlight (`app/Reading.swift:99`):** Compute `NSRange` from the trimmed non-whitespace subrange of `part`, not raw `part`.
* **Typographic Closing Punctuation (`core/src/lib.rs:134`):** Add `”`, `’`, `»`, `…`, `—` to the no-trailing-space character check.

---

## Phase 4 — Performance & Memory Optimization

### P4-1 \[HIGH\]: Cache File SHA-256 Verification by `(path, dev, ino, size, mtime)` & Remove Main-Thread I/O

* **Evidence:**
  * `app/Speech.swift:20` hashes 544 MB on every worker spawn.
  * `app/Settings.swift:292-353, 500` re-hashes up to 734 MB on every `windowDidBecomeKey`.
  * `app/VoiceLibrary.swift:40-49` (`standalone(_:)`) scans `~/.cache/huggingface` and runs `Models.hash` **synchronously on the main thread** (`main.swift:426, 622, 675`).
* **Fix:**
  1. Add a thread-safe verification cache in `Models` keyed by `(canonicalPath, st_dev, st_ino, st_size, st_mtimespec)`. Return cached SHA-256 when file metadata is unchanged; always compute fresh hashes during `installArchive` / `unpack`.
  2. Move `VoiceLibrary.standalone(_:)` and `Models.candidates(for:)` off the main thread (or back them with an async-refreshed in-memory snapshot).

### P4-2 \[HIGH\]: Cut Dictation & Reading Peak Memory by 2–4x

* **Evidence:**
  * Dictation (`app/main.swift:904`, `app/Speech.swift:84-85`, `speech/worker.cpp:51`): copies the full Float32 buffer 4 times (`Capture.frames` -> `capture.data()` -> `Data([lang]) + audio` -> `worker.cpp std::vector<float>`), peaking at **\~920 MB** for a 60-min recording and blocking the main thread.
  * Reading (`app/Speech.swift:205-225`): stores Float32 PCM in RAM (\~173 MB / 30 min; **691 MB / 120 min**), 2x above the 82 MiB / 30 min budget in `docs/architecture.md:37`.
* **Fix:**
  1. In `Worker.transcribe`, write the 1-byte language header and audio buffer directly to the pipe in chunks without concatenating a new `Data` copy on the main thread.
  2. Store committed `Track` audio as Int16 PCM (halving RAM immediately) or spill chunks >10 min to a temporary `AVAudioFile`.

### P4-3 \[MEDIUM\]: Compress Bundled Voice Samples (`.wav` -> `.m4a`, Saves \~1.58 MB)

* **Evidence:** `app/Resources/VoiceSamples/*.wav` occupies **1,730,664 bytes (57.2% of the entire 3.03 MB repo)**. `app/main.swift:651` already decodes via `AVAudioFile(forReading:commonFormat: .pcmFormatFloat32, interleaved: false)`, which natively decodes AAC `.m4a` on macOS 14.
* **Fix:** Convert the 6 `.wav` files to 64 kbps mono 24 kHz `.m4a` (`afconvert -f m4af -d aac -b 64000 ...`), delete the `.wav` files, and update `"wav"` -> `"m4a"` in `app/main.swift:648`.

### P4-4 \[MEDIUM\]: Eliminate 2.5s Chromium Poll Hang & Redundant AX IPC

* **Evidence:** `app/Desktop.swift:189-207, 214-232, 393-439`
  * Lines 223–231: polls Chromium for 2.5s (`0.18s × 14`) on *every* `.unavailable` read, even when `AXEnhancedUserInterface` was already enabled for that PID.
  * Lines 189–207: `editAction` walks Apple, App, File, and Edit menus making 4 IPC calls per menu item.
  * Lines 393–439: `deliver()` calls `focusedDestination()` 3–4 times consecutively.
* **Fix:**
  1. Only run the 2.5s retry loop when `AXEnhancedUserInterface` was **newly** enabled for `app.processIdentifier`; for already-initialized PIDs, fail fast (<= 100 ms).
  2. In `editAction`, inspect the `"Edit"` menu first before falling back to other menus.
  3. Deduplicate consecutive `focusedDestination()` calls in `deliver()`.

---

## Phase 5 — Desktop Integration & System Adapter Fixes

### P5-1 \[HIGH\]: Synchronize `NSPasteboard.general` & Report Clipboard Failures Honestly

* **Evidence:** `app/main.swift:548-551, 1006-1007`, `app/SelectionCopy.swift:4, 66-81`
  * `App.copyCurrentText()` mutates `NSPasteboard.general` on the main thread without acquiring `SelectionCopy.clipboardLock`.
  * When `SelectionCopy.snapshot()` returns `nil` (clipboard >16 MB, file promise, or `org.nspasteboard.ConcealedType`), `Desktop.deliver()` returns `.unavailable`, causing `main.swift:1007` to display the false message `"Original field changed. You can insert into Draft."`.
* **Fix:**
  1. Route `copyCurrentText()` through a synchronized `SelectionCopy.write(_:to:)` helper using `clipboardLock`.
  2. Add `Delivery.clipboardProtected` and return it when `SelectionCopy.withTemporaryText` fails to snapshot, surfacing an accurate message.

### P5-2 \[MEDIUM\]: Broaden Chromium/Electron Detection & Generalize `MicrophoneKey`

* **Evidence:**
  * `app/Desktop.swift:238-246`: `chromiumApplications` omits Electron apps (VS Code, Slack, Discord, Notion, Obsidian, Cursor) and Vivaldi/Opera.
  * `app/MicrophoneKey.swift:14, 46-48, 55-56`: hardcodes `"Apple Internal Keyboard / Trackpad"` (fails on Magic Keyboards on Mac Studio/mini/Pro), rejects any Mac with an existing Caps Lock remap instead of merging Amapoani's pair, and synchronously runs `hidutil` up to 3x on main thread during quit.
* **Fix:**
  1. Detect Electron/CEF bundles dynamically (check for `Electron Framework.framework` / `Chromium Embedded Framework.framework` in `app.bundleURL`) in addition to the browser set.
  2. In `MicrophoneKey`, match Apple keyboards by `VendorID: 1452` (`PrimaryUsagePage: 1, PrimaryUsage: 6`), merge/remove only Amapoani's `(0xC000000CF -> 0x700000068)` entry in `UserKeyMapping`, and bound `releaseOnQuit()` with a short timeout.

---

## Phase 6 — Backend Architecture & Dead Code Deletion

### P6-1: Delete Dead Legacy Protocol Branches in `speech/worker.cpp`

* **Evidence:** `speech/worker.cpp:42-50, 62, 76, 151-170`
  * `ahampo-speech` is a private child binary built alongside `AHAMPO`. `Speech.swift` always sends the 1-byte language prefix for dictation and the 5-byte `[0, 255, voice, flags, speed]` header for reading.
* **Fix:** Remove the untagged dictation branch and the 3-byte v1 reading header branch.

### P6-2: Resolve the Rust `core/` Half-Measure (Decision Gate)

* **Evidence:** `core/src/lib.rs` (293 lines) + `serde`/`serde_json` + `app/Core.h` + `app/Session.swift` (\~400 lines + Cargo toolchain) only owns a small subset of session state, while `app/main.swift` owns `editingTranscript`, `deliveryRequest`, `checking`, `source`, `destination`, `reviewTarget`, etc., and every keystroke/caret move in `Capsule.swift:827-837` roundtrips the entire draft + snapshot through JSON + C-FFI (`~200 KB` churn per key repeat). Additionally, `queued_recoveries` and `external == false` in `core/src/lib.rs:37, 42, 216-225` are dead in the macOS app (`main.swift:875` hardcodes `external: true`; `main.swift:922` always clears recovery first).
* **Recommended Action (unless Rocky Linux/Windows work is starting immediately):**
  * Replace `core/`, `app/Core.h`, and `Session.swift`'s JSON FFI with a strongly typed Swift `InteractionStore` using Swift enums (`Phase`, `ReadingView`, `CapsuleAction`) instead of raw strings (`"playback_paused"`, `"finishing"`, etc.), eliminating the Cargo toolchain from `scripts/build.sh` and CI.
  * *(Alternative if cross-platform Rust is required now):* Move `ReadingFilter`, `DictationPreview`, and all remaining session state into Rust behind typed C structs/UniFFI instead of JSON-per-keystroke.

### P6-3: Decompose `app/main.swift` (1,130 Lines, 43 Mutable Properties)

* **Evidence:** `app/main.swift` combines `NSApplicationDelegate`, window placement, reading playback, dictation capture/preview, worker pooling, Services, and preferences.
* **Fix:** Extract dedicated backend coordinators without altering UI appearance:
  * `SpeechEnginePool` (owns `workers: [WorkerRole: Worker]`, liveness, shutdown, unload)
  * `ReadingCoordinator` (owns `Track`, `ReadingFilter`, `ReadingPhrase`, `pendingSeek`, progress timer)
  * `DictationCoordinator` (owns `Capture`, `DictationPreview`, `DictationLanguage`, mic check, `Desktop` delivery)
  * Keep `App` as a thin `NSApplicationDelegate` wiring these coordinators and `CapsuleView`/`Settings`.
* **Also:** Deduplicate `VoiceLibrary` (inject the single instance from `App` into `Settings` instead of constructing two in `main.swift:15` and `Settings.swift:62`) and wire `Settings` callbacks once on creation instead of on every `openSettings()` call (`main.swift:154-195`).