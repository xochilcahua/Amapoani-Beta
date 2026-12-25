# Disposable Swift Speech Workers and 5-Minute Idle Unload

We retain the disposable child-process worker architecture (`ahampo-speech`, rewritten in Swift on top of `AmapoaniSpeech`) with one worker per capability (Reading / Dictation), keeping both models loaded while the Capsule is open and defaulting to unloading **both** workers after **5 minutes** with the Capsule hidden.

## Context & Rationale
- Running Core ML inference inside disposable child processes guarantees deterministic OS memory reclamation on exit and lets the UI kill a hung worker (`SIGTERM` → `SIGKILL`) without freezing the Capsule.
- Keeping both models loaded while the Capsule is visible maximizes responsiveness during active work, while unloading both after 5 minutes hidden prevents background RAM bloat.
- With the system cache warm, Parakeet Ultra reloads in about 0.2 s and Kokoro v3 in about 1.2 s on M4 Pro, so unloading both costs little. T2-2 confirms this with real workers.

## Considered Options
- **In-process Core ML inference:** Rejected; Core ML / ANE allocations are harder to reclaim deterministically in-process and cannot be force-killed if an inference call stalls.
- **Keep Kokoro v3 permanently resident by default:** Not planned, because its reload is short. Supported as a Settings option (`Keep Loaded`).

- **Keep the Draft when unloading:** Rejected by the owner on 23 December 2026. Notes in the Draft ([ADR-0004](0004-minimalist-five-state-capsule-and-smart-delivery.md)) are temporary, so they are cleared with the models, as in the old app.

## Consequences
- Idle expiry uses `CLOCK_MONOTONIC_RAW` plus `NSWorkspace.didWakeNotification` (fixing the sleep/wake leak from `systemUptime`).
- Unhealthy or crashed workers are evicted automatically from `SpeechEnginePool`.
- Because `ahampo-speech` is pure Swift linking only system frameworks and SwiftPM products, `DYLD_LIBRARY_PATH` is eliminated and Hardened Runtime signing works cleanly.
