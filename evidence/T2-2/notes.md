# T2-2 evidence

Code commit for the clean gate, TSan run, measurements and fault run: `9edcfb42e5c537670f770c4e9d3e11e346e328bd`.

## Gate

`evidence/T2-2/run-gate.sh` ran on the clean code commit above: `swift package clean`, `swift build`, `swift test`, the `SpeechWorkerTests` filter, `python3 -m unittest discover -s tests/scripts`, and `python3 scripts/check-no-comments.py --changed main`. All passed with no warnings. The log is `evidence/T2-2/gate.txt`; load average at the start was `{ 12.11 9.92 7.42 }`. Final `SpeechWorkerTests`: 67 tests in 7 suites passed; real-engine tests skipped unless `AMAPOANI_SPEECH_MODELS` is set.

## Thread sanitizer

`evidence/T2-2/run-tsan.sh` ran `swift package clean` and `swift test --sanitize=thread --filter SpeechWorkerTests` on the same commit. All 67 tests in 7 suites passed with no ThreadSanitizer or compiler warnings. Log: `evidence/T2-2/tsan.txt`; load average `{ 9.41 9.74 7.51 }`.

Normal-run timing limits are unchanged at 500 ms. `WorkerFixture.timeoutScale` is 1 in a normal run and grows only when the TSan runtime is loaded; the timeout-scaling test asserts `timingLimit(0.5) == 0.5` in the normal run.

## Timing limits (release build, this M4 Pro)

`evidence/T2-2/run-measurements.sh` built `.build/release` and measured from it. Load average at the start was `{ 9.11 10.17 8.13 }`, at the worker run `{ 9.58 9.75 8.14 }`, and at the end `{ 9.45 9.47 8.24 }`.

| Limit | Measured | Runs | Result |
| --- | ---: | ---: | --- |
| Process boundary adds at most 30 ms to first sound | median overhead -3.5 ms (direct 98.4 ms, worker 94.9 ms) | 9 alternating | passed |
| Hung worker gone within 500 ms | stop median 114.8 ms, maximum 127.4 ms | 9 | passed |
| Stopping while waiting for a request within 500 ms | asserted `< 500 ms` by the test; passed | gate and TSan | passed |
| Cancelling during start-up prevents spawn | deterministic no-spawn test passed | gate and TSan | passed |

The escalation test (`hungWorkerStop`) uses a worker script that ignores stdin EOF and SIGTERM, so it exercises ask -> SIGTERM -> SIGKILL within 500 ms. Other workers also exit when stdin closes (EOF) or the parent dies, including while loading.

## Engine back-pressure (Kokoro and the fakes)

`KokoroSpeechSynthesizer` and `FakeSpeechSynthesizer` now hand chunks to a shared `SpeechWorkerSynthesisChannel` that holds at most 9 seconds of audio (or one chunk when a single phrase is longer) ahead of the consumer. The producer waits instead of running ahead, order is kept, and no chunk is dropped: the tests consume all 120 (fake) and 25 (real passage) chunks with contiguous start times. Cancelling while the producer waits ends it at once (cancel observed within 500 ms, at most one extra chunk produced).

First sound and total synthesis time are not worse. `evidence/T2-2/measure_synthesis.py` drives a release `ahampo-speech reading` over a 5-sentence passage and reports the median of 5 runs; `evidence/T2-2/synthesis.txt` holds one baseline run (before this change) and three after runs:

| Measure | Baseline | After (3 runs) |
| --- | ---: | --- |
| First sound median (ms) | 117.4 | 112.8, 114.3, 111.0 |
| Total synthesis median (ms) | 2804.7 | 2817.8, 2782.4, 2811.7 |

The after totals span the baseline (2782-2818 against 2804.7), so the difference is run-to-run noise; first sound is consistently a little earlier.

Worker memory with a held consumer for a 100,000-character text is bounded and no longer grows with the text: the worker RSS delta after the first chunk plus a 3 s hold was 10.1/10.7 MB (run 1), 10.6/10.8 MB (run 2) and 11.0/10.8 MB (run 3) for 400 and 4000 one-second chunks. Before the change the 400-chunk run grew 29.3 MB, and 4000 chunks would have buffered about 384 MB of samples.

## Memory before and after unload and reload time

Measured by `evidence/T2-2/measure_workers.py` against the release `ahampo-speech` binary and the explicit model folders under `work/bakeoff`. Memory is resident set size while ready; after unload is checked by process exit and `kill(pid, 0)`.

| Engine | Memory while ready (MB) | Memory after unload (MB) | First load (ms) | Reload median (ms), 5 warm runs | Exit status | PID alive after unload |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| reading | 697.2 | 0.0 | 1813.3 | 1138.4 | 0 | false |
| dictation | 42.6 | 0.0 | 233.3 | 90.0 | 0 | false |
| both | 739.8 | 0.0 | | | | |

Reload runs: reading `1087.2, 1138.4, 1145.8, 1165.7, 1097.3` ms; dictation `89.6, 90.0, 89.4, 91.6, 95.6` ms. Full output: `evidence/T2-2/measurements.txt`.

### Back-pressure and 60-minute dictation (pool level)

- Back-pressure bound: after consuming one chunk and stalling 800 ms on a 600-chunk stream, the client RSS grew 3.2 MB and the worker RSS grew 2.0 MB; all 600 chunks were then consumed with contiguous start times (no dropped audio). Log line: `MEASURE backpressure_client_delta_mb=3.2 backpressure_worker_delta_mb=2.0`.
- 60 minutes of fake dictation (57,600,000 samples, 16 kHz) is sent as a transcribe header, audio frames and an end frame, and completes end to end with `--expect-samples`; client RSS 268.4 MB, worker peak RSS 624.4 MB. Log line: `MEASURE sixty_minute_dictation_client_rss_mb=268.4 sixty_minute_dictation_worker_peak_rss_mb=624.4`.

## Rebuilding or re-signing and first-time preparation

This is **not tested** here, and nothing is claimed about it. The reviewer saw that the same model files at a new path need the long first load again (12.6 s against 1.4 s), so first-time preparation is tied to the model location: the models must be prepared at their final path. An app bundle rebuild/re-sign test belongs to T3-3/T5-2; first-time preparation belongs to T2-3.

## Idle unload and clock

`SystemMonotonicClock` reads `clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)` and is tested against the raw clock value. `InteractionStore` in `AmapoaniCore` decides when to unload; the pool is right not to decide. The old test that only exercised a local hidden-deadline closure was deleted. The pool exposes `unload(reading:dictation:)`, per-engine `status(for:)`, `failure(for:)` and `resetFailure(for:)`; wiring to `InteractionStore` is in T3.

`resetFailure(for:)` acts in every state, tested in each and twice at once: in `failed` it clears the circuit; in `unloaded` it is a no-op; in `ready` it keeps the running worker; in `loading` it stops a spawned worker or abandons a pre-flight start and returns the engine to `unloaded`, so the next `prepare()` succeeds instead of waiting for ever.

## Planted faults

`evidence/T2-2/plant-faults.py` planted 17 faults and ran a targeted test for each. All 17 failed; the table is `evidence/T2-2/faults.txt`:

1. Frame version check is skipped.
2. Truncated payload is accepted.
3. Cancelling during start-up still spawns the worker.
4. Crash circuit breaker never opens.
5. Crash window ignores the injected clock.
6. A failed worker is never retried.
7. Stopping waits past the 500 ms limit after SIGTERM.
8. Writing to a dead worker can raise SIGPIPE.
9. Worker output descriptor is never closed.
10. Synthesis stream buffers without a limit.
11. Loading worker ignores closed input and dead parent.
12. Dictation sends all audio in one oversized frame.
13. Blocking pipe writes run on cooperative tasks.
14. Normal-run timing limit is doubled.
15. Engine synthesizer buffers without a limit.
16. Reset during loading leaves the worker loading.
17. Circuit reset no longer clears the failure.

## Failure paths covered by `SpeechWorkerTests`

Framing: truncated header/payload, invalid version, unknown kind, reserved flags, oversized header/payload, malformed request/chunk/result/transcription/audio payloads, clean EOF, EPIPE write failure. Worker: both fake roles and both real roles, malformed request while serving, startup error/exit, unknown mode, missing folder, unexpected frame, shutdown frame, EOF exit, settle on truncated/oversized/random input, parent death while loading, closed input while loading/hung. Pool: unloaded/loading/ready/failed states, concurrent prepare (one spawn), two waiters with one cancelled, cancel pre-flight and after spawn, pre-flight failure retry, hung worker stop (ignoring EOF and SIGTERM), hung request stop, stop while transcription waits, only own processes stopped, crash replacement, three crashes in a minute, injected-clock crash window, circuit reset, reset in every state twice at once, startup failure and circuit open, missing executable, selective unload, repeated/concurrent unload, restart after unload, synthesize before prepare, failed half-way stream, request error once, invalid sample rate, cancelled transcription, late frames of cancelled request dropped, two concurrent synthesis and transcription requests, streaming arrival, 50 descriptor/zombie cycles, back-pressure bound/no-drop and cancel/stop while back-pressured, 60-minute multi-frame dictation, blocking I/O leaving cooperative threads free, engine back-pressure and cancellation while waiting. Real tests cover explicit model folders, reading words for `$2,450` and `12%`, dictation transcription, and release boundary timing.

No `@unchecked Sendable` or `nonisolated(unsafe)` is used. No code comments were added. The pool removes `DYLD_LIBRARY_PATH` from the worker environment; the release `ahampo-speech` links only system frameworks and Swift libraries (no sherpa/onnx dylib), and the real worker tests passed with that environment.

## Not verified here

- Hardware sleep/wake was not induced; sleep counting is proved by using `CLOCK_MONOTONIC_RAW` and the injected clock test.
- Real `InteractionStore` policy and app composition are T3 work.
- Rebuilding or re-signing an actual app bundle was not run; see T3-3/T5-2 and the model-path note above.
- macOS 15 was not run; this Mac runs macOS 27.
