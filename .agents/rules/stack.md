---
trigger: glob
globs: "*.swift, *.sh, *.zsh, *.bash, *.fish"
description: >-
  Swift 6 / macOS VSA boundaries, @Observable state tree, Ghostty/multi-shell
  lifecycle, Phase 4A security invariants, and Swift Testing standards.
---

# Conch Architecture & Engineering Invariants

## VSA Boundaries & State Tree

- `App/` composes all; `Features/<Slice>/` may depend on `Core/`, `Components/`, and `Utilities/` only (no sibling-slice imports except the allowed one-way `Features/Terminal/` → `Features/Autocomplete/`).
- `Features/Terminal/` is the sole UI boundary importing `GhosttyTerminal` or using `@ObservedObject` on `TerminalViewState` (`TerminalLeafView`); `Core/` owns `TerminalViewState` on `TerminalPane`. Keep `docs/`, `scripts/`, and `.agents/` outside `Conch/`.
- `AppWindowCoordinator` owns shared singletons and Option A sessions: `primary` persists `conch.sqlite`; secondary `⌘N` scratch windows never write session rows or `pendingCommands`.
- Tree: `AppState` → `[Workspace]` → `[TerminalTab]` → `[TerminalPane]`. `TerminalPane` marks `let terminalState = TerminalViewState()` with `@ObservationIgnored`. Guard high-frequency `@Observable` writes with equality checks.
- One persistent `CommandInputTextView` per window via `ActiveTerminalInputBridge` in `TerminalHostView` (reused and hidden, never dismantled).

## PTY, Multi-Shell & Staging

- `TerminalHostView` keeps all workspaces/tabs mounted with `isSurfaceVisible` toggling (`resizeThrottleMilliseconds = 40`). Use `sendKey(_:)` / `paste(text:)`; never `sendText`.
- First-class shell integration for `zsh` (staged `ZDOTDIR`), `bash` (`--rcfile` via `/bin/sh -c`), and `fish` (`XDG_DATA_DIRS`) + fallback, staged in `~/Library/Caches/com.Verzional.Conch/` (`0700`/`0600`, symlink refusal).
- Clean staged files on **both** cold launch (`ConchApp.init()`) and `applicationWillTerminate` (`cleanupStagedScrollbacks()` + `cleanupTemporaryFileStaging()`).
- Keep `ENABLE_APP_SANDBOX = NO` and call `ProcessLimits.raiseFileDescriptorLimit()` once at launch.

## Swift 6 Concurrency & Security Invariants

- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES` (`NonisolatedNonsendingByDefault`: `nonisolated async` inherits the caller's actor, so blocking I/O must use an `actor`, `Task.detached`, or `@concurrent`).
- Re-validate actor state after `await`; mark C/GCD/Foundation callbacks `nonisolated` / `@Sendable`; capture `[weak self]` in escaping closures/observers; ban `!`, `try!`, and `as!`.
- SQLite (`conch.sqlite`, `-wal`, `-shm`): enforce `0700`/`0600`, `WAL`, `foreign_keys = ON`, `busy_timeout`, and checked `BEGIN IMMEDIATE` transactions.
- `/usr/bin/git` is strictly read-only (`core.fsmonitor=false`, `core.pager=cat`, `diff.external=`, `--no-ext-diff`, `--no-textconv`, scrubbed `GIT_*` env, pipe byte caps, `SIGTERM` → `SIGKILL` — zero Git write mutations per ADR-007).
- Enforce `LinkResolver` allowlist (`http`/`https` + local files, `handleOpenURL` returning `true`), `ExternalEditorLauncher` absolute-path, headless-editor, and safe-fallback guards (`isSafeForFallbackWorkspaceOpen` → Finder reveal for apps/packages/executables), and workspace-root traversal/symlink-escape rejection.

## Testing

- Use Swift Testing (`@Suite`, `@Test`, `#expect`) in `ConchTests/`: fast, deterministic, temp-dir fixtures, no live shells or sleeps. Keep `ConchUITests/` under `./scripts/verify.sh --full` only.
