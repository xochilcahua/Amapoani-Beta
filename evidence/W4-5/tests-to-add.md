# W4-5 tests that need a new interface or a live check

## 5. Keyboard release after an insertion

`KeyboardReleaseAuditTests` only checks what a windowless test can check: releasing the
keyboard on a hidden panel keeps it hidden, keeps it out of the key state and leaves it
able to take focus again.

The fault itself cannot be shown without ordering a real panel on screen, which this
machine must not do. A live check has to prove that after an insertion the other app gets
the keyboard back, that the Capsule stays visible, and that there is no visible flicker.
The fix must not call `resignKey()` directly.

## 6. A microphone check leaves the engine loaded

There is no shared interface today that tells the shell a microphone check ended. The
check runs through `SettingsController` and `LiveMicrophoneCheckAdapter`, while the idle
clock lives in `AppShell.syncIdleTimer()` and only moves when an interaction event is
sent.

Proposed test once a callback exists: hide the Capsule, fire the idle timer so the
workers unload and the hidden clock clears, run a microphone check to completion, then
advance the clock by the idle interval. Expect the workers to unload again. A second
case keeps the Capsule visible during the check and expects no idle unload.

## 7. A hung engine waits for ever

The limits have to be injected through the pool's initializer. No name is invented here;
the implementer chooses it. Tests to add once it exists:

- Start with a fake worker that hangs at start and a short start limit. Expect the
  normal failure at the limit plus a small margin, the process dead and reaped, and the
  next request starting a new worker.
- Transcribe while the fake worker hangs, with a limit of 60 s plus twice the audio
  length and short audio. Expect the normal failure, the Dictation recording kept and
  Retry offered, and the next request starting a new worker.
- A first start slower than usual but below the limit succeeds.
- A long Reading, whose limit is 60 s plus twice its audio length, does not time out.
- One segment of a Reading that hangs is killed at 60 s, not at the whole Reading's
  limit.

## Notes

- Fault 1: the message "Finish your dictation first." lives in the app adapter, and there
  is no test target for the AHAMPO executable. `VoiceSampleAuditTests` checks the shared
  shell contract instead: a sample (`.cancelSpeechTask`) does not touch a Dictation and
  still stops a Reading.
- Fault 2: `EscapeAfterStopAuditTests` presses Escape through `CapsuleKeyRouter` and
  applies the returned action to the store, so it passes whether the fix is in the key
  route, the enabled controls or the reducer. The existing `TransitionTests` and
  `ReviewTests` cancel cases still describe the reducer's old cancel behaviour; they
  were not changed.
- Fault 3: the test covers the two hashing loops in `ModelHashCache`. The copy loop in
  `ModelLibrary.copyFile` needs a full library download fixture and is not covered.
- Fault 4: hide is ignored while a Dictation is active, so the kept-for-Retry guard
  asserts the state and buttons, not the message.

## Unsure

- Whether fault 1 is fixed in the app adapter or in the shell action.
- How the shell learns that a microphone check ended.
- Whether the pool limits are separate values or one configuration type.
