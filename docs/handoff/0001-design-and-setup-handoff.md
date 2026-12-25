# Handoff 0001 — Amapoani 2.0 Design, Consolidation & Ready-to-Build State

> **Partly out of date since 23 December 2026.** Model choices are in [ADR-0006](../adr/0006-parakeet-ultra-and-kokoro-v3.md) and the current tickets in [roadmap.md](../roadmap.md).

**Date:** 2026-12-23
**Status:** Design interview (`/grill-with-docs`) complete, repository consolidated and git-initialized, ADRs/glossary/roster/roadmap written. **Zero production code modified yet** — ready to start **Wave 0 (T0-1)**.

---

## 1. Directory Map

Everything is consolidated inside the single git repository at `/Users/owner/Amapoani_2_0/Amapoani-Beta-main`:

```text
/Users/owner/Amapoani_2_0/
├── README.md                                        # Pointer into Amapoani-Beta-main/
└── Amapoani-Beta-main/                              # Git repo (branch: main, local-only)
    ├── AGENTS.md                                    # Agent entry point, priorities & hard invariants
    ├── GLOSSARY.md                                  # Updated domain language (aligned to 2.0 design)
    ├── README.md                                    # Updated Amapoani 2.0 overview
    ├── docs/
    │   ├── adr/
    │   │   ├── 0001-pure-swift-macos-15-apple-silicon.md
    │   │   ├── 0002-native-coreml-voice-stack-and-reusable-speech-module.md
    │   │   ├── 0003-disposable-swift-speech-workers-and-idle-unload.md
    │   │   ├── 0004-minimalist-five-state-capsule-and-smart-delivery.md
    │   │   └── 0005-zero-code-comments-policy.md
    │   ├── agents/roster.md                         # OpenCode + Antigravity (Neon/Helium) routing
    │   ├── handoff/0001-design-and-setup-handoff.md # This file
    │   ├── orchestration/                           # Orchestrated delivery kit (SKILL.md + templates)
    │   ├── roadmap.md                               # Waves 0–5, 12 tickets, tests, proofs & routing
    │   └── specs/                                   # Consolidated source specs (verbatim)
    │       ├── GoogleIntegration.md
    │       ├── Minimalist-Desktop-Capsule-Prototype.html
    │       ├── backend-audit-and-agent-fix-specification.md
    │       ├── capsule-redesign-specification.md
    │       └── local-voice-stack-upgrade-guide-m4-pro-linux.md
    ├── scripts/
    │   ├── oc-task & oc-task.json                   # OpenCode worker launcher (Swift-ready allowlist)
    │   ├── jobs.py                                  # Detached command runner & zero-token waiter
    │   ├── remote-check.sh                          # Optional SSH checker
    │   ├── build.sh, package-dmg.sh, ...            # Baseline build scripts
    ├── app/, core/, speech/, tests/                 # Baseline Amapoani-Beta code (pristine in commit 1)
```

---

## 2. Settled Decisions Summary

All 13 design-tree questions were settled with the user across two `/grill-with-docs` rounds:

1. **Minimalist Capsule UI Redesign is IN SCOPE:** Rebuild [Minimalist-Desktop-Capsule-Prototype.html](../specs/Minimalist-Desktop-Capsule-Prototype.html) natively in lightweight **AppKit** (no HTML/CSS/WebView). Backend/core/voice/Google integration first, then UI in Wave 4.
2. **Clean Cutover (No Legacy Dual-Stack):** Remove Whisper (`whisper.cpp`), Kokoro (`sherpa-onnx`), and C++ `speech/worker.cpp`. Never delete user's existing Whisper/Kokoro files in `~/Library/Application Support/Local Speech Models` (OpenCode Desktop's local-voice plugin still shares them).
3. **Pure Swift + SwiftPM Targeting macOS 15+ Apple Silicon (ADR-0001):** Drop Rust `core/` + JSON-per-keystroke C-FFI; replace with strongly typed Swift `InteractionStore`. Linux is not a priority.
4. **100% Native Swift + Core ML Voice Stack in Reusable `AmapoaniSpeech` (ADR-0002):**
   - **TTS:** `gradium-ai/xn-ptts` (`PhononTTS`, Core ML on ANE) with `phonon-40m-multilingual` (~75 MB, EN/ES/DE/FR/PT) + Apple `NLLanguageRecognizer`. Gated CC BY-NC 4.0 weights are never bundled — downloaded via Keychain-stored HF token or imported from a local folder.
   - **STT:** `FluidInference/FluidAudio` (Apache 2.0, Core ML on ANE) with `parakeet-tdt-0.6b-v3-coreml` (~500 MB, 25 European languages incl. EN/ES/DE, 100x+ real-time). No second streaming model (`Nemotron 3.5`).
   - Packaging inside `AmapoaniSpeech` makes the backend directly reusable by **CUE** later.
5. **Disposable Swift Speech Workers & 5-Minute Idle Unload (ADR-0003):** Keep separate disposable child processes (`ahampo-speech`, rewritten in Swift) per role (Reading / Dictation). Keep both loaded while the Capsule is open; default to unloading **both** after **5 minutes** hidden (configurable in Settings, to be tuned empirically after M4 Pro cold-start benchmarks).
6. **Five-State Capsule & Smart Auto-Insert Semantics (ADR-0004):**
   - Review Transcript mode is removed.
   - Stopping Compact Dictation (`■`) with a verified external Destination auto-inserts into that field and returns to Idle; otherwise (no Destination, expanded/edited in State 3, or delivery failure) lands in State 5 (Expanded Drafting).
   - State 3 live dictation uses incremental Parakeet segments and locks inline user edits so subsequent speech only appends.
   - Follow Along renders 100% spoken / 40% unspoken word opacity; clicking text pauses and switches inline to editing; seeking uses the flush `2px`→`4px` bottom hairline. Editing while paused and pressing Play captures a fresh `ReadingSnapshot` from `00:00`; resuming without edits continues from the paused timestamp.
   - Voice, speed, language override (default Auto), and Settings live in both the Capsule right-click menu and the menu-bar icon menu.
7. **Zero Code Comments Policy (ADR-0005):** No `//`, `/* */`, `///`, or `#` comments in any source, test, or script file (preserve Swift `@` attributes, `#!` shebangs, and standalone `.md`/license files). Enforced by `scripts/check-no-comments.py`.
8. **Preserved App Identity:** Keep `CFBundleIdentifier` (`local.ahampo.capsule`), `CFBundleExecutable` (`AHAMPO`), and existing `UserDefaults` keys intact.
9. **Local Git Only:** Do not push to GitHub or publish releases without explicit human approval.

---

## 3. Environment & Tooling Notes (Already Verified)

- **Hardware / OS:** Apple M4 Pro, macOS 27.2.1 (`arm64`), `/Applications/Xcode.app` installed, Swift 6.4.2 + SwiftPM (`swift build`, `swift test`), `clang++`, `python3`, `uv`, `/opt/homebrew/bin/opencode`. (`cargo` is not installed, which is fine since Rust `core/` is being replaced.)
- **Antigravity Sandbox Note for OpenCode:** Running `opencode` inside Antigravity's default sandbox fails trying to create/access `/Users/owner/.local/share/opencode/log`. When invoking `scripts/oc-task` (or `opencode`) from Antigravity, run that single command with `BypassSandbox: true` (keeping all local `swift build`, `swift test`, and git commands sandboxed).
- **Model Routing:** Use [docs/agents/roster.md](../agents/roster.md):
  - Levels 1–2: `opencode/deepseek-v4.1-flash-free@high` (use `scripts/oc-task go <name>` to continue on `opencode-go/deepseek-v4.1-flash@high` if free quota runs out).
  - Levels 2–4: `opencode-go/deepseek-v4.1-flash@high` (and NVIDIA free Kimi K / GLM or OpenRouter free for non-blocking test authoring / secondary checks).
  - Level 5 / Orchestrator / Batched Blind Audits: Antigravity **Gemini Neon (High/Medium)**, with **Gemini Helium** for fast research/verification sub-tasks.

---

## 4. Immediate Next Steps for the Taking-Over Agent

1. Read `AGENTS.md`, `docs/orchestration/SKILL.md`, `docs/agents/roster.md`, and `docs/roadmap.md`.
2. Run `scripts/oc-task models` (outside sandbox) to verify live model IDs in OpenCode and update `docs/agents/roster.md` if any NVIDIA/OpenRouter free model IDs should be pinned.
3. Execute **Wave 0 (`T0-1`)**: create worktree `.worktrees/T0-1`, brief an OpenCode worker (`opencode/deepseek-v4.1-flash-free@high`) using `docs/orchestration/templates/brief.md`, wait with `scripts/oc-task wait-idle T0-1`, verify gate + evidence, run quick audit, and merge to `main`.
4. Launch **Wave 1 (`T1-1`, `T1-2`, `T1-3`) in parallel** (3 isolated worktrees), wait in a single combined wait, then run ONE batched blind audit on **Gemini Neon (High)** before merging Wave 1.
5. Proceed through Waves 2 → 5, updating `docs/agents/roster.md` and writing a new handoff between waves if context grows large.
6. **After Wave 5 completes:** Update the `shared_context` reminder (`amapoani-to-cue-speech-backend`) so the **CUE** agent knows `AmapoaniSpeech` is ready to share!
