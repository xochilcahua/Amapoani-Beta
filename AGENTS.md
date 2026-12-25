# Amapoani 2.0 — Agent Instructions

Read [docs/orchestration/SKILL.md](docs/orchestration/SKILL.md) before planning or delegating work, and follow it.
Read [docs/roadmap.md](docs/roadmap.md) and the ADRs to orient. [docs/handoff/0001-design-and-setup-handoff.md](docs/handoff/0001-design-and-setup-handoff.md) is history; its model choices are out of date.

## What This Project Is

Amapoani 2.0 is a lightweight, keyboard-first, local read-aloud and dictation desktop capsule for **macOS 15+ Apple Silicon**, written in **pure Swift (AppKit + SwiftPM + Core ML)** with:
- **TTS:** Kokoro v3 (`kokoro-82m-coreml`, `ANE-v3`) in English and Spanish, with `NLLanguageRecognizer`
- **STT:** NVIDIA Parakeet Ultra (`parakeet-ultra-coreml`)
- **Speech SDK:** FluidAudio, pinned to exactly 0.18.8 ([ADR-0006](docs/adr/0006-parakeet-ultra-and-kokoro-v3.md))
- **UI:** Five-state minimalist native AppKit capsule matching [docs/specs/Minimalist-Desktop-Capsule-Prototype.html](docs/specs/Minimalist-Desktop-Capsule-Prototype.html) (no HTML/CSS/WebView)
- **Reusable Speech Module:** `AmapoaniSpeech` SwiftPM library (designed to be shared later with the separate **CUE** project)

## Ordered Priorities (Judge All Trade-Offs & Audits in This Order)

1. **Correctness & desktop safety** — zero crashes, no clipboard/focus corruption, reliable selection capture & delivery in Google Antigravity, `gemini.google.com`, Chromium/Electron, Gecko, and native macOS apps.
2. **Voice quality & responsiveness** — low-latency, faithful speech in and out, clean real-time audio resampling, smooth scrubbing and live editable dictation.
3. **Architecture & resource efficiency** — clean Swift modules, disposable child speech workers, deterministic 5-minute idle unload, zero code comments.
4. **Token cost** — route mechanical/standard work to free/cheap OpenCode models per [docs/agents/roster.md](docs/agents/roster.md); reserve strong models for orchestration, Level 5 work, and batched blind audits.

## Non-Negotiable Invariants

1. **Zero code comments:** No `//`, `/* */`, `///`, or `#` comments in any source, test, or script file (preserve Swift `@` attributes, `#!` shebangs, and standalone `.md`/license files). Enforced by `scripts/check-no-comments.py` (added in T0-1).
2. **Preserve macOS TCC & preferences:** Never rename `CFBundleIdentifier` (`local.ahampo.capsule`), `CFBundleExecutable` (`AHAMPO`), or existing `UserDefaults` keys.
3. **Never touch user's existing Whisper/Kokoro files on disk:** OpenCode Desktop's local-voice plugin still shares files in `~/Library/Application Support/Local Speech Models`.
4. **Licensing boundary:** Source code is Apache 2.0. Never commit or bundle model weights into git or the DMG; the app downloads them at pinned revisions. Parakeet Ultra (CC BY 4.0) must be credited in `THIRD_PARTY.md`.
5. **Local git only:** Do not push to GitHub or publish releases without explicit human approval.
6. **Domain vocabulary:** Follow [GLOSSARY.md](GLOSSARY.md) and the ADRs in [docs/adr/](docs/adr/).

## Repository Layout

- `app/` — macOS AppKit app sources (being refactored into SwiftPM targets + `AmapoaniSpeech`)
- `docs/adr/` — Architecture Decision Records (`0001`–`0008`)
- `docs/agents/roster.md` — OpenCode & Antigravity model routing roster
- `docs/handoff/` — Session handoff documents
- `docs/orchestration/` — Orchestrated delivery workflow (`SKILL.md`, templates)
- `docs/roadmap.md` — Wave-by-wave ticket breakdown with tests, proofs, and routing
- `docs/specs/` — Source specifications & HTML capsule prototype reference
- `scripts/` — Build, packaging, gate scripts, `oc-task`, `jobs.py`, `remote-check.sh`
- `tests/` — Regression, acceptance, and journey tests
- `evidence/<ticket>/` — Committed proof artifacts (logs, tables, measurements, screenshots)
- `core/`, `speech/` — Legacy Rust/C++ directories scheduled for clean removal in Wave 5 (T5-1)

## Build, Test & Gate Commands

- **Current baseline build:** `./scripts/build.sh` (transitions to SwiftPM in Wave 0/1)
- **SwiftPM build & test (post T0-1):** `swift build && swift test`
- **Zero-comments gate (post T0-1):** `python3 scripts/check-no-comments.py`
- **OpenCode workers:** `scripts/oc-task models`, `scripts/oc-task start <name> <model>@<level> <worktree> <brief.md>`, `scripts/oc-task wait-idle <names...>`
- **Long commands (>2 min):** `python3 scripts/jobs.py run <label> -- "<command>"`
