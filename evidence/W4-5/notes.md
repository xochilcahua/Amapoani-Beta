# W4-5 evidence

Machine: macOS 15+, Apple Silicon. Preview bundle: `build/preview/Amapoani.app`
(`local.ahampo.preview`). Models: `work/bakeoff/home/.cache/fluidaudio/Models`
(Kokoro v3) and `work/bakeoff/models/parakeet-ultra` (Parakeet Ultra).

## Footprint (`phys_footprint`, MB)

Measured by the real-model self-test, baseline before the models are checked.

| Point | Main app | Reading worker | Dictation worker |
| --- | ---: | ---: | ---: |
| After launch | 11.5 | 0 | 0 |
| Both models ready | 49.8 | 350.5 | 47.4 |
| After unload | 49.7 | 0 | 0 |

Main app growth from launch: 38.3 MB with both models ready, 38.3 MB after
unload. The 5-minute soak reported `launchMainMB=11.4`,
`soakStartMainMB=49.5`, `peakMainMB=66.9`, `finalMainMB=66.9`,
`deltaFromLaunchMB=55.5`, `deltaDuringSoakMB=17.4`,
`peakReadingWorkerMB=396.7`, `peakDictationWorkerMB=47.2`. Both limits passed
(60 MB from launch, 50 MB during the soak). Logs: `self-test.log`,
`soak-5min.log`.

## The eight faults

| # | Fix | Test |
| --- | --- | --- |
| 1 | A voice sample is refused while any Dictation exists with "Finish your dictation first."; the sample only stops a Reading. | `VoiceSampleAuditTests`, `AppShellAuditFixTests` |
| 2 | Cancel is disabled and ignored while finishing or delivering; Escape while recording still discards; a failed recording still discards. | `EscapeAfterStopAuditTests`, `CoreAuditFixTests`, `ReviewTests` |
| 3 | `autoreleasepool` around every 1 MB read in `ModelHashCache`, the copy loop in `ModelLibrary` and the frame reader. | `MemoryFootprintAuditTests`, `ModelHashAuditFixTests` |
| 4 | Hiding clears the message; a kept-for-Retry failure keeps its state and buttons. | `MessageLifetimeAuditTests`, `CoreAuditFixTests`, `AppShellAuditFixTests` |
| 5 | `resignKey()` is gone; the panel is ordered out and front with no animation and without key focus. | `KeyboardReleaseAuditTests`, `CapsulePanelAuditFixTests` |
| 6 | The microphone-check adapter reports its end; a hidden Capsule restarts the idle clock. | `AppShellAuditFixTests` |
| 7 | Injected limits: 180 s start, 60 s + 2x audio for transcription, 60 s per Reading segment. A timeout kills and reaps the worker and the next request starts a new one. | `SpeechWorkerAuditFixTests`, `SpeechWorkerPoolTests` |
| 8 | Cancelling one caller leaves the shared start running; unload still stops it. | `StartupSharingAuditTests`, `SpeechWorkerPoolTests`, `WorkerModelPreparerTests` |

A delivery that hangs after Stop is now limited to 15 s (injected in
`DictationCoordinator`); the words land in the expanded draft instead of
leaving the user stuck. `DeliveryLimitAuditFixTests` proves it with a slow fake
deliverer.

## Only a live check can prove

- Fault 5: that the other app really gets the keyboard back after an insertion,
  that the Capsule stays visible, and that there is no visible flicker. A
  windowless test only proves the panel stays hidden, non-key and focusable.
- Fault 1: the exact message in the real Settings voice list; there is no test
  target for the `AHAMPO` executable.
- Fault 6: the real microphone check's completion callback in `Composition`.

## Unsure / not done

- The `shortcutTakesKeyboardWithin150msWhenCaptureHangsAndKeepsLateAnswer`
  timing test flakes under heavy machine load (174-189 ms). It passes alone and
  in most full runs; it is unrelated to these changes.
- No Kokoro or Parakeet model was changed or downloaded. The self-test copied
  them only into its temporary model root.
