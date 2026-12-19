# Conch Tasks & Build Board

> **Purpose:** Living Kanban board and granular execution checklist for **Conch** (macOS 15+, Swift 6, SwiftUI + `libghostty-spm`), taking the app from native PTY baseline to full daily-driver terminal.
> **Rule of Thumb:** Pull one atomic ticket at a time (`[ ]` -> `[~]` -> `[x]`), keep `Xcode ⌘B` green with zero Swift 6 concurrency warnings, and respect the VSA dependency rules in `docs/ARCHITECTURE.md`.

---

## Kanban Overview

| Phase       | Focus                                             | Status | Tasks | Exit Gate                                                               |
| :---------- | :------------------------------------------------ | :----- | :---: | :---------------------------------------------------------------------- |
| **Phase 0** | Foundation, Live PTY, Sidebar & VSA Baseline      | `DONE` | 5 / 5 | Live zsh PTY, persistent workspaces, animated sidebar & VSA green       |
| **Phase 1** | Shrinking Tab Bar, Shortcuts & Config             | `DONE` | 6 / 6 | `⌘T`/`⌘W`/`⌘1–9`/`⌘⌥1–9`, global config, & `⌘,` Settings work           |
| **Phase 2** | `Cmd + Click` Links & OSC 133 Block Copy          | `DONE` | 4 / 4 | `Cmd + Click` URL/file resolution & `⌘⇧C` block copy work               |
| **Phase 3** | Warp-Style Bottom Input Bar & Autocomplete        | `DONE` | 4 / 4 | Native multi-line bottom input bar + autocomplete auto-suppress on TUIs |
| **v0.2.0**  | SQLite Persistence, Global Presets & Tab UX       | `DONE` | 3 / 3 | SQLite session store, `conch spawn`, drag/key reorder & inline rename   |
| **Phase 4** | Git Workspace Watcher & Unstaged Popover          | `DONE` | 4 / 4 | Live sidebar `+N -M` deltas & `± N` (`⌘⇧U`) popover update cleanly      |
| **v1.0.0**  | Productization (Splits, Multi-Shell, Light, Safety) | `DONE` | 5 / 5 | All shipped Phases 0–4 + Productization Phases 1–2 in `v1.0.0` baseline |
| **Phase 5** | Post-v1.0.0: Mini Editor Drawer (CodeMirror 6)    | `TODO` | 0 / 5 | Floating `WKWebView` diff drawer opens with zero PTY reflow             |

**Status Markers:** `[x]` Done · `[~]` In Progress · `[ ]` Todo · `[!]` Blocked

---

## Phase 0: Foundation, Live PTY, Sidebar & VSA Baseline (`DONE`)

Goal: Establish the native macOS Swift 6 + `libghostty-spm` (`2.2.20`) baseline, centralized `@Observable` state tree, persistent background PTYs, animated sidebar chrome, and VSA directory structure.

- [x] **P0-01 — Project Bootstrap & `libghostty-spm` Setup**
  - Create macOS 15+ Swift 6 Xcode project, disable App Sandbox, add `.gitignore`, link `Lakr233/libghostty-spm` (`2.2.20` `GhosttyTerminal`), and verify live `.exec` zsh PTY.

- [x] **P0-02 — Centralized `@Observable` Core Models (`Conch/Core/`, `Conch/App/AppState.swift`)**
  - Implement `Workspace`, `TerminalTab` (with `@ObservationIgnored let terminalState = TerminalViewState()`), and `AppState` with `UserDefaults` workspace path persistence.

- [x] **P0-03 — Persistent Multi-Workspace Terminal Host (`Conch/Features/Terminal/`)**
  - Isolate `@ObservedObject` inside `TerminalLeafView`, mount all workspaces/tabs in `TerminalHostView` with `isSurfaceVisible` toggling, configure 40ms resize throttle, and clean up `TerminalFileStaging.removeAllFiles()` on quit.

- [x] **P0-04 — Hidden-Titlebar Chrome & Animated Sidebar (`Conch/Features/Workspaces/`, `Conch/Utilities/`)**
  - Build footerless `WorkspaceSidebar` (`NSOpenPanel` + context menu), `WindowFullScreenReader`, GPU-offset `[|` toggle synced with `ConchTheme.sidebarAnimation`, and `⌘B` shortcut.

- [x] **P0-05 — VSA Structure & Specifications (`docs/PRD.md`, `docs/ARCHITECTURE.md`, `docs/TASKS.md`)**
  - Adopt `App/`, `Core/`, `Features/`, `Components/`, and `Utilities/` layout, extract `IconButton`, and lock product + architecture specs outside the Xcode target.

---

## Phase 1: Shrinking Tab Bar, Shortcuts & Config (`DONE`)

Goal: Complete the daily-driver multi-tab workspace shell with content-hugging shrinking tabs, full keyboard navigation, `.conch.toml` auto-spawning, and minimal `⌘,` Settings.

- [x] **P1-01 — Shrinking Tab Bar (`Conch/Features/Tabs/TabBarView.swift`)**
  - Build content-hugging shrinkable tabs (`min-width: 84pt`, `max-width: 170pt`) with `+` tucked immediately after the last tab.
  - Shift leading padding cleanly when sidebar is collapsed (`108pt` windowed, `42pt` full screen).
  - Hide `⌘1–9` hint labels first when crowded; fall back to invisible horizontal scroll + right-edge fade mask only on `min-width` overflow (zero visible scrollbar).
  - Use monochrome tab icons (`sparkles`, `server.rack`, `terminal`); tint `ConchTheme.errorRose` only when `tab.hasError == true`.
  - Anchor far-right `± N` diff pill (hidden when `workspace.unstagedFileCount == 0`).

- [x] **P1-02 — Wire Tab Bar into Root Layout (`Conch/App/ContentView.swift`)**
  - Replace the top header placeholder with `TabBarView(appState: appState, isFullScreen: isFullScreen)`.

- [x] **P1-03 — Core Keyboard Shortcuts (`Conch/App/ConchApp.swift`)**
  - Bind `⌘T` (New Tab), `⌘W` (Close active tab without closing window), `⌘1`–`⌘9` (Select tab in active workspace), and `⌘⌥1`–`⌘⌥9` (Select workspace 1–9).

- [x] **P1-04 — Workspace Quick Switcher (`⌘K`)**
  - Add minimal floating `⌘K` overlay to filter and jump between open workspaces without leaving the keyboard.

- [x] **P1-05 — Global Config & `.conch.toml` Recipes (`Conch/Core/ConchConfig.swift`)**
  - Parse optional `~/.config/conch/config.toml` (font family/size, theme preset, default shell, external editor) and match Ghostty surface background to `#111216` by default.
  - Parse optional repo-root `.conch.toml` (`[[tabs]] name, kind, cmd`) to auto-spawn project tabs when adding/restoring a workspace.

- [x] **P1-06 — Minimal Settings Sheet (`Conch/Features/Settings/SettingsView.swift`)**
  - Bind `⌘,` via SwiftUI `Settings` scene / macOS menu bar (zero Settings button in sidebar) for font, theme preset, default shell, and external editor.
  - **Verify:** `⌘B` green, `⌘T`/`⌘W`/`⌘1–9`/`⌘⌥1–9`/`⌘,` all work, and `.conch.toml` spawns `Agent`, `Server`, `Shell` cleanly.

---

## Phase 2: `Cmd + Click` Links & OSC 133 Block Copy (`DONE`)

Goal: Unlock fast navigation from terminal output to browser/editor and one-keystroke command output copying via Ghostty's bundled shell integration.

- [x] **P2-01 — Link & File Path Resolver (`Conch/Features/Terminal/LinkResolver.swift`)**
  - Hook `TerminalViewState.onOpenURL` for native OSC 8 links.
  - Route `http(s)://...` to `NSWorkspace.shared.open`.
  - Resolve relative/absolute `path/to/file:line:col` against the tab's live working directory (OSC 7) and route to `MiniEditorDrawer` (with external editor fallback until Phase 5).

- [x] **P2-02 — Calm `Cmd`-Hold Affordance**
  - Ensure URLs and file paths render as plain, un-underlined text by default and only reveal underlines/pointer affordances while `⌘` is held and hovered.

- [x] **P2-03 — OSC 133 Block Copy (`⌘⇧C`)**
  - Wire `⌘⇧C` to copy the output of the latest command block to `NSPasteboard` using `GhosttyTerminal`'s bundled OSC 133 shell integration (verify exact 2.2 block text extraction API).
  - Add subtle hover pill (`Copy Cmd` / `Copy Output`) if surface geometry allows clean anchoring.

- [x] **P2-04 — Phase 2 Gatekeeper Check**
  - **Verify:** `Cmd + Click` opens `http://localhost:3000` in browser, resolves relative stack traces against live `pwd`, and `⌘⇧C` copies clean command output without prompt chrome.

---

## Phase 3: Warp-Style Native Bottom Input Bar & Autocomplete (`DONE`)

Goal: Layer on a dedicated native bottom input bar docked beneath `TerminalSurfaceView` and an upward-anchored autocomplete popover that auto-suppresses on interactive TUIs and `Agent` / `Server` tabs.

- [x] **P3-01 — Native Bottom Input Bar (`Conch/Features/Terminal/TerminalInputBar.swift`, `Conch/Resources/ShellIntegration/`)**
  - Dock a native AppKit-backed input bar beneath `TerminalSurfaceView` separated by a 1pt `ConchTheme.hairline`, showing the active folder/cwd + `›` chevron and monospaced command input in `ConchTheme` calm monochrome styling.
  - Submit commands to the live PTY via `GhosttyTerminal` 2.2's `paste(text:)` + `sendKey(_:)`, backed by bundled zero-config zsh integration (`ZDOTDIR` staging, bottom-up anchor, per-tab boot veil, and `<zsh> -l` launch).

- [x] **P3-02 — TUI & Tab-Kind Auto-Suppression (`TerminalInputBar.swift`, `TerminalLeafView.swift`)**
  - Automatically hand off / hide into raw PTY passthrough after a 150ms command-active grace period (or immediately for known interactive TUIs like `antigravity`, `agy`, `vim`, `htop`, `fzf`), restore on OSC 133 completion, and keep hidden on `Agent` / `Server` tabs.

- [x] **P3-03 — Completion Engine (`Conch/Features/Autocomplete/CompletionEngine.swift`)**
  - Build off-`@MainActor` actor merging `~/.zsh_history`, local filesystem paths relative to live `pwd`, and curated `withfig/autocomplete` JSON specs (`git`, `pnpm`, `go`, `cargo`, `docker`, `gh`, `antigravity`).

- [x] **P3-04 — Upward Autocomplete Popover (`Conch/Features/Autocomplete/AutocompletePopover.swift`)**
  - Build upward-anchored autocomplete popover above the input bar with `↑`/`↓` navigation, `Tab`/`Enter` acceptance, and `Esc` dismissal.
  - **Verify:** Normal shell commands submit cleanly from the bottom input bar while `vim`/`htop`/`antigravity` run in full-screen raw passthrough with zero interference.

---

## v0.2.0: Session & Workspace Polish (`DONE`)

Goal: Upgrade session persistence from `UserDefaults` to SQLite, retire per-repo `.conch.toml` in favor of global presets + `conch spawn`, and add workspace/tab reordering and inline tab renaming.

- [x] **V2-01 — Off-`@MainActor` SQLite Session Store (`Conch/Core/SQLiteSessionStore.swift`)**
  - Persist workspaces, sort order, tabs (`name`, `kind`, `initial_command`, `last_cwd`, `sort_order`), active selections, and per-tab/workspace command history in `~/Library/Application Support/Conch/conch.sqlite` (WAL mode) with one-time `UserDefaults` migration.

- [x] **V2-02 — Global Presets & `conch spawn [preset]` (`ConchConfig.swift`, `AppState.swift`, `ConchShellIntegration.swift`)**
  - Retire per-repo `.conch.toml` auto-spawning; auto-materialize `[[presets.default.tabs]]` in `~/.config/conch/config.toml`, live-reload presets on `conch spawn [preset]`, and chain `; exec <shell> -l` so preset tabs drop into a live shell on exit/failure.

- [x] **V2-03 — Workspace & Tab Reordering + Inline Tab Renaming (`WorkspaceSidebar.swift`, `TabBarView.swift`, `ConchApp.swift`)**
  - Add drag-to-reorder on sidebar workspace rows and tab pills (preserving `TitlebarDragRegion` on empty header space), `⌘⇧←` / `⌘⇧→` active tab nudging, and inline tab renaming via double-click or context menu, persisted to SQLite.

---

## Phase 4: Git Workspace Watcher & Unstaged Popover (`DONE`)

Goal: Detect disk edits made by Antigravity CLI or any tool in real time, surface line deltas in the sidebar, and expose a quick unstaged file list in the tab bar.

- [x] **P4-01 — `FSEvents` Watcher Actor (`Conch/Features/Workspaces/WorkspaceWatcher.swift`)**
  - Implement off-`@MainActor` Swift `actor` attaching an `FSEvents` stream per workspace root with debouncing and ignore filters (`.git/`, `node_modules/`, `DerivedData/`, `target/`, `dist/`).

- [x] **P4-02 — Background Git Status & Diff Engine (`WorkspaceWatcher.swift`)**
  - Run background `git rev-parse --abbrev-ref HEAD`, `git status --porcelain`, and `git diff --numstat`.
  - Publish `gitBranch`, `linesAdded`, `linesRemoved`, and unstaged file list back to `Workspace` on `@MainActor` (keep `gitBranch = nil` for non-Git directories so Line 2 stays omitted).

- [x] **P4-03 — Real Git Actions (`WorkspaceWatcher.swift`)**
  - Implement `revertFile(path:)` (`git checkout -- <file>`) and `stageFile(path:)` (`git add <file>`) with automatic watcher refresh.

- [x] **P4-04 — Unstaged Changes Popover (`⌘⇧U`) (`Conch/Features/Workspaces/UnstagedChangesPopover.swift`, `Conch/Features/Tabs/TabBarView.swift`)**
  - Wire clicking the `± N` pill (or pressing `⌘⇧U`) to open a compact read-only _Unstaged Changes_ launcher popover listing modified files with per-file `+N -M` stats and click-to-open in `config.externalEditor` (ready to swap to `MiniEditorDrawer` in Phase 5; underlying `WorkspaceWatcher` Stage/Revert methods remain reserved for Phase 5).
  - **Verify:** Editing a file in a tracked repo updates sidebar `+N -M` and `± N` pill within ~500ms without spiking CPU or stalling the terminal.

---

## v1.0.0 Baseline: Productization Phases 1–2 (`DONE`)

- [x] **Multi-Shell, Option-as-Alt & Config Diagnostics (Phase 1A–1C)**
  - Added `bash` / `fish` shell integration (+ graceful fallback), live `docked_input_bar` toggle, multi-shell history fallback, 10 autocomplete specs (`npm`, `bun`, `yarn` added), `option_as_alt` setting, and line-accurate config warning diagnostics (`ConfigWarningBanner`).
- [x] **Split Panes & Schema v4 Persistence (Phase 2A)**
  - Added `TerminalPane`, `TerminalSplitLayout`, `TerminalSplitContainerView`, pane-keyed `ActiveTerminalInputBridge`, `⌘D` / `⌘⇧D` / `⌘[` / `⌘]` / `⌘⌥←→↑↓` split commands, and SQLite schema v4 (`split_layout`, `focused_pane_id`, `pane_scrollback`, `has_saved_session`).
- [x] **Light Themes & Palette Appearance Sync (Phase 2B)**
  - Expanded theme lineup to 7 dark + 7 light presets (`conch-abyss` default, `ghostty-dark`, `tokyo-night`, `catppuccin-mocha`, `dracula`, `night-owl`, `gruvbox-dark`, `conch-pearl`, `tomorrow-light`, `tokyo-night-day`, `catppuccin-latte`, `alucard`, `light-owl`, `gruvbox-light`), grouped 7:7 in Settings, with live `NSWindow` appearance sync and adaptive overlay shadows/dimming (`unfocusedPaneScrim`, `focusedPaneAccent`).
- [x] **Safety Guards & Diagnostics (Phase 2D)**
  - Added `ActiveProcessGuard` close/quit confirmation sheets, `ConfigWarningBanner`, privacy-safe `DiagnosticsBuilder` (`Help → Copy Diagnostics`), `EnvironmentDetector`, and startup `RLIMIT_NOFILE` elevation.
- [x] **macOS Integration, Empty Launcher & `⌘/` Shortcut Card (Phase 2C / 2E)**
  - Added Dock drop, Finder **Open With → Conch**, Finder **Services → Open in Conch** (`Info.plist`, `ExternalFolderResolver`, `ConchAppDelegate`), sidebar/canvas `.fileURL` drag-and-drop (drop outline scoped below `WORKSPACES`), grounded zero-workspace empty launcher with recent workspaces (`conch.recentWorkspacePaths`), and read-only `⌘/` `ShortcutCardOverlay` with shared `ShortcutKeycap`.

---

## Post-v1.0.0 — Phase 5: Mini Editor Drawer (Vite + CodeMirror 6) (`TODO`)

Goal: Ship the floating, zero-reflow CodeMirror 6 diff & edit drawer powered by a clean standalone Vite + TypeScript bundle inside a persistent `WKWebView`.

- [ ] **P5-01 — Clean `mini-editor/` Bundle (`mini-editor/`)**
  - Scaffold Vite + TypeScript + CodeMirror 6 (`@codemirror/merge` unified diff view) outside the Xcode source tree.
  - Match Conch `#111216` dark theme, add `Diff | Edit` mode toggle, line-wrap toggle, and changed-file sub-tabs.

- [ ] **P5-02 — Typed WebView Bridge (`Conch/Features/DiffDrawer/EditorWebBridge.swift`)**
  - Implement `WKScriptMessageHandler` bridging `openDiff(path, original, modified, line)` (Swift -> JS) and `saveFile(path, content)`, `revertFile(path)`, `stageFile(path)` (JS -> Swift).

- [ ] **P5-03 — Floating `MiniEditorDrawer` (`Conch/Features/DiffDrawer/MiniEditorDrawer.swift`)**
  - Mount inside a right-side `ZStack` overlay (~55% width, subtle left shadow, `Esc` to close) so opening/closing **never** triggers a PTY `SIGWINCH` resize.
  - Keep the `WKWebView` warm in memory across open/close cycles.

- [ ] **P5-04 — Real Disk & Git Footer Semantics**
  - Wire `Revert` (`git checkout --`), `Stage` (`git add`), and `Save ⌘S` (disabled/dimmed unless unsaved manual edits exist in `Edit` mode).

- [ ] **P5-05 — Focus Hygiene & Phase 5 Gatekeeper**
  - **Verify:** `⌘S`, `Esc`, and text selection inside `WKWebView` work cleanly without fighting Ghostty's responder chain, and opening/closing the drawer causes zero terminal reflow.
