# Swift macOS Architecture Invariants

Enforceable architecture rules for **Conch**. The full specification lives in `docs/ARCHITECTURE.md`; these are the invariants to check before every change.

---

## 1. Vertical Slice Architecture & Dependency Rules

- `Conch/App/` composes `Features/`, `Core/`, `Components/`, and `Utilities/`.
- `Conch/Features/<Slice>/` may import `Core/`, `Components/`, and `Utilities/`. Do **not** cross-import sibling slices; route shared state changes through `AppState` or `Core/`.
- `Conch/Features/Terminal/` is the **only** slice allowed to import `GhosttyTerminal` or use `@ObservedObject` for `TerminalViewState`.
- `Conch/Components/` holds pure reusable SwiftUI primitives. Promote a view there only when 2+ slices use it.

## 2. Centralized `@Observable` MV

- State tree: `AppState` -> `[Workspace]` -> `[TerminalTab]`, owned at the app root and passed downward. No per-view ViewModels.
- All Conch models use `@Observable`. `TerminalTab` marks `let terminalState = TerminalViewState()` with `@ObservationIgnored` so live PTYs survive workspace switches and view recompositions.
- `TerminalLeafView` is the sole view holding `@ObservedObject private var state: TerminalViewState`. Parent `@Observable` views must never read `TerminalViewState`'s `@Published` properties.

## 3. Persistent Multi-Workspace Surface Lifecycle

- `TerminalHostView` iterates **all** `appState.workspaces` and **all** `workspace.tabs` inside a single `ZStack`. Never `ForEach(activeWorkspace.tabs)`.
- Inactive tabs stay mounted with `.opacity(0)` and `.allowsHitTesting(false)`; `TerminalLeafView` sets `state.isSurfaceVisible = false` so Metal rendering pauses while the PTY, scrollback, and processes stay alive.
- `TerminalSurfaceOptions`: `.backend = .exec`, `workingDirectory = workspace.rootURL.path`, `waitAfterCommand = true` when `initialCommand != nil`, `resizeThrottleMilliseconds = 40`.
- `ConchAppDelegate.applicationWillTerminate` must call `TerminalFileStaging.removeAllFiles()`.
- `GhosttyTerminal` 2.2+ removed `sendText`. Use `sendKey(_:)` for keystrokes and `paste(text:)` for text insertion.

## 4. Entitlements & Build Boundaries

- App Sandbox **must remain disabled** (`ENABLE_APP_SANDBOX = NO`): Conch spawns local shells/CLIs, runs `git`, and watches arbitrary project directories via `FSEvents`.
- Keep `docs/`, `scripts/`, and `mini-editor/` outside `Conch/` (the filesystem-synchronized Xcode target) so Xcode never indexes `node_modules/` or bundles them into the app.

## 5. Floating Mini Editor & Background I/O

- `MiniEditorDrawer` mounts as a floating `ZStack` overlay (~55% of terminal width). Never use `HSplitView` or `.inspector`: opening/closing must not trigger a PTY `SIGWINCH` resize.
- Create the `WKWebView` once and keep it warm. Bridge via a typed `WKScriptMessageHandler` (`openDiff`, `saveFile`, `revertFile`, `stageFile`).
- `FSEvents`, `git` subprocesses, TOML parsing, and completion indexing run off `@MainActor` and publish value snapshots back.
