---
trigger: glob
globs: "*.swift, *.sh, *.zsh"
description: >-
  Swift 6 / macOS VSA architecture boundaries, @Observable MV state, Ghostty
  surface lifecycle, concurrency/error invariants, and Swift Testing standards.
---

# Swift 6 / macOS Architecture & Engineering Invariants

## Module Boundaries & Vertical Slice Ownership

- `Conch/App/` composes `Features/`, `Core/`, `Components/`, and `Utilities/`.
- `Conch/Features/<Slice>/` may import `Core/`, `Components/`, and `Utilities/`. Never cross-import sibling slices; route shared state changes through `AppState` or `Core/`.
- `Conch/Features/Terminal/` is the **only** slice allowed to import `GhosttyTerminal` or use `@ObservedObject` for `TerminalViewState`.
- `Conch/Components/` holds pure reusable SwiftUI primitives used by 2+ slices.
- Keep `docs/`, `scripts/`, `.agents/`, and planned `mini-editor/` outside `Conch/` (the filesystem-synchronized Xcode target).

## Centralized `@Observable` MV & Multi-Window Ownership

- `AppWindowCoordinator` (`Conch/App/AppWindowCoordinator.swift`) owns shared singletons (`SQLiteSessionStore`, `ConchConfig`, `NotificationCoordinator`) and Option A window sessions: the primary window loads/persists `conch.sqlite`; secondary `⌘N` scratch windows share config and read-only history without writing session rows or `pendingCommands`.
- Per-window state tree: `AppState` → `[Workspace]` → `[TerminalTab]`, owned per `WindowGroup` instance via `WindowSessionSlot`. No per-view ViewModels.
- All Conch models use `@Observable`. `TerminalTab` marks `let terminalState = TerminalViewState()` with `@ObservationIgnored`; `TerminalLeafView` is the sole view holding `@ObservedObject private var state: TerminalViewState`. Guard high-frequency `@Observable` writes with equality checks to prevent `AttributeGraph` fan-out.
- Maintain strictly one persistent `CommandInputTextView` per window via window-scoped `ActiveTerminalInputBridge` hosted in `TerminalHostView` (reused and hidden rather than dismantled).

## Persistent Terminal Surface & Lifecycle Invariants

- `TerminalHostView` iterates **all** `appState.workspaces` and **all** `workspace.tabs` inside a single `ZStack` (never `ForEach(activeWorkspace.tabs)`). Inactive tabs stay mounted with `.opacity(0)`, `.allowsHitTesting(false)`, and `state.isSurfaceVisible = false`.
- `TerminalSurfaceOptions`: `.backend = .exec`, `workingDirectory = (tab.lastWorkingDirectory ?? workspace.rootURL).path`, `<zsh> -l` via staged `ZDOTDIR` shell integration, `resizeThrottleMilliseconds = 40`.
- `GhosttyTerminal` 2.2+ removed `sendText`; use `sendKey(_:)` for keystrokes and `paste(text:)` for text insertion.
- Raise `RLIMIT_NOFILE` once at launch via `ProcessLimits.raiseFileDescriptorLimit()`.
- `ConchAppDelegate.applicationWillTerminate` must invoke `AppWindowCoordinator.handleApplicationWillTerminate()` (running `persistSessionAndScrollbacksSync()` on the primary window and `stopWatchingWorkspaces()` across all open windows), plus `ConchShellIntegration.cleanupStagedScrollbacks()` and `TerminalFileStaging.removeAllFiles()`.
- **App Sandbox MUST remain disabled** (`ENABLE_APP_SANDBOX = NO`) so Conch can spawn local shells/CLIs, run `git`, and monitor arbitrary directories via `FSEvents`.
- Planned `MiniEditorDrawer` (Phase 5) must mount as a floating `ZStack` overlay (~55% width, never `HSplitView`/`.inspector`) with one warm `WKWebView` and typed `WKScriptMessageHandler`.

## Concurrency, Null Safety & Defensive Boundaries

- Target builds with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES`. UI and `@Observable` mutations stay on `@MainActor`.
- Run `FSEvents`, `Process` (`git`), `SQLiteSessionStore` (`SQLite3` WAL + `busy_timeout` + `foreign_keys = ON` + checked `BEGIN IMMEDIATE` transactions), TOML parsing, and completion indexing off `@MainActor`; publish immutable `Sendable` value snapshots back.
- Re-validate actor state after every `await` suspension point (Swift 6 actor reentrancy).
- Mark closures handed to C, GCD, or Foundation callbacks (`FSEvents`, `Process.terminationHandler`, `NotificationCenter`) as `nonisolated` / `@Sendable`. Close parent pipe write ends immediately after `process.run()`, drain `stdout`+`stderr` concurrently, and escalate hung subprocess timeouts `SIGTERM` → `SIGKILL`.
- Capture `[weak self]` in escaping closures, AppKit delegates, notification observers, and `NSEvent` monitors; tear down every handle, observer, and tracking area deterministically.
- No `!`, `try!`, or `as!` in production code. Zero compiler/concurrency warnings; never silence warnings with `@preconcurrency`/`nonisolated(unsafe)`/`@unchecked Sendable` unless synchronized and documented inline.
- Validate untrusted boundary inputs: `~/.config/conch/config.toml`, relative git paths (reject NUL bytes, `..` traversal, symlink escapes outside workspace roots), ANSI scrollback sanitization, OSC 7/8/133 strings, and `Cmd + Click` paths.
- Keep pure logic (path resolution, diff parsing, TOML decoding, tab layout, reorder math) deterministic; decompose SwiftUI `body` implementations longer than ~80 lines and keep `body` free of disk I/O and side effects.
- Shell scripts (`scripts/*.sh`) must use `set -euo pipefail`, preserve upstream exit codes across pipes (`PIPESTATUS[0]`), and clean up temp files via `trap`.

## Testing Standard

- Use Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect(...)`) in `ConchTests/`.
- Keep unit tests fast and deterministic: in-memory values or temp-directory fixtures, no sleeps, no live shell/PTY dependencies.
- Accompany bug fixes and new pure logic with regression tests; keep `ConchUITests/` out of the fast gatekeeper (`--full` only).
