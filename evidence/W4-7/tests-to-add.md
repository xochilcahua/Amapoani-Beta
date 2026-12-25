# W4-7 tests that need a new interface

Model: SubQ Savant 1.4 Free

These three faults cannot be tested against today's interfaces without changing them. Each entry names the seam, the test, and how it fails today.

## Fault 1: Command keys reach the app in front, Command-Q never quits Amapoani

Today the router already answers `.passCommandKeyToFront` for Command keys in the small Capsule (`CapsuleKeyboard.swift:94-96`), but `CapsuleWindowHost` installs its monitor only for `.keyDown` after the menu has had the event (`CapsuleWindowHost.swift:112`), and the quit item owns Command-Q (`AppDelegate.swift:199`).

Needed seam: a pure decision in `AmapoaniUI`, for example `CapsuleCommandKeyInterception.decide(keyCode:modifiers:panelIsKey:state:) -> CapsuleAction?`, used by the monitor before the menu.

Tests, in `tests/CapsuleLayoutTests/CommandBeforeMenuSecondAuditTests.swift`:
- Command-Q while the panel is key and the Capsule is small returns `.passCommandKeyToFront` with the original key code; it never returns `.quit` and the monitor never lets the event reach the menu.
- Command-Control-A is not intercepted, so the summon shortcut still works.
- While the text editor is first responder in the expanded box, Command-C, Command-V and Command-Z are not intercepted and the Edit menu keeps working; Command-Q follows the normal menu path.
- The Settings window is not affected.

Fails today: there is no interception seam, and the menu consumes Command-Q first.

## Fault 3: Retry resets the Dictation engine

`SpeechWorkerControlling` only has `unload(reading:dictation:)` (`ShellContracts.swift:89-91`). The pool already has `resetFailure(for:)` (`SpeechWorkerPool.swift:1091`), but nothing calls it.

Needed seam: add `resetFailure(for role: SpeechWorkerRole)` to `SpeechWorkerControlling` (or a new small protocol) and call it from the user Retry path in `AppShell` before `dictation.retry`, not from the automatic retry path.

Tests, in `tests/AppShellTests/RetryResetSecondAuditTests.swift` with a recording `FakeSpeechWorkers`:
- Pressing Retry on a failed kept recording records `resetFailure(.dictation)` exactly once, before the dictation retry starts.
- The first automatic retry (the reducer's own retry after one failure) records no reset.
- A Retry after three crashes in the window still reaches the transcriber once instead of failing at once. This needs a pool-backed fake or an integration test in `tests/SpeechWorkerTests`, because the scripted transcriber has no circuit.

Fails today: the protocol has no reset, so the test cannot compile until the seam exists.

## Fault 6: Original key code and layout survive

The letter table is `CommandKeyPasser.virtualKeyCode(for:)` (`CommandKeyPasser.swift:39-98`). `CapsuleKeyInput` carries only a lowercased `String`, and `CapsuleAction.passCommandKeyToFront` carries that string.

Needed seam: carry `keyCode: UInt16` (and the modifiers) from `CapsulePanel.keyInput` through `CapsuleKeyInput` and `CapsuleAction`, and change `CommandKeyPassing` to take the key code. A small injectable front-application/wait seam is also needed for the 0.3 s rule.

Tests, in `tests/CapsuleLayoutTests/CommandKeyCodeSecondAuditTests.swift`:
- Command-Delete (key code 51), Command-Plus (24 with shift), Command-Up (126) and Command-Left (123) each produce a pass action with that exact key code; none is dropped.
- On a German or French layout the physical key code is passed unchanged, not the character the layout produces.
- When Amapoani is active after editing in the big box, the previous app is activated first; the key is posted only after it is front, waiting at most 0.3 s; if it is not front in time the key is dropped.

Fails today: plus, Delete and Up map to `nil` in the letter table, layout letters map by character, and no wait exists.
