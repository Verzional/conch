# Conch Tasks & Build Board

> **Purpose:** Living Kanban board and granular execution checklist for **Conch** (macOS 15+, Swift 6, SwiftUI + `libghostty-spm`), taking the app from native PTY baseline to full daily-driver terminal.
> **Rule of Thumb:** Pull one atomic ticket at a time (`[ ]` -> `[~]` -> `[x]`), keep `Xcode ⌘B` green with zero Swift 6 concurrency warnings, and respect the VSA dependency rules in `docs/ARCHITECTURE.md`.

---

## Kanban Overview

| Phase       | Focus                                             | Status | Tasks | Exit Gate                                                               |
| :---------- | :------------------------------------------------ | :----- | :---: | :---------------------------------------------------------------------- |
| **Phase 0** | Foundation, Live PTY, Sidebar & VSA Baseline      | `DONE` | 5 / 5 | Live zsh PTY, persistent workspaces, animated sidebar & VSA green       |
| **Phase 1** | Shrinking Tab Bar, Shortcuts & Config             | `DONE` | 6 / 6 | `⌘T`/`⌘W`/`⌘1–9`/`⌃⇧1–9`, global config, & `⌘,` Settings work           |
| **Phase 2** | `Cmd + Click` Links & OSC 133 Block Copy          | `DONE` | 4 / 4 | `Cmd + Click` URL/file resolution & `⌘⇧C` block copy work               |
| **Phase 3** | Warp-Style Bottom Input Bar & Autocomplete        | `DONE` | 4 / 4 | Native multi-line bottom input bar + autocomplete auto-suppress on TUIs |
| **v0.2.0**  | SQLite Persistence, Global Presets & Tab UX       | `DONE` | 3 / 3 | SQLite session store, `conch spawn`, drag/key reorder & inline rename   |
| **Phase 4** | Git Workspace Watcher & Unstaged Popover          | `DONE` | 4 / 4 | Live sidebar `+N -M` deltas & `± N` (`⌘⇧U`) popover update cleanly      |
| **v1.0.0**  | Productization & Phase 4A–4D Launch Hardening     | `DONE` | 6 / 6 | Splits, multi-shell, 14 themes, security hardening, 2D reflow & `v1.0.0` readiness |
| **v1.0.0 Sprint A** | Native Terminal Controls (Clear, Zoom, Reload) | `DONE` | 4 / 4 | `⌘K` clear, `⌘P` switcher, `⌘+`/`⌘-`/`⌘0` font, `⌘⇧↩`/`⌘⌃=` splits, `⌘⇧,` reload |
| **v1.0.0 Sprint B** | Follow System Theme Mode & Fixed-Pitch Font Picker | `DONE` | 2 / 2 | Live 7:7 macOS Light ↔ Dark theme sync & `NSFontManager` fixed-pitch font picker |
| **v1.0.0 P1 Polish** | Terminal Context Menu & Secure Keyboard Entry | `DONE` | 2 / 2 | Native right-click terminal menu (`Shift` TUI bypass) & balanced Carbon Secure Keyboard Entry |
| **Post-1.0 P2** | Custom Themes, Visual Knobs, Shell Hardening, Ergonomics & Universal Binary | `DONE` | 5 / 5 | Custom themes, visual knobs, shell hardening, `copy_on_select`, `⌘⇧T`, `[keybindings]` & Universal `arm64`+`x86_64` |
| **Post-1.0 P3** | Git Worktrees (`⌘⇧B`), Quick Terminal & Split Drag-Drop | `DONE` | 3 / 3 | `WorktreesOverlay`, Drop-Down Quick Terminal, and Split Pane Drag-and-Drop |
| **Phase 5** | Mini Editor Drawer (CodeMirror 6)                 | `DROPPED` | — | Superseded by read-only `⌘⇧U` + external editor (`ADR-007`)           |

**Status Markers:** `[x]` Done · `[~]` In Progress · `[ ]` Todo · `[!]` Blocked

---

## Phase 0: Foundation, Live PTY, Sidebar & VSA Baseline (`DONE`)

Goal: Establish the native macOS Swift 6 + `libghostty-spm` (`2.2.20`) baseline, centralized `@Observable` state tree, persistent background PTYs, animated sidebar chrome, and VSA directory structure.

- [x] **P0-01 — Project Bootstrap & `libghostty-spm` Setup**
  - Create macOS 15+ Swift 6 Xcode project, disable App Sandbox, add `.gitignore`, link `Lakr233/libghostty-spm` (`2.2.20` `GhosttyTerminal`), and verify live `.exec` zsh PTY.

- [x] **P0-02 — Centralized `@Observable` Core Models (`Conch/Core/`, `Conch/App/AppState.swift`)**
  - Implement `Workspace`, `TerminalTab` (originally owning `@ObservationIgnored let terminalState = TerminalViewState()`—*superseded in Phase 2A / ADR-008 by `TerminalPane`*), and `AppState` with `UserDefaults` workspace path persistence (*migrated to SQLite in v0.2.0*).

- [x] **P0-03 — Persistent Multi-Workspace Terminal Host (`Conch/Features/Terminal/`)**
  - Isolate `@ObservedObject` inside `TerminalLeafView`, mount all workspaces/tabs in `TerminalHostView` with `isSurfaceVisible` toggling, configure 40ms resize throttle, and clean up temporary staged files on quit (originally `TerminalFileStaging.removeAllFiles()`—*superseded in Phase 4A by `ConchShellIntegration.cleanupTemporaryFileStaging()` and `cleanupStagedScrollbacks()`*).

- [x] **P0-04 — Hidden-Titlebar Chrome & Animated Sidebar (`Conch/Features/Workspaces/`, `Conch/Utilities/`)**
  - Build footerless `WorkspaceSidebar` (`NSOpenPanel` + context menu), `WindowFullScreenReader`, GPU-offset `[|` toggle synced with `ConchTheme.sidebarAnimation`, and `⌘B` shortcut.

- [x] **P0-05 — VSA Structure & Specifications (`docs/PRD.md`, `docs/ARCHITECTURE.md`, `docs/TASKS.md`)**
  - Adopt `App/`, `Core/`, `Features/`, `Components/`, and `Utilities/` layout, extract `IconButton`, and lock product + architecture specs outside the Xcode target.

---

## Phase 1: Shrinking Tab Bar, Shortcuts & Config (`DONE`)

Goal: Complete the daily-driver multi-tab workspace shell with content-hugging shrinking tabs, full keyboard navigation, `.conch.toml` auto-spawning, and minimal `⌘,` Settings.

- [x] **P1-01 — Shrinking Tab Bar (`Conch/Features/Tabs/TabBarView.swift`)**
  - Build content-hugging shrinkable tabs (initially `min-width: 84pt`, `max-width: 170pt`, and collapsed leading padding `108pt` windowed / `42pt` full screen—*later refined to `max-width: 144pt` and `119pt` / `51pt` in `ConchTheme`*) with `+` tucked immediately after the last tab.
  - Hide `⌘1–9` hint labels first when crowded; fall back to invisible horizontal scroll + right-edge fade mask only on `min-width` overflow (zero visible scrollbar).
  - Use monochrome tab icons (`sparkles`, `server.rack`, `terminal`); tint `ConchTheme.errorRose` only when `tab.hasError == true`.
  - Anchor far-right `± N` diff pill (hidden when `workspace.unstagedFileCount == 0`).

- [x] **P1-02 — Wire Tab Bar into Root Layout (`Conch/App/ContentView.swift`)**
  - Replace the top header placeholder with `TabBarView(appState: appState, isFullScreen: isFullScreen)`.

- [x] **P1-03 — Core Keyboard Shortcuts (`Conch/App/ConchApp.swift`)**
  - Bind `⌘T` (New Tab), `⌘W` (Close active tab without closing window), `⌘1`–`⌘9` (Select tab in active workspace), and `⌃⇧1`–`⌃⇧9` (Select workspace 1–9).

- [x] **P1-04 — Workspace Quick Switcher (`⌘P`, originally `⌘K`)**
  - Add minimal floating quick-switcher overlay to filter and jump between open and recent workspaces without leaving the keyboard (rebound to `⌘P` in Sprint A so `⌘K` serves Clear Screen & Scrollback).

- [x] **P1-05 — Global Config & `.conch.toml` Recipes (`Conch/Core/ConchConfig.swift`)**
  - Parse optional `~/.config/conch/config.toml` (font family/size, theme preset, default shell, external editor) and match Ghostty surface background to `conch-abyss` (`#161520`) by default.
  - Parse optional repo-root `.conch.toml` (`[[tabs]] name, kind, cmd`) to auto-spawn project tabs when adding/restoring a workspace.

- [x] **P1-06 — Minimal Settings Sheet (`Conch/Features/Settings/SettingsView.swift`)**
  - Bind `⌘,` via SwiftUI `Settings` scene / macOS menu bar (zero Settings button in sidebar) for font, theme preset, default shell, and external editor.
  - **Verify:** `⌘B` green, `⌘T`/`⌘W`/`⌘1–9`/`⌃⇧1–9`/`⌘,` all work, and `.conch.toml` spawns `Agent`, `Server`, `Shell` cleanly.

---

## Phase 2: `Cmd + Click` Links & OSC 133 Block Copy (`DONE`)

Goal: Unlock fast navigation from terminal output to browser/editor and one-keystroke command output copying via Ghostty's bundled shell integration.

- [x] **P2-01 — Link & File Path Resolver (`Conch/Features/Terminal/Shell/LinkResolver.swift`)**
  - Hook `TerminalViewState.onOpenURL` for native OSC 8 links.
  - Route `http(s)://...` to `NSWorkspace.shared.open`.
  - Resolve relative/absolute `path/to/file:line:col` against the tab's live working directory (OSC 7) and open in `config.externalEditor` (with safe Finder-reveal fallback for apps, packages, and executables).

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

- [x] **P3-01 — Native Bottom Input Bar (`Conch/Features/Terminal/Input/TerminalInputBar.swift`, `Conch/Resources/ShellIntegration/`)**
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
  - Add drag-to-reorder on sidebar workspace rows and tab pills (preserving `TitlebarDragRegion` on empty header space), inline tab renaming via double-click or context menu, persisted to SQLite (originally also included `⌘⇧←` / `⌘⇧→` active tab nudging—*later removed so `⌘⇧←` / `⌘⇧→` stay free for standard text selection*).

---

## Phase 4: Git Workspace Watcher & Unstaged Popover (`DONE`)

Goal: Detect disk edits made by Antigravity CLI or any tool in real time, surface line deltas in the sidebar, and expose a quick unstaged file list in the tab bar.

- [x] **P4-01 — `FSEvents` Watcher Actor (`Conch/Features/Workspaces/WorkspaceWatcher.swift`)**
  - Implement off-`@MainActor` Swift `actor` attaching an `FSEvents` stream per workspace root with debouncing and ignore filters (`.git/`, `node_modules/`, `DerivedData/`, `target/`, `dist/`).

- [x] **P4-02 — Background Git Status & Diff Engine (`WorkspaceWatcher.swift`)**
  - Run background `git rev-parse --abbrev-ref HEAD`, `git status --porcelain`, and `git diff --numstat`.
  - Publish `gitBranch`, `linesAdded`, `linesRemoved`, and unstaged file list back to `Workspace` on `@MainActor` (keep `gitBranch = nil` for non-Git directories so Line 2 stays omitted).

- [x] **P4-03 — Real Git Actions (`WorkspaceWatcher.swift`)**
  - Originally implemented `revertFile(path:)` and `stageFile(path:)`. **Pruned in Phase 4B**—Conch now keeps `WorkspaceWatcher` strictly read-only (`ADR-007`).

- [x] **P4-04 — Unstaged Changes Popover (`⌘⇧U`) (`Conch/Features/Workspaces/UnstagedChangesPopover.swift`, `Conch/Features/Tabs/TabBarView.swift`)**
  - Wire clicking the `± N` pill (or pressing `⌘⇧U`) to open a compact read-only _Unstaged Changes_ launcher popover listing modified files with per-file `+N -M` stats and click-to-open in `config.externalEditor`. Staging/revert methods were pruned in Phase 4B (read-only launcher only).
  - **Verify:** Editing a file in a tracked repo updates sidebar `+N -M` and `± N` pill within ~500ms without spiking CPU or stalling the terminal.

---

## v1.0.0 Baseline: Productization Phases 1–2 (`DONE`)

- [x] **Multi-Shell, Option-as-Alt & Config Diagnostics (Phase 1A–1C)**
  - Added `bash` / `fish` shell integration (+ graceful fallback), live `docked_input_bar` toggle, multi-shell history fallback, 10 autocomplete specs (`npm`, `bun`, `yarn` added), `option_as_alt` setting, and line-accurate config warning diagnostics (`ConfigWarningBanner`).
- [x] **Split Panes & Schema v4 Persistence (Phase 2A)**
  - Added `TerminalPane`, `TerminalSplitLayout`, `TerminalSplitContainerView`, pane-keyed `ActiveTerminalInputBridge`, `⌘D` / `⌘⇧D` / `⌘[` / `⌘]` / `⌘⌥←→↑↓` split commands, and SQLite schema v4 (`split_layout`, `focused_pane_id`, `pane_scrollback`, `has_saved_session`).
- [x] **Light Themes & Palette Appearance Sync (Phase 2B)**
  - Expanded theme lineup to 7 dark + 7 light presets (`conch-abyss` default, `ghostty-dark`, `tokyo-night`, `catppuccin-mocha`, `dracula`, `night-owl`, `gruvbox-dark`, `conch-pearl`, `tomorrow-light`, `tokyo-night-day`, `catppuccin-latte`, `alucard`, `light-owl`, `gruvbox-light`), grouped 7:7 in Settings, with live `NSWindow` appearance sync and adaptive overlay shadows/dimming (`unfocusedPaneScrim`).
- [x] **Safety Guards & Diagnostics (Phase 2D)**
  - Added `ActiveProcessGuard` close/quit confirmation sheets, `ConfigWarningBanner`, privacy-safe `DiagnosticsBuilder` (`Help → Copy Diagnostics`), `EnvironmentDetector`, and startup `RLIMIT_NOFILE` elevation.
- [x] **macOS Integration, Empty Launcher & `⌘/` Shortcut Card (Phase 2C / 2E)**
  - Added Dock drops, `open -a Conch`, **Finder → Services → Open in Conch** (`Info.plist`, `ExternalFolderResolver`, `ConchAppDelegate`), sidebar/canvas `.fileURL` drag-and-drop (drop outline scoped below `WORKSPACES`), grounded zero-workspace empty launcher with recent workspaces (`conch.recentWorkspacePaths`), and read-only `⌘/` `ShortcutCardOverlay` with shared `ShortcutKeycap`.
- [x] **Security Hardening, 2D Reflow & `v1.0.0` Launch Readiness (Phase 4A–4D)**
  - Enforced `0700`/`0600` permissions on SQLite and `~/Library/Caches/com.Verzional.Conch/` staging with cold-launch + quit cleanup, hardened read-only `/usr/bin/git` probes and link allowlist, pruned Git mutation actions (`P4-03`), standardized split-pane focus on `unfocusedPaneScrim` only, implemented 2D-reflow restored-scrollback bottom anchoring across `zsh`/`bash`/`fish`, and prepared `v1.0.0` for initial launch.

---

## v1.0.0 Sprint A: Native Terminal Controls (`DONE`)

- [x] **SA-01 — Clear Screen & Scrollback (`⌘K`) & Quick Switcher Rebind (`⌘P`)**
  - Rebound Workspace Quick Switcher to `⌘P` across menu commands, `TerminalHostShortcuts`, `ShortcutCardOverlay`, `EmptyTerminalLauncherView`, and docs. Wired `⌘K` to focused-pane Ghostty `clear_screen`, block hover + search reset, idle docked-mode bottom re-anchor (`zsh`/`bash`/`fish`), and primary-session SQLite scrollback deletion (leaving scratch windows non-writing).
- [x] **SA-02 — Live Font Size Zoom (`⌘+` / `⌘-` / `⌘0`)**
  - Added `adjustFontSize(by:)` (clamped `9...32`) and `resetFontSize()` (`13`) on `AppWindowCoordinator` with multi-window live broadcast, `config.toml` persistence, View menu bindings, and `TerminalHostShortcuts` routing.
- [x] **SA-03 — Split-Pane Zoom (`⌘⇧↩`) & Equalize (`⌘⌃=` + Double-Click Divider)**
  - Added ephemeral `TerminalTab.zoomedPaneID`, `TerminalSplitNode.equalizingRatios()`, auto-unzoom invariants, zero-teardown `TerminalSplitLayout` + `TerminalSplitContainerView` zoom rendering preserving flat `ForEach(tab.allPanes)` identity, and divider double-click reset to `0.5`.
- [x] **SA-04 — Live Config Reload (`⌘⇧,`)**
  - Added `AppWindowCoordinator.reloadConfigFromDisk()` resetting warning dismissal, resurfacing parse diagnostics in `ConfigWarningBanner`, and broadcasting live across open windows without overwriting `config.toml`.

---

## v1.0.0 Sprint B: Appearance & Font Personalization (`DONE`)

- [x] **SB-01 — Follow System Theme Mode (`follow_system_appearance`)**
  - Added bijective 7:7 dark ↔ light pairing helpers on `ConchThemePreset`, `follow_system_appearance` TOML parsing/serialization/diagnostics on `ConchConfig`, `@Observable` `SystemAppearanceObserver` tracking `NSApp.effectiveAppearance` without mutating global `NSApp.appearance`, live multi-window & Ghostty surface propagation (`AppWindowCoordinator`, `AppState.effectiveTheme`, `ContentView`, `TerminalSurfaceBootstrapper`, `TerminalLeafView`, `SettingsView`), and diagnostics reporting.
- [x] **SB-02 — Broader Fixed-Pitch Font Picker (`FixedPitchFontCatalog`)**
  - Replaced hardcoded 3-font list in Settings (`⌘,`) with `FixedPitchFontCatalog` (curated `JetBrains Mono` / `Menlo` / `Monaco` / `SF Mono` merged with user-installed `NSFontManager` `.fixedPitchFontMask` families excluding `/System/Library/Fonts/Supplemental` legacy fonts, hidden `.*` filtering, and uninstalled configured family preservation) and hardened `TerminalConfigAdapter.monospacedNSFont` family-name resolution while keeping `"SF Mono"` strictly on `NSFont.monospacedSystemFont`.

---

## v1.0.0 P1 Pre-Launch Polish (`DONE`)

- [x] **P1-A — Native Right-Click Terminal Context Menu (`TerminalContextMenu.swift`, `ConchTerminalView.swift`)**
  - Added pure testable `TerminalContextMenuBuilder` and native AppKit `NSMenu` (`Copy`, `Paste`, `Clear Screen & Scrollback`, `Find…`, `Split Right`, `Split Down`, `Close Split` / `Close Tab`) with unfocused split-pane focus, docked-input-aware paste, `ActiveProcessGuard` close routing, and `Shift + Right-Click` bypass for mouse-capturing TUIs.
- [x] **P1-B — Native Secure Keyboard Entry (`SecureKeyboardEntryController.swift`, `ConchApp.swift`, `DiagnosticsBuilder.swift`)**
  - Added `Conch → Secure Keyboard Entry` checkmark toggle backed by refcount-balanced Carbon `EnableSecureEventInput` / `DisableSecureEventInput` lifecycle management across activation, deactivation, and termination, persisted via `conch.secureKeyboardEntryEnabled` and reported in `Help → Copy Diagnostics`.

---

## Post-1.0 P2: Personalization (`DONE`)

- [x] **P2.1 — Custom User Themes (`~/.config/conch/themes/`)**
  - Added `CustomTheme`, `ResolvedConchTheme`, and `CustomThemeLoader` (`Conch/Core/CustomTheme.swift`) supporting Ghostty (`key = value`, `palette = N=#hex`) and Kitty (`key value`, `colorN #hex`) theme files (including dotfiles symlinks and `.theme`/`.conf`/`.toml` extension stripping), automatic Calm Monochrome `ConchPalette.derived(from:)` chrome derivation, `ConchConfig` parsing/serialization/diagnostics, `TerminalConfigAdapter` + `TerminalLeafView` live appearance updates, Settings picker integration, Diagnostics reporting, and live multi-window `⌘⇧,` reload.
- [x] **P2.2 — Power-User Visual Config Knobs (`ConchConfig`, `TerminalConfigAdapter`, `WindowBackgroundSync`, `SettingsView`)**
  - Added `cursor_style` (`block` / `bar` / `underline`), `cursor_blink`, `font_ligatures`, OpenType `font_features`, `line_height` (`0.8`–`2.0`), and optional subtle `background_opacity` (`0.5`–`1.0`) / behind-window `background_blur` to `config.toml`, live Ghostty surface & window chrome rendering (preserving the 100% opaque default path with zero vibrancy overhead), `⌘,` Settings controls, privacy-safe Diagnostics reporting, and unit tests.
- [x] **P2.3 — Real-World Dotfile & Shell Integration Hardening (`ConchShellIntegration`, `SupportedShell`, `ShellIntegration/*`)**
  - Hardened bundled `zsh`, `bash` (3.2 & 5.x), and `fish` integration against Powerlevel10k, Oh My Zsh, Starship, Atuin, direnv, and Nix shells (`emulate -L zsh` isolation, p10k instant-prompt & ZLE widget guards, Bash 5.1+ array `PROMPT_COMMAND` + `DEBUG` trap chaining + Classic `Ctrl+L` prompt redraw, Fish `fish_mode_prompt` wrapping & Nix `XDG_DATA_DIRS` preservation), enforced `0700` + symlink refusal on `baseCacheDirectory`, and safely quoted whitespace `default_shell` paths and Nix versioned shell binaries.
- [x] **P2.4 — Power-User Ergonomics (`copy_on_select`, Undo Close Tab/Split `⌘⇧T`, Configurable `[keybindings]`)**
  - Added `copy_on_select` (`copy-on-select = clipboard` / `false`) wired live through `ConchConfig`, `TerminalConfigAdapter`, `TerminalLeafView`, Settings → **General**, and Diagnostics.
  - Added ephemeral per-window `ClosedSessionStack` (capacity 10) in `ClosedSessionHistory.swift`, `TerminalSplitNode.parentSplitInfo(for:)` + `placeNewFirst` restoration, and `AppState.reopenLastClosedItem()` (`⌘⇧T`) restoring split panes in-place without tearing down sibling PTYs and closed multi-pane tabs at their original index without synchronous quit-style scrollback dumps (`LP-006`).
  - Added portable `Keybindings.swift` (`KeyModifierFlags`, `KeyIdentifier`, `KeyCombo`, `KeybindingAction`, `KeybindingMap`) with `[keybindings]` TOML parsing/diagnostics/serialization (`"none"` unbinding, reserved system/`⌃R` protection), dynamic routing in `TerminalHostShortcuts` / `ConchTerminalView` / `CommandInputTextView` (`LP-001`), live SwiftUI `ConchCommands`, dynamic `ShortcutCardOverlay` (`⌘/`), and a new **Shortcuts** recorder pane in `⌘,` Settings (`LP-002`/`LP-007` safe, zero extra `NSTextView`s).
- [x] **P2.5 — Universal Binary (`arm64` + `x86_64`)**
  - Updated Release packaging (`scripts/package.sh`) to build universal `arm64 x86_64` macOS binaries (`-destination 'generic/platform=macOS'`, `ARCHS="arm64 x86_64"`, `ONLY_ACTIVE_ARCH=NO`) with strict post-build `lipo -archs` verification on `Conch` and `Sparkle.framework`, removed the `arm64`-only Homebrew Cask restriction in `scripts/release.sh`, and synced universal platform claims across living docs.

---

## Post-1.0 P3: Parallel Agent Workflows & Ergonomics (`DONE`)

- [x] **P3.1 — Dedicated Git Worktree UI (`⌘⇧B`)**
  - Added pure Foundation-only `GitWorktreeModels.swift` (models, `git worktree list --porcelain -z` parser, branch/destination validator, fuzzy matcher) and stateless off-`@MainActor` `GitWorktreeService.swift` (`list`, `listLocalBranches`, `--`-guarded `add`, strictly non-forced `remove`, `prune`) while keeping `WorkspaceWatcher.swift` read-only (`ADR-007`, `ADR-012`).
  - Added `WorktreesOverlay.swift` (`10pt` opaque Calm Monochrome floating card with browse/filter/open, inline new/existing branch creation with sibling destination suggestion and window-anchored `NSOpenPanel`, safe removal with `ActiveProcessGuard` via `AppWindowCoordinator`, and stale-worktree pruning) plus `⌘⇧B` (`toggle_worktrees`), sidebar context menu entry, `Workspaces` menu item, and `⌘/` Shortcut Card entry.
- [x] **P3.2a — Global Drop-Down Quick Terminal (`GlobalHotKeyController`, `QuickTerminalController`)**
  - Added `KeyIdentifier.grave` (backtick) + pure Carbon virtual-key/modifier mapping in `Keybindings.swift`, `quick_terminal_*` config schema (`quick_terminal_hotkey`, `quick_terminal_position`, `quick_terminal_size`, `quick_terminal_autohide`) in `ConchConfig.swift`, testable Carbon `GlobalHotKeyController` in `Utilities/`, and lazy non-persisted drop-down `QuickTerminalPanel` + `QuickTerminalController` in `App/` with Space-preserving `.canJoinAllSpaces` + `.fullScreenAuxiliary`, Metal pause when hidden, `Window → Toggle Quick Terminal`, Settings → **General** `QUICK TERMINAL` controls, `⌘/` Shortcut Card entry, and Diagnostics reporting (`ADR-013`).
- [x] **P3.2b — Split Pane Drag-and-Drop**
  - Added container-isolated zero-teardown Ghostty surface reparenting (`PersistentTerminalSurfaceHost.swift`, `TerminalPane.retainedPlatformView`, mount-token guarded `TerminalLeafView`), pure `TerminalSplitNode` move/swap/insert operations and `SplitPaneDropGeometry` 5-zone hit-testing, coordinator-scoped cross-tab/cross-window drag sessions (`PaneDragSession.swift`, `AppWindowCoordinator.movePane` / `extractPaneToNewTab`, `WindowSession.inputBridge`), hover-only top-center drag handle + Calm Monochrome 5-zone drop preview (`SplitPaneDragAndDrop.swift`), `350ms` spring-loaded tab-bar switching & drop-to-new-tab (`TabBarView.swift`), `"Move Pane to New Tab"` split context menu entry, Quick Terminal isolation, and unit + live-PTY reparenting tests (`ADR-014`).

---

## Phase 5: Mini Editor Drawer (Vite + CodeMirror 6) (`DROPPED`)

**Dropped** — superseded by the read-only `⌘⇧U` Unstaged Changes launcher opening files in `config.externalEditor` (`ADR-007` in `docs/DECISIONS.md`). Conch remains a pure native Swift/`libghostty` terminal with zero bundled Node/Vite/CodeMirror 6 runtime and no destructive Git mutation commands.
