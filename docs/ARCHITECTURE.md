# Conch — Architecture Specification

## 1. Tech Stack & Build Environment

- **Language & Concurrency:** Swift 6 (strict concurrency checking enabled); `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` applies to the `Conch` app target (not test targets), with `SWIFT_APPROACHABLE_CONCURRENCY = YES` across targets.
- **UI Framework:** SwiftUI (macOS 15+) with targeted AppKit bridges.
- **Terminal Core:** `Lakr233/libghostty-spm` (`2.2.2026113001+`, linking `GhosttyTerminal` only).
- **Entitlements:** **App Sandbox MUST remain disabled** so Conch can spawn local shells/CLIs (`zsh`, `antigravity`, `pnpm`, `go`), run `/usr/bin/git`, and monitor arbitrary project directories via `FSEvents`.
- **IDE:** Xcode 27+ (filesystem-synchronized project groups).

---

## 2. Architectural Pattern: VSA + Centralized `@Observable` MV

Conch uses **Vertical Slice Architecture (VSA)** for code organization and **Model-View (MV) with a centralized `@Observable` state tree** for state management.

### Why MV Instead of MVVM

- **No per-view ViewModels:** SwiftUI's `@Observable` macro tracks reads at the property level. Mutating `workspace.linesAdded` redraws only that specific sidebar row—never the terminal surface or sibling rows.
- **Single Source of Truth:** `AppWindowCoordinator` owns app-wide shared singletons (`SQLiteSessionStore`, `ConchConfig`, `NotificationCoordinator`) and coordinates per-window `AppState` → `[Workspace]` → `[TerminalTab]` → `[TerminalPane]` sessions under **Option A** (the primary window loads and persists the SQLite session; secondary `⌘N` windows share config and read-only command history while keeping scratch workspaces/tabs isolated from SQLite session writes).
- **PTY Lifecycle Independence:** Live terminal processes cannot be tied to SwiftUI view lifetimes. Owning `TerminalViewState` and its strongly retained `TerminalView` inside long-lived `TerminalPane` instances—mounted through `PersistentTerminalSurfaceHost` and transferred atomically by `AppWindowCoordinator` (`movePane`, `extractPaneToNewTab`)—guarantees background dev servers, splits, and CLI agents survive workspace switches, sidebar animations, view recompositions, and cross-tab / cross-window pane drag-and-drop without PTY teardown.

---

## 3. Repository & Folder Structure

```text
Conch/                                  # Outer Git repository root
├── AGENTS.md
├── DESIGN.md                           # Calm Monochrome palette, typography & chrome token spec
├── CONTRIBUTING.md                     # Contributor setup, workflow & PR guidelines
├── SECURITY.md                         # Vulnerability reporting & security model
├── CHANGELOG.md
├── LICENSE
├── README.md
├── .github/                            # Issue forms, PR template & CI workflow
│   ├── ISSUE_TEMPLATE/
│   │   ├── bug_report.yml
│   │   ├── feature_request.yml
│   │   └── config.yml
│   ├── PULL_REQUEST_TEMPLATE.md
│   └── workflows/
│       └── ci.yml
├── assets/                             # README preview screenshots
│   ├── conch-abyss.png
│   ├── conch-pearl.png
│   └── social-preview.png
├── .gitignore                          # Ignores xcuserdata/, DerivedData/
├── .swift-format                       # Swift 6 formatting & lint rules (4-space indent, 115-col line limit)
├── scripts/                            # verify.sh, install-hooks.sh, changelog.sh, package.sh, release.sh, repomix.sh
├── docs/                               # Outside Xcode target (never bundled into Conch.app)
│   ├── PRD.md
│   ├── ARCHITECTURE.md
│   ├── TASKS.md
│   └── DECISIONS.md
├── Conch.xcodeproj
├── Conch/                              # Xcode app target (filesystem-synchronized)
│   ├── App/                            # Entry point, multi-window coordination, root layout, window state
│   │   ├── ConchApp.swift              # @main, WindowGroup, ConchAppDelegate, menu bar commands & shortcuts
│   │   ├── AppWindowCoordinator.swift  # Shared SQLite/config/notification coordinator & Option A window registry
│   │   ├── QuickTerminalController.swift # Lazy non-persisted drop-down NSPanel Quick Terminal & pure geometry layout
│   │   ├── WindowLifecycleObserver.swift # NSWindow close/key/delegate observer & active-process close proxy
│   │   ├── AppState.swift              # @Observable per-window state, overlays & config sync
│   │   ├── AppState+TabsAndSplits.swift # Tab lifecycle, preset spawning & split-tree actions
│   │   ├── AppState+Persistence.swift  # SQLite session snapshot/restore & WorkspaceWatcher wiring
│   │   └── ContentView.swift           # Root HStack (sidebar drawer + header + TerminalHostView + overlays)
│   ├── Core/                           # Shared @Observable domain models & persistence
│   │   ├── Workspace.swift             # Folder URL, tabs, reorder helpers, git branch/diff stats
│   │   ├── TerminalPane.swift          # Sole Core/ model importing GhosttyTerminal; owns TerminalViewState & scrollback state
│   │   ├── TerminalTab.swift           # Tab metadata, recursive split layout & focused pane tracking
│   │   ├── SupportedShell.swift        # Shell identification & integration capability model
│   │   ├── Keybindings.swift           # Portable KeyCombo, KeybindingAction & KeybindingMap override model
│   │   ├── ClosedSessionHistory.swift  # Ephemeral per-window LIFO undo stack for closed tabs & split panes
│   │   ├── CustomTheme.swift           # ~/.config/conch/themes/ Ghostty/Kitty custom theme model, loader & ResolvedConchTheme
│   │   ├── ConchConfig.swift           # ~/.config/conch/config.toml, diagnostics, [keybindings] & global [presets.<name>] schemas
│   │   ├── SessionSnapshots.swift      # Sendable SQLite session & command-frequency snapshot value types
│   │   ├── SQLiteSessionStore.swift    # Off-MainActor SQLite (WAL, schema v4) session & command history actor
│   │   ├── SQLiteSessionStore+Schema.swift # Schema creation, v1→v4 migrations & SQLite C-API binding helpers
│   │   └── SQLiteSessionStore+Scrollback.swift # Per-pane scrollback writes & atomic quit-time session+scrollback flush
│   ├── Resources/
│   │   ├── ShellIntegration/           # Bundled zero-config zsh/bash/fish bootstrap & OSC 133/7 hooks
│   │   └── AutocompleteSpecs/          # 10 curated withfig-style JSON specs (git, pnpm, npm, bun, yarn, go, cargo, docker, gh, antigravity)
│   ├── Features/                       # Vertical slices (views + slice-local services/helpers)
│   │   ├── Terminal/                   # Sole UI boundary touching GhosttyTerminal & @ObservedObject (Core/TerminalPane owns TerminalViewState)
│   │   │   ├── Layout/
│   │   │   │   ├── TerminalHostView.swift # Persistent ZStack mounting all workspaces & tabs + single TerminalInputBar overlay
│   │   │   │   ├── EmptyTerminalLauncherView.swift # Zero-workspace launcher with uniform GET STARTED rows & recent workspaces
│   │   │   │   ├── TerminalSplitContainerView.swift # Flat ForEach(tab.allPanes) split-pane renderer & divider dragging
│   │   │   │   ├── SplitPaneDragAndDrop.swift # Hover-only pane drag handle, 5-zone drop destination & monochrome preview overlay
│   │   │   │   └── TerminalSplitLayout.swift # Pure split tree geometry, drop-zone hit-testing, directional focus & serialization
│   │   │   ├── Surface/
│   │   │   │   ├── PersistentTerminalSurfaceHost.swift # Container-isolated NSViewRepresentable reparenting retained ConchTerminalView without PTY teardown
│   │   │   │   ├── TerminalLeafView.swift # @ObservedObject wrapper + boot veil + resize throttle
│   │   │   │   ├── TerminalLeafView+InputAndSearch.swift # Input bridge submission, history & search wiring
│   │   │   │   ├── TerminalLeafView+Interaction.swift # Hover, Cmd+Click, scrollback debounce & notification hooks
│   │   │   │   ├── BlockCopyPill.swift # Hover pill for Copy Command / Output / Command & Output
│   │   │   │   ├── TerminalSurfaceBootstrapper.swift # Pre-mount config + boot-veil state machine
│   │   │   │   ├── TerminalContextMenu.swift # Pure right-click context menu spec & mouse-capture bypass policy
│   │   │   │   ├── ConchTerminalView.swift # NSView subclass for background, shortcuts, hover, clicks & context menu
│   │   │   │   ├── TerminalInteractionController.swift # Hover, Cmd+Click, scrollback capture, and block copy coordinator
│   │   │   │   └── TerminalConfigAdapter.swift # Theme/font/option_as_alt mapping to Ghostty & AppKit/SwiftUI
│   │   │   ├── Input/
│   │   │   │   ├── TerminalInputBar.swift # Window-scoped ActiveTerminalInputBridge + docked input bar host
│   │   │   │   ├── TerminalCommandEditor.swift # Persistent NSTextView command editor & 150ms handoff
│   │   │   │   ├── TerminalInputPolicy.swift # TUI detection, prompt sanitization & paste policy
│   │   │   │   └── HistorySearchPopover.swift # Upward-anchored ⌃R reverse fuzzy command history search popover
│   │   │   └── Shell/
│   │   │       ├── ConchShellIntegration.swift # zsh/bash/fish staging, scrollback restore/cleanup & login-shell launch policy
│   │   │       ├── TerminalSearchBar.swift # Floating top-right ⌘F/⌘G/⌘⇧G Ghostty scrollback search pill (zero reflow)
│   │   │       ├── TerminalBlockExtractor.swift # Multi-block OSC/prompt parser & viewport alignment
│   │   │       ├── TerminalScrollbackCodec.swift # Pure ANSI scrollback sanitizer (SGR-preserving, line/byte capped)
│   │   │       └── LinkResolver.swift  # OSC 8 + Cmd+Click URL & file:line resolution
│   │   ├── Workspaces/
│   │   │   ├── WorkspaceSidebar.swift  # Sidebar UI, drag-to-reorder, context menu
│   │   │   ├── WorkspaceQuickSwitcher.swift # Centered ⌘P open & recent workspace switcher
│   │   │   ├── UnstagedChangesPopover.swift # Floating ⌘⇧U read-only unstaged changes launcher popover
│   │   │   ├── WorktreesOverlay.swift  # Floating ⌘⇧B Git worktrees browse/create/remove/prune overlay
│   │   │   ├── GitWorktreeModels.swift # Pure Git worktree models, porcelain-z parser, validator & matcher
│   │   │   ├── GitWorktreeService.swift # Off-MainActor Git worktree lifecycle runner (list/add/remove/prune)
│   │   │   ├── WorkspaceWatcher.swift  # Off-MainActor read-only FSEvents watcher actor
│   │   │   ├── GitStatusParsing.swift  # Pure git porcelain/numstat parsing & untracked line counter
│   │   │   └── GitSubprocessRunner.swift # Hardened read-only /usr/bin/git subprocess runner
│   │   ├── Tabs/
│   │   │   ├── TabBarView.swift        # Shrinking tabs, drag-to-reorder, inline rename, + button, ± N pill
│   │   │   ├── TabPillInteractionView.swift # Pointer & drag-reorder gesture host for individual tab pills
│   │   │   └── TabBarLayout.swift      # Pure tab-width & overflow layout calculator
│   │   ├── Settings/
│   │   │   ├── FixedPitchFontCatalog.swift # NSFontManager/CoreText fixed-pitch font discovery & menu builder
│   │   │   ├── SettingsView.swift      # Standalone ⌘, "Conch Settings" window
│   │   │   └── SettingsControls.swift  # Calm Monochrome dropdown, toggle & stepper primitives
│   │   └── Autocomplete/
│   │       ├── AutocompletePopover.swift # Upward-anchored SwiftUI autocomplete popover
│   │       ├── CompletionModels.swift  # Shell-aware CommandTokenizer & completion item types
│   │       ├── CompletionTextMatcher.swift # Fuzzy scoring, prefix matching & argument filtering
│   │       ├── CompletionEngine.swift  # Off-MainActor completion coordinator & ranking actor
│   │       └── CompletionEngine+Sources.swift # Multi-shell history, live pwd & bundled JSON spec loaders
│   ├── Components/                     # Shared UI primitives used by 2+ slices
│   │   ├── ConchTheme.swift            # Theme-synced ConchPalette (7 dark + 7 light — 14 presets), dimensions, sidebarAnimation curve
│   │   ├── ConfigWarningBanner.swift   # Non-blocking line-accurate TOML config diagnostics banner
│   │   ├── GitBranchGlyph.swift        # Crisp vector git-branch mark
│   │   ├── IconButton.swift            # Shared 24x24 hoverable SF Symbol button
│   │   ├── OverlayEscapeKeyMonitor.swift # Window-scoped local Esc keyDown monitor for read-only overlays
│   │   ├── OverlayTextField.swift      # Shared monochrome AppKit-backed single-line overlay search field
│   │   └── ShortcutCardOverlay.swift   # Read-only ⌘/ keyboard shortcuts overlay + shared ShortcutKeycap
│   └── Utilities/                      # Cross-cutting SwiftUI/AppKit helpers
│       ├── ActiveProcessGuard.swift    # Foreground process detection & close/quit confirmation guards
│       ├── DiagnosticsBuilder.swift    # Privacy-safe Help → Copy Diagnostics report generator
│       ├── EnvironmentDetector.swift   # One-time first-run editor & AI CLI auto-detection
│       ├── ExternalEditorLauncher.swift # Shared FileLocation + external editor CLI/NSWorkspace launcher
│       ├── ExternalFolderResolver.swift # Pure folder/package validation, pasteboard reader & FolderDropHandler
│       ├── GlobalHotKeyController.swift # Testable Carbon RegisterEventHotKey global hotkey lifecycle controller
│       ├── NotificationCoordinator.swift # Native macOS UNUserNotificationCenter alerts & cross-window click-to-focus
│       ├── PaneDragSession.swift       # Pure PaneDragSource & com.Verzional.Conch.pane-drag pasteboard helpers (zero Ghostty import)
│       ├── PathDisplayFormatter.swift  # Compact home-relative & truncated path display formatter
│       ├── ProcessLimits.swift         # Startup RLIMIT_NOFILE elevation above macOS GUI 256 default
│       ├── ReorderCalculator.swift     # Pure 1D direct-manipulation reorder math
│       ├── SecureKeyboardEntryController.swift # Refcount-balanced Carbon Secure Event Input lifecycle controller
│       ├── SystemAppearanceObserver.swift # Live NSApp.effectiveAppearance KVO observer for Follow System themes
│       ├── TitlebarDragRegion.swift    # Custom hidden-titlebar drag & double-click fill/zoom handler
│       ├── WindowBackgroundSync.swift  # Synchronizes NSWindow.backgroundColor & appearance with active theme
│       ├── WindowClassifier.swift      # Distinguishes terminal windows from Settings & Quick Terminal panels
│       └── WindowFullScreenReader.swift # Full-screen observer + ProMotion DirectScanoutGuardWindow
├── ConchTests/                         # Swift Testing unit tests (mirrored VSA layout)
│   ├── App/
│   ├── Components/
│   ├── Core/
│   ├── Features/
│   ├── Utilities/
│   └── Support/
│       ├── FirstRunTestSupport.swift   # First-run detection test helpers
│       └── TestFixtures.swift          # Shared temp-dir, isolated UserDefaults & waitUntil polling helpers
└── ConchUITests/                       # XCUITest launch & shortcut-card smoke tests
```

### Dependency Rules (Enforceable)

1. **`App/`** composes `Features/`, `Core/`, `Components/`, and `Utilities/`.
2. **`Core/`** owns shared domain models (`Workspace`, `TerminalTab`, `TerminalPane`, `SupportedShell`, `ConchConfig`) and `SQLiteSessionStore`; `Core/TerminalPane.swift` is the sole `Core/` model importing `GhosttyTerminal` (owning `TerminalViewState`).
3. **`Features/Terminal/`** is the **sole UI boundary** allowed to import `GhosttyTerminal` or use `@ObservedObject` for `TerminalViewState`, and depends one-way on `Features/Autocomplete/`. Other sibling feature slices do not cross-import each other; route shared state changes through `AppState` or `Core/`.
4. **`Components/`** and **`Utilities/`** contain shared, pure primitives and helpers with **zero imports** from `App/` or `Features/`. Only promote a view into `Components/` when 2+ slices use it.
5. **Background I/O** (`FSEvents`, `Process` calls for `git`, TOML file parsing, completion indexing) runs off `@MainActor` (in Swift `actor`s or detached `Task`s) and publishes plain value snapshots back to `@MainActor` models.

---

## 4. Critical Engineering Invariants

### 4.1 Persistent Multi-Workspace Surface Lifecycle

- `TerminalHostView` iterates over **all** `appState.workspaces` and **all** `workspace.tabs` inside a single `ZStack`—never `ForEach(activeWorkspace.tabs)`.
- Inactive tabs remain mounted with `.opacity(0)` and `.allowsHitTesting(false)`, and `TerminalLeafView` sets `state.isSurfaceVisible = false` so Ghostty pauses Metal rendering while keeping the underlying PTY, scrollback, and running processes alive.
- `TerminalSurfaceOptions` uses `.backend = .exec`, `workingDirectory = pane.lastWorkingDirectory ?? workspace.rootURL.path`, `waitAfterCommand = nil` (preset commands chain `; exec <shell> -l` so tabs stay alive in an interactive shell on exit/failure), and `resizeThrottleMilliseconds = 40` to prevent `SIGWINCH` storms during the 220ms sidebar slide animation.
- Shell integration & scrollback staging files live in `~/Library/Caches/com.Verzional.Conch/` (`0700` directory / `0600` file permissions). Both cold launch (`ConchApp.init()`) and `ConchAppDelegate.applicationWillTerminate` sweep temporary staged files via `ConchShellIntegration.cleanupTemporaryFileStaging()` and `ConchShellIntegration.cleanupStagedScrollbacks()`.
- Restored-scrollback bottom anchoring across `zsh`, `bash`, and `fish` accounts for 2D line wrapping and startup `SIGWINCH` reflow (tracking `blank_above` + ANSI-stripped line lengths and querying live `stty size` rather than a static line count or DSR `\e[6n`).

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

### 4.4 GhosttyTerminal 2.2+ Programmatic Input

- `GhosttyTerminal` 2.2 removed `sendText`. Use `sendKey(_:)` for keystrokes and `paste(text:)` for text insertion.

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
|   ✅   | Phase 2A–2B| `feat(splits/themes)` | `TerminalPane` / `TerminalSplitLayout` / `TerminalSplitContainerView` (`⌘D` / `⌘⇧D`), SQLite schema v4 (`split_layout`, `focused_pane_id`, `pane_scrollback`, `has_saved_session`), and 7 light theme presets (`conch-pearl`, `tomorrow-light`, `tokyo-night-day`, `catppuccin-latte`, `alucard`, `light-owl`, `gruvbox-light`) |
|   ✅   | Phase 2C–2E| `feat(macos/safety)`  | Dock drops, `open -a Conch <dir>`, **Finder → Services → Open in Conch**, empty launcher with recent workspaces, `ActiveProcessGuard`, `DiagnosticsBuilder`, `EnvironmentDetector`, and `⌘/` `ShortcutCardOverlay` |
|   ✅   | Phase 3–4D | `fix/refactor/docs`   | Security & permission hardening (`0700`/`0600`, read-only Git probes, link allowlist), dead-code/mutation pruning, 2D-reflow restored-scrollback anchoring (`zsh`/`bash`/`fish`), boundary cleanup, and `v1.0.0` launch readiness |
|   ✅   | Sprint A–B | `feat(controls/theme)`| `⌘K` clear scrollback, `⌘P` quick switcher, `⌘+`/`⌘-`/`⌘0` font zoom, `⌘⇧↩`/`⌘⌃=` split zoom & equalize, `⌘⇧,` live config reload, Follow System 7:7 theme pairing (`SystemAppearanceObserver`), and curated + user-installed fixed-pitch font catalog (`FixedPitchFontCatalog`) for `v1.0.0` |
