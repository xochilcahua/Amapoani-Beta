# Native Swift Core ML Voice Stack in a Reusable `AmapoaniSpeech` Module

> **Model choices superseded by [ADR-0006](0006-parakeet-ultra-and-kokoro-v3.md)** (23 December 2026): Parakeet Ultra and Kokoro v3 replace Parakeet TDT v3 and Phonon 40M. The gated-weights and Hugging Face token rules no longer apply. The rest stands.

We are doing a clean cutover from Whisper (`whisper.cpp`) and Kokoro (`sherpa-onnx`) to a 100% native Swift + Core ML (Apple Neural Engine) voice stack—**Gradium Phonon 40M** (`gradium-ai/xn-ptts` → `PhononTTS`, `phonon-40m-multilingual`) for TTS and **NVIDIA Parakeet TDT 0.6B v3** (`FluidInference/FluidAudio` → `parakeet-tdt-0.6b-v3-coreml`) for STT—packaged inside a standalone `AmapoaniSpeech` SwiftPM library module.

## Context & Rationale
- `phonon-40m-multilingual` (~75 MB, 24 kHz mono) covers English, Spanish, German, French, and Portuguese in a single Core ML checkpoint with sub-20 ms TTFA, paired with Apple's built-in `NLLanguageRecognizer` for zero-dependency language routing.
- `parakeet-tdt-0.6b-v3-coreml` (~500 MB, Apache 2.0 SDK) unifies English and 24 European languages (including Spanish and German) into one ANE-accelerated model running at 100x+ real-time on M4 Pro, removing the old dual-Whisper setup.
- Isolating the voice engines and model library in `AmapoaniSpeech` lets the separate **CUE** project adopt the exact same local dictation and read-aloud backend later.

## Considered Options
- **Dual-stack (keep Whisper + Kokoro alongside Phonon + Parakeet):** Rejected; forces maintaining C++ `speech/worker.cpp`, `whisper.cpp`, `sherpa-onnx`, and legacy dylib/protocol remediation with no user benefit.
- **Python / `mlx-audio` sidecar:** Rejected; adds Python interpreter cold-start latency, environment fragility, and GPU contention compared to native Core ML on the Apple Neural Engine.
- **Add a second streaming STT model (`Nemotron 3.5 ASR Streaming 0.6B`):** Rejected for now; Parakeet TDT v3's 100x+ real-time throughput supports incremental segment dictation without carrying an extra ~720 MB model.

## Consequences
- `speech/worker.cpp`, `whisper.cpp`, and `sherpa-onnx` are deleted from Amapoani's codebase and build scripts.
- **Licensing boundary:** Amapoani's source is Apache 2.0; `phonon-40m-multilingual` is CC BY-NC 4.0 and gated on Hugging Face. Weights are **never** bundled in the repository or DMG—Settings supports Keychain-stored Hugging Face token download and local-folder import.
- **Shared disk safety:** Existing user-owned Whisper/Kokoro files in `~/Library/Application Support/Local Speech Models` (currently reused by OpenCode Desktop's local-voice plugin) must never be deleted during migration.
- **Reuse by CUE:** `AmapoaniSpeech` depends on FluidAudio and nothing else in this repository. Its engines are given explicit model folders. They never search the home folder or download; missing files are an error that names them. Finding and downloading models is the Model library's job.
