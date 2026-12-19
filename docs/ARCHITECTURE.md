# Conch — Architecture Specification

## 1. Tech Stack & Build Environment

- **Language & Concurrency:** Swift 6 (strict concurrency checking enabled), `@MainActor` UI/state isolation.
- **UI Framework:** SwiftUI (macOS 15+) with targeted AppKit/WebKit bridges.
- **Terminal Core:** `Lakr233/libghostty-spm` (`2.2.20+`, linking `GhosttyTerminal` and optionally `GhosttyTheme`).
- **Mini Editor:** Independent Vite + TypeScript + CodeMirror 6 (`@codemirror/merge`) web bundle loaded inside a persistent `WKWebView`.
- **Entitlements:** **App Sandbox MUST remain disabled** so Conch can spawn local shells/CLIs (`zsh`, `antigravity`, `pnpm`, `go`), run `git`, and monitor arbitrary project directories via `FSEvents`.
- **IDE:** Xcode 27+ (filesystem-synchronized project groups).

---

## 2. Architectural Pattern: VSA + Centralized `@Observable` MV

Conch uses **Vertical Slice Architecture (VSA)** for code organization and **Model-View (MV) with a centralized `@Observable` state tree** for state management.

### Why MV Instead of MVVM

- **No per-view ViewModels:** SwiftUI's `@Observable` macro tracks reads at the property level. Mutating `workspace.linesAdded` redraws only that specific sidebar row—never the terminal surface or sibling rows.
- **Single Source of Truth:** `AppWindowCoordinator` owns app-wide shared singletons (`SQLiteSessionStore`, `ConchConfig`, `NotificationCoordinator`) and coordinates per-window `AppState` → `[Workspace]` → `[TerminalTab]` → `[TerminalPane]` sessions under **Option A** (the primary window loads and persists the SQLite session; secondary `⌘N` windows share config and read-only command history while keeping scratch workspaces/tabs isolated from SQLite session writes).
- **PTY Lifecycle Independence:** Live terminal processes cannot be tied to SwiftUI view lifetimes. Owning `TerminalViewState` inside long-lived `TerminalPane` instances managed by `TerminalTab` guarantees background dev servers, splits, and CLI agents survive workspace switches, sidebar animations, and view recompositions.

---

## 3. Repository & Folder Structure

```text
Conch/                                  # Outer Git repository root
├── AGENTS.md
├── CHANGELOG.md
├── README.md
├── .gitignore                          # Ignores xcuserdata/, DerivedData/, mini-editor/node_modules & dist/
├── scripts/                            # verify.sh, install-hooks.sh, changelog.sh, package.sh, release.sh, repomix.sh
├── docs/                               # Outside Xcode target (never bundled into Conch.app)
│   ├── PRD.md
│   ├── ARCHITECTURE.md
│   └── TASKS.md
├── mini-editor/                        # Outside Xcode target; built via Vite/pnpm, dist/ copied on build
├── Conch.xcodeproj
└── Conch/                              # Xcode app target (filesystem-synchronized)
    ├── App/                            # Entry point, multi-window coordination, root layout, window state
    │   ├── ConchApp.swift              # @main, WindowGroup, ConchAppDelegate, menu bar commands & shortcuts
    │   ├── AppWindowCoordinator.swift  # Shared SQLite/config/notification coordinator & Option A window registry
    │   ├── AppState.swift              # @Observable per-window state & session persistence
    │   └── ContentView.swift           # Root HStack (sidebar drawer + header + TerminalHostView + overlays)
    ├── Core/                           # Shared @Observable domain models & persistence
    │   ├── Workspace.swift             # Folder URL, tabs, reorder helpers, git branch/diff stats
    │   ├── TerminalPane.swift          # Per-pane model owning TerminalViewState & scrollback state
    │   ├── TerminalTab.swift           # Tab metadata, recursive split layout & active pane tracking
    │   ├── ConchConfig.swift           # ~/.config/conch/config.toml, diagnostics & global [presets.<name>] schemas
    │   └── SQLiteSessionStore.swift    # Off-MainActor SQLite (WAL, schema v4) store for workspaces, tabs, splits, scrollback & history
    ├── Resources/
    │   ├── ShellIntegration/           # Bundled zero-config zsh/bash/fish bootstrap & OSC 133/7 hooks
    │   └── AutocompleteSpecs/          # 10 curated withfig-style JSON specs (git, pnpm, npm, bun, yarn, go, cargo, docker, gh, antigravity)
    ├── Features/                       # Vertical slices (views + slice-local services/helpers)
    │   ├── Terminal/                   # Sole boundary touching GhosttyTerminal & ObservableObject
    │   │   ├── TerminalHostView.swift  # Persistent ZStack mounting all workspaces & tabs + single TerminalInputBar overlay
    │   │   ├── TerminalSplitContainerView.swift # Recursive split-pane renderer & divider dragging
    │   │   ├── TerminalSplitLayout.swift # Pure split tree geometry, directional focus & serialization
    │   │   ├── TerminalLeafView.swift  # @ObservedObject wrapper + boot veil + resize throttle
    │   │   ├── TerminalSurfaceBootstrapper.swift # Pre-mount config + boot-veil state machine
    │   │   ├── ConchTerminalView.swift # NSView subclass for background, shortcuts, hover, clicks
    │   │   ├── ConchShellIntegration.swift # zsh/bash/fish staging, scrollback restore/cleanup & login-shell launch policy
    │   │   ├── TerminalInputBar.swift  # Window-scoped ActiveTerminalInputBridge + persistent CommandInputTextView + 150ms handoff
    │   │   ├── TerminalSearchBar.swift # Floating top-right ⌘F/⌘G/⌘⇧G Ghostty scrollback search pill (zero reflow)
    │   │   ├── HistorySearchPopover.swift # Upward-anchored ⌃R reverse fuzzy command history search popover
    │   │   ├── TerminalBlockExtractor.swift # Multi-block OSC/prompt parser & viewport alignment
    │   │   ├── TerminalScrollbackCodec.swift # Pure ANSI scrollback sanitizer (SGR-preserving, line/byte capped)
    │   │   ├── TerminalInteractionController.swift # Hover, Cmd+Click, scrollback capture, and block copy coordinator
    │   │   ├── TerminalConfigAdapter.swift # Theme/font/option_as_alt mapping to Ghostty & AppKit/SwiftUI
    │   │   └── LinkResolver.swift      # OSC 8 + Cmd+Click URL & file:line resolution
    │   ├── Workspaces/
    │   │   ├── WorkspaceSidebar.swift  # Sidebar UI, drag-to-reorder, context menu
    │   │   ├── WorkspaceQuickSwitcher.swift # Centered ⌘K open & recent workspace switcher
    │   │   ├── UnstagedChangesPopover.swift # Floating ⌘⇧U read-only unstaged changes launcher popover
    │   │   └── WorkspaceWatcher.swift  # Off-MainActor FSEvents + background git status/diff actor
    │   ├── Tabs/
    │   │   ├── TabBarView.swift        # Shrinking tabs, drag-to-reorder, inline rename, + button, ± N pill
    │   │   └── TabBarLayout.swift      # Pure tab-width & overflow layout calculator
    │   ├── DiffDrawer/                 # (Planned - Phase 5)
    │   │   ├── MiniEditorDrawer.swift  # Floating ZStack WKWebView overlay
    │   │   └── EditorWebBridge.swift   # Typed WKScriptMessageHandler (openDiff, save, revert, stage)
    │   ├── Settings/
    │   │   └── SettingsView.swift      # Minimal ⌘, settings window
    │   └── Autocomplete/
    │       ├── AutocompletePopover.swift # Upward-anchored SwiftUI autocomplete popover
    │       ├── CompletionModels.swift  # Shell-aware CommandTokenizer & completion item types
    │       └── CompletionEngine.swift  # Off-MainActor multi-shell history + live pwd + bundled JSON specs actor
    ├── Components/                     # Shared UI primitives used by 2+ slices
    │   ├── ConchTheme.swift            # Theme-synced ConchPalette (3 dark + 2 light), dimensions, sidebarAnimation curve
    │   ├── ConfigWarningBanner.swift   # Non-blocking line-accurate TOML config diagnostics banner
    │   ├── GitBranchGlyph.swift        # Crisp vector git-branch mark
    │   ├── IconButton.swift            # Shared 24x24 hoverable SF Symbol button
    │   └── ShortcutCardOverlay.swift   # Read-only ⌘/ keyboard shortcuts overlay + shared ShortcutKeycap
    └── Utilities/                      # Cross-cutting SwiftUI/AppKit helpers
        ├── ActiveProcessGuard.swift    # Foreground process detection & close/quit confirmation guards
        ├── DiagnosticsBuilder.swift    # Privacy-safe Help → Copy Diagnostics report generator
        ├── EnvironmentDetector.swift   # One-time first-run editor & AI CLI auto-detection
        ├── ExternalEditorLauncher.swift # Shared FileLocation + external editor CLI/NSWorkspace launcher
        ├── ExternalFolderResolver.swift # Pure folder/package validation, pasteboard reader & FolderDropHandler
        ├── NotificationCoordinator.swift # Native macOS UNUserNotificationCenter alerts & cross-window click-to-focus
        ├── ProcessLimits.swift         # Startup RLIMIT_NOFILE elevation above macOS GUI 256 default
        ├── ReorderCalculator.swift     # Pure 1D direct-manipulation reorder math
        ├── TitlebarDragRegion.swift    # Custom hidden-titlebar drag & double-click fill/zoom handler
        ├── WindowBackgroundSync.swift  # Synchronizes NSWindow.backgroundColor & appearance with active theme
        └── WindowFullScreenReader.swift # Full-screen observer + ProMotion DirectScanoutGuardWindow
```

### Dependency Rules (Enforceable)

1. **`App/`** composes `Features/`, `Core/`, `Components/`, and `Utilities/`.
2. **`Features/<Slice>/`** may import `Core/`, `Components/`, and `Utilities/`. Avoid cross-importing between sibling feature slices; route shared state changes through `AppState` or `Core/`.
3. **`Features/Terminal/`** is the **only** slice allowed to import `GhosttyTerminal` or use `@ObservedObject` for `TerminalViewState`.
4. **`Components/`** contains pure, reusable SwiftUI primitives—only promote a view here when 2+ slices use it.
5. **Background I/O** (`FSEvents`, `Process` calls for `git`, TOML file parsing, completion indexing) runs off `@MainActor` (in Swift `actor`s or detached `Task`s) and publishes plain value snapshots back to `@MainActor` models.

---

## 4. Critical Engineering Invariants

### 4.1 Persistent Multi-Workspace Surface Lifecycle

- `TerminalHostView` iterates over **all** `appState.workspaces` and **all** `workspace.tabs` inside a single `ZStack`—never `ForEach(activeWorkspace.tabs)`.
- Inactive tabs remain mounted with `.opacity(0)` and `.allowsHitTesting(false)`, and `TerminalLeafView` sets `state.isSurfaceVisible = false` so Ghostty pauses Metal rendering while keeping the underlying PTY, scrollback, and running processes alive.
- `TerminalSurfaceOptions` uses `.backend = .exec`, `workingDirectory = tab.lastWorkingDirectory ?? workspace.rootURL.path`, `waitAfterCommand = nil` (preset commands chain `; exec <shell> -l` so tabs stay alive in an interactive shell on exit/failure), and `resizeThrottleMilliseconds = 40` to prevent `SIGWINCH` storms during the 220ms sidebar slide animation.
- `ConchAppDelegate.applicationWillTerminate` calls `TerminalFileStaging.removeAllFiles()` to clean up temporary paste/drop files.

### 4.2 `@Observable` vs. `ObservableObject` Boundary

Because `GhosttyTerminal`'s `TerminalViewState` conforms to `ObservableObject`:

- All Conch models (`AppState`, `Workspace`, `TerminalTab`, `TerminalPane`) use `@Observable`.
- `TerminalPane` marks `let terminalState = TerminalViewState()` with `@ObservationIgnored` (and `TerminalTab` tracks its split tree and focused pane).
- `TerminalLeafView` is the sole view holding `@ObservedObject private var state: TerminalViewState`. Never read `TerminalViewState`'s `@Published` properties directly from a parent `@Observable` view.
- `SQLiteSessionStore` (WAL mode, schema v4) persists workspaces, tabs, `split_layout`, `focused_pane_id`, `pane_scrollback`, `has_saved_session`, and command history off `@MainActor`.

### 4.3 Window Chrome & Animation Hygiene

- Do **not** inject a raw `NSToolbar` into a `.hiddenTitleBar` SwiftUI window (AppKit's `NSTitlebarContainerView` occludes SwiftUI buttons in the top strip).
- Sidebar collapse uses a fixed-width `WorkspaceSidebar` inside a trailing-aligned container animated between `sidebarWidth + 1` and `0` with `.clipped()`.
- The persistent `[|` toggle button uses `.offset(x:)` (not `.padding(.leading:)`) inside `.overlay(alignment: .topLeading)` so it translates on the GPU without resizing its layout box over the macOS traffic lights.
- Both `⌘B` and clicking `[|` mutate `appState.isSidebarVisible` inside an explicit `withAnimation(ConchTheme.sidebarAnimation)` transaction.

### 4.4 Floating Mini Editor Overlay (Zero PTY Reflow)

- `MiniEditorDrawer` mounts inside a `ZStack` floating over the right ~55% of the terminal—**never** inside an `HSplitView` or `.inspector`.
- The `WKWebView` is created once and kept warm in memory; opening a file sends `{ path, original, modified, line }` via `evaluateJavaScript` and receives `saveFile(path, content)`, `revertFile(path)`, and `stageFile(path)` via `WKScriptMessageHandler`.
- `mini-editor/` is built independently (`pnpm build`) and kept out of Xcode's source tree so Xcode never indexes `node_modules/`.

### 4.5 GhosttyTerminal 2.2+ Programmatic Input

- When implementing Phase 3 (native bottom input bar / autocomplete acceptance), note that `GhosttyTerminal` 2.2 removed `sendText`. Use `sendKey(_:)` for keystrokes and `paste(text:)` for text insertion.

---

## 5. Current Implementation Status & Next Commits

| Status | Commit  | Scope                 | Summary                                                                                                    |
| :----: | :-----: | :-------------------- | :--------------------------------------------------------------------------------------------------------- |
|   ✅   |    0    | `chore`               | Bootstrapped Xcode project, disabled App Sandbox, linked `libghostty-spm` 2.2.20                           |
|   ✅   |    1    | `feat(models)`        | `@Observable` `Workspace`, `TerminalTab`, `AppState` + `UserDefaults` persistence                          |
|   ✅   |    2    | `feat(terminal)`      | `TerminalLeafView`, `TerminalHostView`, hidden titlebar, `applicationWillTerminate` cleanup                |
|   ✅   |    3    | `feat(ui)`            | Animated `WorkspaceSidebar`, `WindowFullScreenReader`, synced GPU-offset toggle, 40ms resize throttle      |
|   ✅   |   3.5   | `refactor(structure)` | Adopted VSA layout (`App/`, `Core/`, `Features/`, `Components/`, `Utilities/`) & extracted `IconButton`    |
|   ✅   | Phase 1 | `feat(tabs/config)`   | `TabBarView`, `TabBarLayout`, `ConchConfig`, `SettingsView`, `WorkspaceQuickSwitcher`, `ConchTerminalView` |
|   ✅   | Phase 2  | `feat(links)`         | `onOpenURL` + `Cmd + Click` resolution + `⌘⇧C` OSC 133 block copy                                          |
|   ✅   | Phase 3A | `feat(terminal)`      | Docked multi-line `TerminalInputBar`, bundled zsh integration, 150ms PTY handoff & per-tab boot veil       |
|   ✅   | Phase 3B | `feat(autocomplete)`  | `CompletionEngine`, `CommandTokenizer`, curated JSON specs & upward `AutocompletePopover`                  |
|   ✅   |  v0.2.0  | `feat(persistence/ui)`| `SQLiteSessionStore`, global `[presets.<name>]` + `conch spawn`, workspace/tab reorder & inline tab rename |
|   ✅   | Phase 4  | `feat(git)`           | `WorkspaceWatcher` (`FSEvents` + `git`), `± N` unstaged changes popover, full-ANSI scrollback persistence  |
|   ✅   |  v1.1–1.2| `feat(terminal/app)`  | Native `⌘F` scrollback search, `NotificationCoordinator` background alerts, `⌃R` fuzzy history search, `⌘N` multi-window (`AppWindowCoordinator`) |
|   ✅   | Phase 1A–1C| `feat(shells/config)` | `zsh` / `bash` / `fish` integration + fallback, live `docked_input_bar` toggle, multi-shell history, 10 autocomplete specs, `option_as_alt`, and `ConfigWarningBanner` |
|   ✅   | Phase 2A–2B| `feat(splits/themes)` | `TerminalPane` / `TerminalSplitLayout` / `TerminalSplitContainerView` (`⌘D` / `⌘⇧D`), SQLite schema v4 (`split_layout`, `focused_pane_id`, `pane_scrollback`, `has_saved_session`), and light theme presets (`tokyo-night-day`, `catppuccin-latte`) |
|   ✅   | Phase 2C–2E| `feat(macos/safety)`  | Dock drop, Finder **Open With** / **Services → Open in Conch**, empty launcher with recent workspaces, `ActiveProcessGuard`, `DiagnosticsBuilder`, `EnvironmentDetector`, and `⌘/` `ShortcutCardOverlay` |
|   🔜   | Phase 5  | `feat(editor)`        | Post-v1.0.0: Vite + CodeMirror 6 `mini-editor/` inside floating `WKWebView` `DiffDrawer`                                |
