# Speech Engine Bake-Off, 23 December 2026

Machine: MacBook with M4 Pro, 24 GB, macOS 27.2.1. One engine at a time, normal desktop load (load average 4–5). Scripts and clips are in the git-ignored `work/bakeoff/`; T1-3 turns the useful parts into committed benchmarks.

## Dictation

About 90 FLEURS test clips per language (89 German), `google/fleurs` at `70bb2e84`. Word error rate with a 95 % bootstrap range.

| | Whisper Small q5_1, volume gate bypassed | Cohere Transcribe 2.0 Nano | Parakeet Ultra |
| --- | --- | --- | --- |
| English | 9.59 (6.6–13.3) | 7.43 (4.7–11.0) | 8.02 (5.1–11.6) |
| Spanish | 6.11 (4.5–8.1) | 3.12 (1.9–4.6) | 3.24 (2.0–5.0) |
| German | 10.93 (9.0–13.4) | 4.23 (2.9–6.0) | 4.60 (3.3–6.5) |
| Median time per clip | 203–248 ms | 150–199 ms | 47–58 ms |
| 95th percentile | 266–359 ms | 201–307 ms | 94–120 ms |
| Load, system cache warm | 0.2–0.3 s | 0.2–0.4 s | 0.2 s |
| Process memory | 430 MB resident | 611 MB footprint | 79 MB footprint |

- Clip-by-clip, both new engines beat Whisper in all three languages; every 95 % range excludes zero.
- Cohere minus Parakeet is not distinguishable in Spanish or German and borderline in English (0.6 points, range 0.0–1.3).
- Both returned nothing for digital silence and for white noise at −60, −45 and −30 dBFS. Real room noise was not tested.
- English joined to Spanish in one recording (12 clips): Cohere 8.3 % and Parakeet 8.0 %.
- Both can guess wrongly on clips cut to 1–2 seconds.
- Memory figures use different measures, and may omit Neural Engine memory.

**Bug in the current app:** `speech/worker.cpp` returns "no speech" when mean energy is below 0.000002. That discarded 54 of 90 English clips (median level −60 dBFS). All 90 are transcribed when the gate is bypassed.

## Reading

Time to first sound, median of repeated runs, across English and Spanish passages of 7–12 seconds.

| | First sound | Speed against real time | Load, system cache warm |
| --- | --- | --- | --- |
| Kokoro v1.0 on sherpa-onnx (current) | 851–3250 ms | 3.4× | 0.8 s |
| Kokoro v3 on FluidAudio | 52–265 ms | 47× | 1.2 s |
| ZONOS3-Mini on MLX | 84–101 ms | 5.1× | 0.7 s |
| Ming 3.0 0.5B on MLX | 963–2234 ms | 3.9× | 1.9 s |

The highest figures belong to passages that are one long sentence.

Blind scores by the product owner, 1–5, one female voice per engine and language, four sentences each in English and Spanish and one in German:

| | English | Spanish | German |
| --- | --- | --- | --- |
| Kokoro v1.0 | 3.0 | 1.8 | – |
| Kokoro v3 | 3.0 | 1.8 | – |
| ZONOS3-Mini | 3.5 | 2.3 | 1.0 |
| Ming 3.0 0.5B | 2.0 | 2.0 | 3.0 |

ZONOS3-Mini misread "2450" in Spanish. Its Swift port requires macOS 26.

Second blind round, new sentences, three in Spanish and two in English:

| Spanish | Score | English | Score |
| --- | --- | --- | --- |
| ZONOS3 Rodrigo | 3.7 | Kokoro v3 Bella | 3.0 |
| ZONOS3 Ximena | 3.3 | ZONOS3 Savannah | 3.0 |
| Kokoro v3 Alex | 3.0 | ZONOS3 Imogen | 2.5 |
| Kokoro v3 Dora | 2.0 | ZONOS3 Rupert | 2.5 |
| Kokoro v3 Santa | 2.0 | Kokoro v3 Michael, Emma | 2.0 |
| | | ZONOS3 Wyatt | 1.0 |

No voice reached the agreed 4. In one Rodrigo clip, two transcription engines both heard "leite" for "late". These are small samples from one listener.

## First-time preparation

macOS compiles the Core ML models for the Neural Engine once per app and system version. Measured with an empty cache and files already on disk: **57 s for Kokoro v3** (Spanish then adds 1.3 s) and **9 s for Parakeet Ultra**.

## Pinned sources

| Item | Version | Licence | Size |
| --- | --- | --- | --- |
| FluidAudio | 0.18.8, `7e73ea3099706a21cf06e478c4440d1e9cdd0830` | Apache 2.0 | – |
| `FluidInference/parakeet-ultra-coreml` | `95eaa59a39d4394f047a4dc5cce480388a60d1b6` | CC BY 4.0, attribution required | about 0.6 GB |
| `FluidInference/kokoro-82m-coreml`, `ANE-v3` English set | `8707eee7982d47e7d8010b20af482dff78ef3ca4` | Apache 2.0 | about 1.3 GB |

Neither model is gated, so no Hugging Face token is needed.
