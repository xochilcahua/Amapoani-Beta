# Model Roster — Amapoani 2.0

This roster routes tickets across **OpenCode workers** (cost-optimized execution in isolated git worktrees via `scripts/oc-task`) and **Antigravity sub-agents** (`Gemini Neon` and `Gemini Helium`) according to ticket difficulty (Levels 1–5) and whether work blocks the critical path.

Run `scripts/oc-task models` (with `BypassSandbox: true` if Antigravity's sandbox blocks `~/.local/share/opencode`) at session start to confirm exact live model IDs and thinking variants.

## Active Tiers

| Tier | Runtime & Model | Cost / Plan | Use For | Operational Notes & Limits |
| --- | --- | --- | --- | --- |
| **Free, fast** | OpenCode: `opencode/deepseek-v4.1-flash-free@high` | Free daily quota | **Levels 1–2**: mechanical refactors, zero-comment sweeps, CI/build hygiene, standalone unit tests, Settings forms | When quota runs out, run `scripts/oc-task go <name>` to continue the *same* session on `opencode-go/deepseek-v4.1-flash@high` without losing context. |
| **Cheap default** | OpenCode Go: `opencode-go/deepseek-v4.1-flash@high` | Subscription | **Levels 2–4**: primary workhorse for Swift implementation, Audio DSP, `InteractionStore`, coordinators, AppKit UI views, test authoring | Best quality-per-token default. Always specify exact files, interfaces, and gate commands in the brief. |
| **Free, strong, slow** | NVIDIA free (`nvidia/*` — e.g. Kimi K, GLM) & OpenRouter free (`openrouter/*:free`) | Free | **Isolated Level 3–5** non-blocking tasks (e.g., independent test authoring, edge-case research, secondary cross-checks) | May time out under load; never place a critical-path blocking ticket here alone. Retry same session rather than switching models. Research live available free models via `scripts/oc-task models`. |
| **Fast Antigravity sub-agent** | Antigravity: **Gemini Helium (Medium / High)** | Antigravity | **Levels 2–3** native Antigravity tasks: codebase research, fast verification, UI/accessibility inspection, parallel sub-tasks that need Antigravity tools | Use `invoke_subagent` (`research` or `self`) when Antigravity-native tools or fast turnaround beat OpenCode worktree setup. |
| **Strong Antigravity orchestrator & auditor** | Antigravity: **Gemini Neon (Medium / High)** | Antigravity | **Orchestrator**, **Level 4–5** novel integration spikes (FluidAudio Core ML wiring, tricky macOS AX/Electron debugging), **batched blind audits**, and escalation takeover after 3 failed audits | Batch blind audits by wave/subsystem after all automated gates pass; never waste Neon tokens on mechanical edits or polling loops. |

## Who Gets the Work

1. **DeepSeek on OpenCode is the default** for every ticket: free first, then Go in the same session when the quota ends.
2. **Other free models on OpenCode or OpenRouter** take small side work such as research and second opinions. If one stalls, DeepSeek takes over.
3. **NVIDIA models, such as Kimi,** are slow, time out often and can take more than a day. Give them only hard, isolated, one-off work that nothing waits for: never a ticket, a test that a ticket needs, or a review before a merge.
4. **Helium, Neon, Sonnet and Opus** only lighten the harder work: a Level 4–5 interface or puzzle, a ticket that has failed twice, or a blind audit. They do not replace DeepSeek on routine tickets. Prefer Helium to Sonnet and Neon to Opus. Medium effort by default, never above high.

A fresh DeepSeek session reviews each finished ticket first, so that the wave audit by another model family only sees work that is already clean. The author's model family never gives the final audit.

## Difficulty Routing Summary

- **Level 1 (Mechanical):** `opencode/deepseek-v4.1-flash-free@high` (fallback: `opencode-go/deepseek-v4.1-flash@high`)
- **Level 2 (Standard, single subsystem):** `opencode/deepseek-v4.1-flash-free@high` → `opencode-go/deepseek-v4.1-flash@high` (or **Gemini Helium** for quick Antigravity-native checks)
- **Level 3 (Two subsystems or careful tests):** `opencode-go/deepseek-v4.1-flash@high` (separate test author on `opencode/deepseek-v4.1-flash-free@high`)
- **Level 4 (Cross-cutting, real-time audio / concurrency / AppKit UX):** Orchestrator (**Gemini Neon**) freezes interfaces first → `opencode-go/deepseek-v4.1-flash@high` implements in small commits → **Gemini Neon** runs batched blind audit
- **Level 5 (Novel SDK / Core ML / live AX spike):** **Gemini Neon (Medium)** to prove the spike and freeze interfaces, then hand off follow-on implementation to `opencode-go/deepseek-v4.1-flash@high`

## Privacy Policy

Approved external providers that may receive Amapoani source code inside worktrees:
- OpenCode (`opencode/*-free`)
- OpenCode Go (`opencode-go/deepseek-v4.1-flash`)
- OpenRouter (`openrouter/*:free`)
- NVIDIA (`nvidia/*`)
- Google Antigravity (**Gemini Neon**, **Gemini Helium**)

OpenCode and Antigravity follow the same command rules, kept in one shared file (T0-2).

**Never** place Hugging Face tokens, signing certificates, `.p12`/`.keychain` files, or personal data in any worktree.

## Empirical Performance Record

| Date | Model | Ticket & Level | Rounds to PASS | Notes |
| --- | --- | --- | --- | --- |
| 2026-12-23 | DeepSeek V4.1 Flash (free) | T0-1, Level 2 | 3 | Fast; the gaps were edge cases in the comment checker. Its report was accurate each time. |
| 2026-12-23 | Claude Sonnet, then DeepSeek (Go) | T0-2, Level 2 | 2 | DeepSeek made the review fixes in one round. |
| 2026-12-23 | DeepSeek (free and Go) as reviewer | T0-1, T0-2 | – | Found 6 real faults with working reproductions. |
| 2026-12-23 | Gemini Helium (Medium) as auditor | Wave 0 | – | Two more real faults in a few minutes. |
| 2026-12-23 | Kimi on NVIDIA | T0-2 review | – | Nothing after ten minutes; stopped. |
| 2026-12-23 | DeepSeek V4.1 Flash (Go) | T1-1, Level 3 | 5 | Good code, but each round of fixes brought one new edge case. The rule for text that arrives in parts was unclear in the brief. |
| 2026-12-23 | DeepSeek V4.1 Flash (Go) | T1-2, Level 4 | 3 | Found and fixed subtle clipboard faults once a reviewer gave a reproduction. |
| 2026-12-23 | DeepSeek V4.1 Flash (Go) | T1-3, Level 5 | 2 | Did a Level 5 ticket from working example code. |
| 2026-12-23 | Gemini Neon (Medium) as auditor | Wave 1 | – | Five findings in under nine minutes, four real, all between tickets, where earlier reviews did not look. |
| 2026-12-23 | DeepSeek V4.1 Flash (Go) | T2-1, Level 4 | 3 | Sound audio code; races between an old and a new recording needed a reviewer. |
| 2026-12-23 | DeepSeek V4.1 Flash (Go) | T2-3, Level 3 | 4 | Its tests served whatever the code asked for, so a wrong download list passed. Compare with the real outside source. |
| 2026-12-23 | DeepSeek V4.1 Flash (Go) | T2-4, Level 4 | 4 | Close to the prototype. Twice called pictures right that were not: look at them. |
| 2026-12-23 | DeepSeek V4.1 Flash (Go), finished by SubQ Savant 1.4 (free) | T2-2, Level 4 | 3 | The hardest ticket so far: pipes, crashes and waiting. SubQ took over mid-task with the same session and finished cleanly. |
| 2026-12-23 | SubQ Savant 1.4 (free) as reviewer | T2-4 | – | First use: careful, with measurements and reproductions. |
| 2026-12-23 | Gemini Helium (High) through `agy-task` | T3-3, Level 3 | 5 | Very fast (10 to 15 minutes a round) and follows orders exactly, also wrong ones. Its first version crashed at launch and a fix froze the main loop, with all tests passing: a launchable app needs a self-test that goes through the real start. Stops at the first refused command, so the brief must list the allowed ones. |
| 2026-12-23 | SubQ Savant 1.4 (free) as reviewer | T3-1, T3-2, T3-3, T2-6 | – | Found real faults in every ticket, each with a reproduction. |
| 2026-12-23 | SubQ Savant 1.4 (free) | T2-5 and T2-6, Level 3 | 4 | Careful and honest about what it did not check; found the cause of a slow start by measuring, not guessing. |
| 2026-12-23 | Gemini Neon (Medium) as auditor | Wave 2 | – | Five findings, all confirmed: three in the code between tickets, two in the pictures. |
| 2026-12-23 | Gemini Neon Medium | W4-3, W4-5 (first half) | – | Good at wiring and engine processes; needs merges done for it. Quota ran out mid-task; the saved work was usable. |
| 2026-12-23 | Gemini Helium High | W4-1, W4-2, W4-4 | – | Fast and careful with interface work; Undo needed a second round. |
| 2026-12-23 | SubQ Savant 1.4 (free) | W4-4, W4-5, W4-7 (code), all Wave 4 tests | – | Very good test writer and finisher. Failed W4-6 (Undo and text positions) twice. |
| 2026-12-23 | Claude Opus 5.6 | W4-6, W4-8; three audits | – | Solved W4-6 in one round; the audits found faults every test had missed. |
