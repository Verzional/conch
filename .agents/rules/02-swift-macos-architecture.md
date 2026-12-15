# Swift macOS Architecture Invariants

Enforceable architecture rules for **Conch**. The full specification lives in `docs/ARCHITECTURE.md`; these are the invariants to check before every change.

---

## 1. Vertical Slice Architecture & Dependency Rules

- `Conch/App/` composes `Features/`, `Core/`, `Components/`, and `Utilities/`.
- `Conch/Features/<Slice>/` may import `Core/`, `Components/`, and `Utilities/`. Do **not** cross-import sibling slices; route shared state changes through `AppState` or `Core/`.
- `Conch/Features/Terminal/` is the **only** slice allowed to import `GhosttyTerminal` or use `@ObservedObject` for `TerminalViewState`.
- `Conch/Components/` holds pure reusable SwiftUI primitives. Promote a view there only when 2+ slices use it.

## 2. Centralized `@Observable` MV

- App-wide coordinator: `AppWindowCoordinator` (`Conch/App/AppWindowCoordinator.swift`) owns shared singletons (`SQLiteSessionStore`, `ConchConfig`, `NotificationCoordinator`) and manages Option A window sessions—the primary window loads/persists `conch.sqlite` while secondary `⌘N` scratch windows share config and read-only history without writing session rows or `pendingCommands`.
- Per-window state tree: `AppState` -> `[Workspace]` -> `[TerminalTab]`, owned per `WindowGroup` instance via `WindowSessionSlot` and passed downward. No per-view ViewModels.
- All Conch models use `@Observable`. `TerminalTab` marks `let terminalState = TerminalViewState()` with `@ObservationIgnored` so live PTYs survive workspace switches and view recompositions.
- `TerminalLeafView` is the sole view holding `@ObservedObject private var state: TerminalViewState`. Parent `@Observable` views must never read `TerminalViewState`'s `@Published` properties.
- Keep strictly one persistent `CommandInputTextView` per window via window-scoped `ActiveTerminalInputBridge` hosted in `TerminalHostView` (reused across tab/workspace switches and hidden rather than dismantled).
- Persist workspaces, tabs, command history, and full-ANSI scrollback in `SQLiteSessionStore` (`~/Library/Application Support/Conch/conch.sqlite`, WAL mode) off `@MainActor`.

## 3. Persistent Multi-Workspace Surface Lifecycle

- `TerminalHostView` iterates **all** `appState.workspaces` and **all** `workspace.tabs` inside a single `ZStack`. Never `ForEach(activeWorkspace.tabs)`.
- Inactive tabs stay mounted with `.opacity(0)` and `.allowsHitTesting(false)`; `TerminalLeafView` sets `state.isSurfaceVisible = false` so Metal rendering pauses while the PTY, scrollback, and processes stay alive.
- `TerminalSurfaceOptions`: `.backend = .exec`, `workingDirectory = (tab.lastWorkingDirectory ?? workspace.rootURL).path`, `<zsh> -l` via staged `ZDOTDIR` shell integration, `resizeThrottleMilliseconds = 40`.
- Raise `RLIMIT_NOFILE` at launch via `ProcessLimits.raiseFileDescriptorLimit()` before spawning PTY surfaces, SQLite connections, or `git` subprocesses.
- `ConchAppDelegate.applicationWillTerminate` must invoke `AppWindowCoordinator.handleApplicationWillTerminate()` (running `persistSessionAndScrollbacksSync()` on the primary window and `stopWatchingWorkspaces()` across all open windows), plus `ConchShellIntegration.cleanupStagedScrollbacks()` and `TerminalFileStaging.removeAllFiles()`.
- `GhosttyTerminal` 2.2+ removed `sendText`. Use `sendKey(_:)` for keystrokes and `paste(text:)` for text insertion.

## 4. Entitlements & Build Boundaries

- App Sandbox **must remain disabled** (`ENABLE_APP_SANDBOX = NO`): Conch spawns local shells/CLIs, runs `git`, and watches arbitrary project directories via `FSEvents`.
- Keep `docs/`, `scripts/`, and `mini-editor/` outside `Conch/` (the filesystem-synchronized Xcode target) so Xcode never indexes `node_modules/` or bundles them into the app.

## 5. Floating Mini Editor (Phase 5 / Planned) & Background I/O

- `MiniEditorDrawer` (Phase 5 / planned) mounts as a floating `ZStack` overlay (~55% of terminal width). Never use `HSplitView` or `.inspector`: opening/closing must not trigger a PTY `SIGWINCH` resize.
- Create the `WKWebView` (Phase 5 / planned) once and keep it warm. Bridge via a typed `WKScriptMessageHandler` (`openDiff`, `saveFile`, `revertFile`, `stageFile`).
- `FSEvents`, `git` subprocesses, `SQLiteSessionStore`, TOML parsing, and completion indexing run off `@MainActor` and publish value snapshots back.
