# Main-Thread Wait Audit (T3-3)

Scanned `Sources/AHAMPO/`, `Sources/AmapoaniFeatures/Shell/`, and `Sources/AmapoaniDesktop/MicrophoneKey.swift` for `Thread.sleep`, `DispatchSemaphore`, `.wait(`, `CFMessagePortSendRequest`, `.sync`, `runUntil`, `sleep(`, and `usleep(`.

| Location | Mechanism | When it runs | Longest time |
| --- | --- | --- | --- |
| `SystemAdapters.swift:231` (`sendReopenToRemote`) | `CFMessagePortSendRequest` (`sendTimeout: 0.25, rcvTimeout: 0`) | Before `app.run()`, during `LaunchHandoff.claim()` | 250 ms × 3 = **750 ms** |
| `SystemAdapters.swift:235` (`sleep(forMilliseconds:)`) | `Thread.sleep(forTimeInterval: 0.05)` | Before `app.run()`, between `LaunchHandoff.claim()` retries | 50 ms × 2 = **100 ms** |
| `MicrophoneKey.swift:215` (`releaseOnQuit`) | `DispatchGroup.wait(timeout:)` (shared deadline) | Only on quit (`prepareForQuit` / `applicationWillTerminate`) | **500 ms** total |
| `SelfTest.swift:127` (`SelfTestAppDelegate` watchdog) | `Thread.sleep(forTimeInterval: 0.05)` | Background thread only (never main thread) | 15 s deadline |
| `SelfTest.swift:371,414` (`SelfTestRunner`) | `Task.sleep` (non-blocking async) | `--self-test` worker timeout and shutdown bound | 5 s / 1.5 s async |

No semaphore, blocking `Task` wait, or `Thread.sleep` runs on the main actor after launch during normal use.
