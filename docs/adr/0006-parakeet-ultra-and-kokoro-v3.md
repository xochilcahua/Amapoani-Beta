# Parakeet Ultra for Dictation and Kokoro v3 for Reading, Both on FluidAudio

Supersedes the model choices in [ADR-0002](0002-native-coreml-voice-stack-and-reusable-speech-module.md). Its other decisions stand: a native Core ML stack, the reusable `AmapoaniSpeech` module, no Python sidecar, and no change to existing Whisper or Kokoro files on disk.

**Dictation** uses NVIDIA Parakeet Ultra. **Reading** uses Kokoro v3. Both run through FluidAudio, pinned to exactly 0.18.8. The measurements are in [speech-bakeoff-2026-12-23.md](../specs/speech-bakeoff-2026-12-23.md).

## Context & Rationale
- Parakeet Ultra beat Whisper Small in English, Spanish and German, about four times faster. Cohere Transcribe 2.0 Nano was not clearly more accurate, and was three times slower with a larger process footprint.
- In a blind test the owner scored Kokoro v3 the same as the current Kokoro. It starts speaking about 12 times sooner and reports word durations for Follow Along.
- One SDK for both engines means one dependency to pin and audit.

## Considered Options
- **Phonon 40M:** Dropped. Public blind rankings put its 31M sibling only slightly above Kokoro (1105 against 1060), its licence is non-commercial, and each user would need a Hugging Face token. It was not in our own listening test.
- **ZONOS3-Mini:** Scored best in Spanish in both rounds (Rodrigo 3.7 against 3.0 for the best Kokoro voice), level in English, and below the agreed 4. It misread a number and probably a word, and its Swift port requires macOS 26. It stays the first candidate for an optional Spanish voice.
- **Ming 3.0 0.5B:** Starts no sooner than the current Kokoro and scored lowest in English.
- **Cohere Transcribe 2.0 Nano:** Kept as the fallback for Dictation.

## Consequences
- Default voices for new users are Heart in English and Alex in Spanish. A voice the user already chose is never changed.
- Reading supports English and Spanish. German text gets a clear "not available yet" message and is never read by a voice for another language. Dictation supports German from the start.
- `SpeechSynthesizer` hides the engine, so another voice engine can be added without changing the coordinators.
- FluidAudio includes a prebuilt Rust text-normalisation library. That is acceptable: ADR-0001 removes our own Rust core and Cargo toolchain, not every compiled dependency.
- First-time preparation takes about a minute for Kokoro v3. The app does it during model setup, with visible progress, and again after a system update.
- No Hugging Face token, Keychain storage or gated download is needed.
- `THIRD_PARTY.md` must credit NVIDIA for Parakeet Ultra under CC BY 4.0.
