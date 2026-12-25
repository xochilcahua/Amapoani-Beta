# Local Voice Stack Upgrade Guide (macOS M4 Pro & Linux)

This document outlines the recommended architecture, models, and migration steps to upgrade a lightweight background voice application from **Kokoro (TTS)** and **Whisper (STT)** to a faster, more organic-sounding stack optimized for **Apple Silicon (M4 Pro)** while keeping **Linux** compatibility.

---

## 1. Quick Correction & Licensing Check

Before implementing, keep two important details in mind:

1. **Model Name Check:** The high-quality Gradium model you want is **Phonon 40M** (\~75 MB), *not* the newer ultra-tiny **Phonon 4.5M** (11.5 MB). Likewise, **Parakeet TDT 0.6B v3** is your **STT** (dictation) engine, while **Phonon 40M** is your **TTS** (speech output) engine.
2. **GPL-3.0 Repo vs. Model Weights:**
   * **Phonon 40M** is licensed under **CC BY-NC 4.0** (non-commercial) and is gated on Hugging Face. This is fine for personal use and your public GitHub repository—**just do not bundle the model weights directly inside your GPL-3.0 repo.** Instead, have your app prompt the user to download the weights locally on first run (with their own Hugging Face token if required).
   * If you ever want a 100% permissive alternative, **Phonon 31M** is **Apache 2.0** (unrestricted, English-only, \~64 MB).

---

## 2. Target Architecture Overview

| Component | Old Stack | New Recommended Stack | Runtime / Acceleration | Footprint & Latency (M4 Pro) |
| :--- | :--- | :--- | :--- | :--- |
| **TTS (Reading)** | Kokoro | **Gradium Phonon 40M** (`phonon-40m-multilingual` or single-language checkpoints) | **`xn-ptts` v0.9+** (Rust core + Swift Package / Core ML) | \~75 MB on disk; **< 20 ms TTFA** (Core ML) |
| **STT (Dictation)** | Whisper (EN + Multilingual) | **NVIDIA Parakeet TDT 0.6B v3** | **`mlx-audio`** (Metal) or **Core ML** | \~600–700 MB quantized; single model handles EN + ES + DE |
| **Live STT (Optional)** | N/A | **Nemotron 3.5 ASR Streaming 0.6B** | **`mlx-audio`** (8-bit MLX) | \~720 MB; \~80–100 ms streaming latency |

> **Optional "Ultra-Natural" TTS Upgrade:** If you later decide you want even more emotional prosody and don't mind a 10× larger model (\~600M parameters) with slightly slower cold starts after offloading, **Qwen3-TTS 0.6B** (Apache 2.0) is the best heavyweight alternative.

---

## 3. Text-to-Speech (TTS): Migrating to Phonon 40M + `xn-ptts`

### Why `xn-ptts` v0.9+

Gradium's **`xn-ptts` (v0.9.0 / v0.9.1+)** runtime is built specifically for low-overhead background apps:

* **macOS (M4 Pro):** Uses **native Core ML acceleration** with a zero-copy driver and split-attention flow LM, packaged cleanly via **Swift Package Manager (SPM)** or a Rust library. This keeps CPU usage and battery drain minimal and achieves near-instant cold starts when reloading from the M4 Pro SSD after idling.
* **Linux Compatibility:** Falls back seamlessly to optimized **CPU** execution (or Vulkan where configured) using the exact same Rust core and model weights.
* **Multi-Language Routing:** Supports routing multiple languages inside a single server/instance without spawning separate Python environments.

### Handling English, Spanish, and Future German

You have two ways to configure Phonon 40M:

* **Option A (Simplest — Recommended for Starting Out):** Use **`phonon-40m-multilingual`**. It covers 5 languages (including **English, Spanish, and German**) in a single \~75 MB checkpoint. You only have to load and offload **one** model in RAM.
* **Option B (Slightly Higher Per-Language Quality):** Load the dedicated single-language checkpoints (`phonon-40m-en`, `phonon-40m-es`, and later `phonon-40m-de`) and let `xn-ptts` route text to the active checkpoint based on detected language.

### Adding Automatic Language Detection for TTS

Unlike Whisper (which listens to audio), TTS needs a lightweight pre-processor to know which language/voice to use before sending text to Phonon:

1. Run a tiny, sub-millisecond language detector on the input text right before synthesis:
   * **Rust:** `whatlang` or `lingua`
   * **Swift / macOS:** Apple's built-in `NLLanguageRecognizer` (`NaturalLanguage` framework — zero external dependencies, instant)
   * **Python:** `fast-langdetect` or `lingua-py`
2. Pass the detected ISO code (`en`, `es`, or `de`) to the `xn-ptts` router/voice selector.

---

## 4. Speech-to-Text (STT): Migrating to Parakeet TDT 0.6B v3

### Why You Can Drop Your Dual-Model Setup

Currently, your app switches between an English-only Whisper model and a multilingual Whisper model. **NVIDIA Parakeet TDT 0.6B v3** eliminates the need to juggle two STT models:

* It natively supports **English + 25 European languages**—including **Spanish and German**—inside a **single unified checkpoint**.
* It automatically handles language identification for English, Spanish, and German on the fly with no model swapping required.
* It is faster and cleaner for short-form dictation than Whisper, and produces native word-level timestamps.

### Choosing Your Runtime

* **Tap-to-Dictate / Hotkey (Recommended):** Run **Parakeet TDT 0.6B v3** via **MLX** (Metal) or **Core ML** on macOS M4 Pro, and via `sherpa-onnx` / ONNX Runtime on Linux.
* **Live As-You-Speak Dictation (Optional):** If you ever switch from push-to-talk to live streaming captions, swap in **`nemotron-3.5-asr-streaming-0.6b`** (8-bit via `mlx-audio`), which natively streams across 35–40 locales (EN, ES, DE included) at \~80–100 ms latency.

---

## 5. Background App Lifecycle & Cold-Start Optimization

Because your app offloads models after a few minutes of inactivity, optimize the reload path:

1. **Avoid Python Sidecars if Possible:** Replacing a Python/PyTorch stack with **Rust (`xn-ptts`) / Swift (Core ML / SPM)** cuts cold-start overhead by removing Python interpreter startup and heavy imports.
2. **Memory-Mapped (`mmap`) / Zero-Copy Loading:** Ensure both Core ML (`.mlmodelc` compiled cache) and ONNX/MLX weights are pre-compiled on first launch so subsequent wakes from disk take milliseconds rather than seconds.
3. **Keep Only What You Need Offloaded:** Because `phonon-40m-multilingual` is only **\~75 MB**, you can even consider keeping TTS resident in RAM while only offloading the larger \~600 MB STT model after idle timeouts.

---

## 6. Recommended Migration Checklist

* \[ \] **Repo & Licensing:** Confirm your GitHub repo only contains download scripts/links for Phonon 40M weights (do not commit CC BY-NC 4.0 weights into a GPL-3.0 repo).
* \[ \] **TTS Swap:** Replace Kokoro with **`xn-ptts` v0.9+** (Rust core + Swift Core ML on macOS, CPU on Linux) using **`phonon-40m-multilingual`**.
* \[ \] **TTS Language Routing:** Add Apple's `NLLanguageRecognizer` (macOS) or `whatlang` (Rust/cross-platform) to detect `en`/`es` (and `de` later) automatically before synthesis.
* \[ \] **STT Swap:** Replace the dual English/Multilingual Whisper setup with a single **Parakeet TDT 0.6B v3** model (via MLX/Core ML on M4 Pro, ONNX/`sherpa-onnx` on Linux).
* \[ \] **Idle Timeout Tuning:** Keep the **75 MB** Phonon model warm if desired, and offload **Parakeet (600+ MB)** after your idle timer expires.