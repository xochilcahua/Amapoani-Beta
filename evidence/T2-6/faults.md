# T2-6 planted faults

Each fault was applied to the committed code, the named test was run, and the
fault was reverted. Every test failed while the fault was present.

## Second round

| point | planted fault | tests that failed |
| --- | --- | --- |
| 1 | a compiled bundle in a search folder is copied into the model folder again | `ModelLibraryCompilationTests/refusesLocalCompiledBundle` and `systemUpdateDoesNotAdoptLocalBundle` |
| 2 | the recorded file identity is ignored (`quickVerified` returns false) | `ModelLibraryVerificationTests/repeatedPrepareIsFast` and `newLaunchUsesReceiptWithoutWorker` |

Observed failure summaries:

- Point 1: the refuse test found `models/Test.mlmodelc` in the model folder; the
  system-update test adopted the planted bundle and failed with
  `.preparationFailed("compiled bundle failed to load")` instead of recompiling.
- Point 2: the in-process test saw the hash-cache counters change; the new-launch
  test waited 5 s for a background hash that was never scheduled.

## First round (kept for history)

| point | planted fault | test that failed |
| --- | --- | --- |
| 1 | `setContinuation` drops an early result instead of resuming it | `ModelDownloadCancellationTests/earlyResultIsDelivered` and `earlySuccessIsDelivered` |
| 2 | an error frame from the worker is treated as ready | `WorkerModelPreparerTests/errorFrameEndsInError` |
| 3 | a compiled bundle is accepted without comparing its contents | `ModelLibraryCompilationTests/rejectsCompiledBundleWithDifferentWeights` |
| 4 | the worker receives the whole app environment | `SpeechWorkerEnvironmentTests/filtersToAllowlist` |
| 5 | `play()` before audio is not remembered | `AudioPlaybackTests/playBeforeAudio` |
| 6 | disk usage always reports zero | `ModelLibrarySettingsTests/diskUsagePerModel` |
