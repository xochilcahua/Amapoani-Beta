# Pure-Swift Architecture Targeting macOS 15+ Apple Silicon

We are removing the Rust `core/` crate (`core/src/lib.rs`, `app/Core.h`, JSON-over-C-FFI) and moving Amapoani to a pure-Swift, SwiftPM-built codebase targeting **macOS 15+ on Apple Silicon** with a strongly typed Swift `InteractionStore`.

## Context & Rationale
- Amapoani is a macOS-first Apple Silicon application; Linux is not a shipping priority.
- The existing Rust `core/` crate (293 lines) held only a fraction of session state while `app/main.swift` held the rest, and forced every keystroke/caret move to round-trip ~200 KB of draft + snapshot JSON across C-FFI (`serde_json` + `JSONDecoder`).
- Our speech runtime (FluidAudio, see [ADR-0006](0006-parakeet-ultra-and-kokoro-v3.md)) integrates directly via Swift Package Manager. FluidAudio itself supports macOS 14; macOS 15 is our own minimum.

## Considered Options
- **Expand Rust `core/` with typed C structs/UniFFI:** Rejected because it maintains a dual-language toolchain (`cargo` + `swiftc`) solely for a deprioritized Linux target, adding build complexity with zero speed or UX benefit on macOS.
- **Keep the existing Rust JSON FFI:** Rejected due to per-keystroke JSON serialization overhead, stringly-typed state names, and split state ownership.

## Consequences
- Zero Cargo dependency in local builds or CI; one unified SwiftPM workspace.
- Strong Swift types ([ADR-0007](0007-one-interaction-state-changed-only-by-events.md)) replace raw string actions and eliminate FFI marshaling bugs.
- Existing `CFBundleIdentifier` (`local.ahampo.capsule`), `CFBundleExecutable` (`AHAMPO`), and `UserDefaults` keys remain unchanged so macOS TCC permissions and user preferences survive upgrades.
