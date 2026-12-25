# Zero Code Comments Policy

Code comments (`//`, `/* */`, `///`, and `#` comments in scripts) are prohibited across all source, test, and script files in this repository, enforced by an automated gate (`scripts/check-no-comments.py`).

## Context & Rationale
- The project owner wants code to be self-explanatory through clear naming, small focused types/functions, and domain vocabulary from `GLOSSARY.md`—with architectural "why" captured in `docs/adr/` rather than inline comments.

## Scope & Exclusions
- **Disallowed:** Single-line comments (`//`, `#`), block comments (`/* ... */`), and doc comments (`///`, `/** ... */`) in Swift, Python, shell, and any remaining C/C++/Rust source or test files.
- **Explicitly preserved (non-comment syntax):** Swift compiler attributes (`@MainActor`, `@objc`, `@available`, etc.), executable shebang lines (`#!/bin/bash`, `#!/usr/bin/env python3`), the `// swift-tools-version:` line that SwiftPM requires, Python docstrings, and standalone documentation/legal files (`*.md`, `LICENSE`, `NOTICE`, `licenses/*`).

## Consequences
- Every ticket gate runs `scripts/check-no-comments.py --changed main`, which fails on any disallowed comment in a changed file. The full-repository check fails until the old code is removed in Wave 5.
- Non-obvious architectural constraints must be recorded in `docs/adr/` instead of code comments.
