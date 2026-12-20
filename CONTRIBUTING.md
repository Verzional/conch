# Contributing to Conch

Thank you for contributing to Conch! Conch is a minimalistic, native macOS 15+ developer terminal built with Swift 6, SwiftUI, AppKit, and `libghostty-spm`.

## Prerequisites

- **macOS:** macOS 15 (Sequoia) or later
- **Xcode:** Xcode 27+ (with filesystem-synchronized project groups)
- **Git:** Standard macOS Git (`xcode-select --install`)

## Setup & Workflow

1. **Clone the repository:**
   ```sh
   git clone https://github.com/Verzional/conch.git
   cd conch
   ```

2. **Install Git hooks (once per clone):**
   ```sh
   ./scripts/install-hooks.sh
   ```
   Conch uses **Conventional Commits** (`feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `style`, `chore`) with an optional lowercase scope (e.g., `feat(splits):`, `fix(git):`, `docs(readme):`). Commit subjects must describe domain concepts and **never include raw filenames or paths**. Do not bypass hooks with `--no-verify`.

3. **Build and run tests:**
   - **Fast unit test suite** (required after behavioral code, type, test, or build config changes):
     ```sh
     ./scripts/verify.sh
     ```
   - **Full verification** (Release build + `ConchTests` + `ConchUITests`; required for entitlement, target, dependency, window-chrome/responder, or pre-release changes):
     ```sh
     ./scripts/verify.sh --full
     ```
   Keep builds clean with zero Swift 6 compiler or concurrency warnings. Formatting is enforced via the root `.swift-format` config (`swift format lint --strict` runs automatically inside `./scripts/verify.sh` when available). Docs-only changes (`*.md`, issue/PR templates) do not require running `xcodebuild`.

## Architecture Overview

Conch follows a **Vertical Slice Architecture (VSA)** with a single `@Observable` Model-View state tree (no per-view ViewModels):

- `Conch/App/` composes windows, root layout, and app-wide coordination (`AppWindowCoordinator`, `AppState`).
- `Conch/Core/` holds shared domain models (`Workspace`, `TerminalTab`, `TerminalPane`, `SupportedShell`, `ConchConfig`) and off-`@MainActor` `SQLiteSessionStore`.
- `Conch/Features/` contains isolated vertical slices (`Terminal/`, `Workspaces/`, `Tabs/`, `Settings/`, `Autocomplete/`). Only `Features/Terminal/` (plus `Core/TerminalPane` for state ownership) imports `GhosttyTerminal`, and only `TerminalLeafView` uses `@ObservedObject`.
- `Conch/Components/` and `Conch/Utilities/` hold shared primitives and cross-cutting helpers with zero imports from `App/` or `Features/`.

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for full invariants and dependency rules, and [DESIGN.md](DESIGN.md) for the **Calm Monochrome** palette, typography, and zero-chrome-bloat guidelines.

## Issue & Pull Request Guidelines

- **Before large features:** Open an issue first to align on scope and verify the change fits Conch's Calm Monochrome, minimal-chrome design.
- **Bug reports:** Include steps to reproduce, your shell (`zsh`, `bash`, `fish`, or other), and paste the output of **Help → Copy Diagnostics**. Diagnostics are privacy-safe and contain zero environment variables, file paths, workspace names, command history, or raw config values.
- **Pull requests:** Keep changes focused and atomic. Ensure `./scripts/verify.sh` passes with zero warnings, respect VSA boundaries, and update `README.md` or `docs/` whenever user-facing behavior, config keys, or shortcuts change.
- **Security vulnerabilities:** Please do **not** open a public issue. Follow [SECURITY.md](SECURITY.md) instead.
