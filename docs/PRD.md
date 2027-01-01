# Conch — Product Requirements Document (PRD)

## 1. Overview & Problem Statement

**Conch** is a native macOS developer terminal built around **persistent project workspaces** (Workspace Sidebar + Horizontal Tab Bar).

Modern polyglot workflows (Next.js/TS, Go, Tauri, Rust) routinely require 2–3 concurrent terminal sessions per project—typically an **AI CLI Agent** (e.g., Antigravity CLI), a **Dev Server**, and a **Command Shell** (`git`, `pnpm`, `go`). Standard terminals treat project grouping as an afterthought, forcing developers into `tmux` keybindings, sprawling config files, or messy window juggling.

Conch delivers **Ghostty-level rendering fluidity** tailored specifically to this multi-tab, persistent project workspace workflow—with zero visual clutter and no bloated configuration.

---

## 2. Target Platform & Principles

- **Platform:** macOS 15+ (Universal — Apple Silicon & Intel, native SwiftUI + AppKit + Metal via `libghostty-spm`).
- **Design Philosophy:**
  - **Calm Monochrome:** Deep charcoal canvas, hairline borders, zero gratuitous color. Color is reserved strictly for errors (muted rose) and git diff deltas (muted green/red).
  - **Zero Chrome Bloat:** No app title text, no sidebar footer, no redundant badges, no visible tab scrollbars.
  - **Keyboard-First:** Every workspace, tab, drawer, and copy action is reachable without leaving the keyboard.
  - **Minimal Config:** Works out of the box with automatic SQLite session persistence; lightweight global TOML (`~/.config/conch/config.toml`) for preferences and named `conch spawn` tab presets.

---

## 3. Visual & Layout Specification (Locked)

### 3.1 Color & Typography Tokens

All 14 built-in theme-synced palettes (7 dark: `conch-abyss`, `ghostty-dark`, `tokyo-night`, `catppuccin-mocha`, `dracula`, `night-owl`, `gruvbox-dark`; 7 light: `conch-pearl`, `tomorrow-light`, `tokyo-night-day`, `catppuccin-latte`, `alucard`, `light-owl`, `gruvbox-light`) plus user-provided Ghostty/Kitty custom themes in `~/.config/conch/themes/` (via `ConchPalette.derived(from:)`) are defined in `ConchPalette`—see `DESIGN.md` for the full light and dark token spec. Default dark (`conch-abyss`) values:

| Token                   | Value                                     | Usage                                       |
| :---------------------- | :---------------------------------------- | :------------------------------------------ |
| `canvas`                | `#161520`                                 | Main terminal & tab bar background          |
| `sidebar`               | `#111019`                                 | Workspace sidebar background                |
| `hairline`              | `rgba(212, 208, 236, 0.085)`              | 1pt structural dividers & active tab border |
| `activeRow`             | `rgba(207, 201, 237, 0.08)`               | Selected workspace / active tab pill        |
| `hoverRow`              | `rgba(207, 201, 237, 0.045)`              | Hover highlight                             |
| `errorRose`             | `#F46A9B`                                 | Error state tint on folder/tab icons ONLY   |
| `diffGreen` / `diffRed` | `#7CE0B8` / `#F46A9B` (95%, theme-synced via `ConchPalette`) | Git line deltas (`+N -M`) |
| Typography              | Monospaced (`SF Mono` default + installed fixed-pitch fonts) | Workspace names, branches, tabs, terminal |

### 3.2 Window Chrome

- `.windowStyle(.hiddenTitleBar)` with **zero "Conch" title text** anywhere in the window.
- Unified **32pt** top header strip extending behind the macOS traffic lights.
- Single persistent sidebar toggle button (`sidebar.left`) anchored in the top-leading overlay:
  - **Expanded:** Aligned directly above the `+` button (`sidebarWidth - 14 - 24`).
  - **Collapsed (Windowed):** Glides smoothly to `78pt` (beside the green traffic light, with a subtle vertical divider).
  - **Collapsed (Full Screen):** Glides smoothly to `10pt` (far-left edge, since traffic lights hide).

### 3.3 Workspace Sidebar (Left, 224pt)

- Collapsible via `⌘B` or `[|` button with a smooth, zero-bounce `.snappy(duration: 0.22)` slide transition (no text squish, no flicker).
- **Zero bottom footer** (no Settings button; Settings is accessed strictly via `⌘,` or the macOS menu bar).
- **Section Header:** `WORKSPACES` label (no count) + `+` button (opens `NSOpenPanel` to add a project directory).
- **Workspace Rows:**
  - **Line 1:** Monochrome folder icon + directory name (`lastPathComponent`). No status dots, no green folders, no left accent bars. Tint the folder icon muted rose **only** when a tab inside that workspace has an error.
  - **Line 2 (Git repositories only):** Muted branch (`⎇ main`) on the left + line diff delta (`+18 -6`) on the right. Omit Line 2 completely with zero empty gap for non-Git directories.
  - **Reordering & Context Menu:** Drag-to-reorder workspace rows (persisted in SQLite). Context menu: _Reveal in Finder_, _Remove Workspace_. Removing the last workspace transitions cleanly into the zero-workspace empty launcher with recent workspaces (`conch.recentWorkspacePaths`) and drag-and-drop targets below `WORKSPACES`.

### 3.4 Horizontal Tab Bar (Top, 32pt, Scoped to Active Workspace)

- Switching workspaces swaps the visible tab bar while keeping all background tabs and PTYs alive.
- **Collapsed Sidebar Clearance:** Shifts cleanly right of the traffic lights + `[|` button (`119pt` windowed, `51pt` full screen).
- **Shrinking Tabs:**
  - Tabs expand up to `max-width: 144pt` and shrink down to `min-width: 84pt` as space tightens, with icon + title on the left, `⌘1–9` / hover `×` flush on the right, and the `+` button tucked immediately after the last tab.
  - **Reordering & Renaming:** Drag-to-reorder directly on tab pills (leaving empty header space free for window dragging), switch tabs with `⌘⇧[` / `⌘⇧]` or `⌘1–9`, and rename any tab inline via double-click or the _Rename Tab_ context menu item.
  - **Zero visible scrollbar.** When space gets tight, hide `⌘1–9` hint labels first to preserve tab names (shortcuts remain active). Only if tabs overflow `min-width`, allow silent horizontal scrolling with a subtle right-edge fade mask.
  - Monochrome tab icons (`sparkles` for Agent, `server.rack` for Server, `terminal` for Shell); tint muted rose **only** on error.
- **Far Right Diff Pill:**
  - Single minimal `± N` pill showing **unstaged file count ONLY** (no duplicate `+N -M` line counts; hidden when count is `0`).
  - Clicking opens a compact read-only _Unstaged Changes_ launcher popover (`⌘⇧U`) listing modified files with per-file `+N -M` stats; clicking a file opens it in `config.externalEditor`.

---

## 4. Core Features

### 4.1 Persistent Multi-Workspace Terminal Engine & Split Panes

- Powered by `GhosttyTerminal` (`Lakr233/libghostty-spm`, `.exec` backend) for native Metal rendering, CoreText font shaping, and bundled zero-config `zsh` / `bash` / `fish` shell integration (OSC 7 & OSC 133), with graceful fallback for other shells.
- Each `TerminalTab` owns a recursive `TerminalSplitNode` layout tree of `TerminalPane` instances (`⌘D` split right, `⌘⇧D` split down, `⌘[` / `⌘]` previous/next split, `⌘⌥←↑↓→` directional focus, `⌘⇧↩` zero-teardown split zoom, `⌘⌃=` / divider double-click equalize), rendered via `TerminalSplitContainerView`.
- **Zero-Teardown Split Pane Drag-and-Drop:** Eligible split panes expose a subtle, hover-only top-center drag handle (zero permanent pane titlebars or reserved height) to rearrange or swap live panes across 5 drop zones (`.left`, `.right`, `.top`, `.bottom`, `.center`) within a tab, move or swap across tabs with `350ms` spring-loaded tab-bar switching, drop onto the tab bar (or right-click → **Move Pane to New Tab**) to extract a live pane into its own tab, and transfer live panes across regular Conch windows (`⌘N`) without tearing down PTYs or scrollback (`QuickTerminalPanel` remains isolated).
- Background tabs and inactive workspaces remain alive in memory with rendering paused (`isSurfaceVisible = false`) so dev servers and AI agents never die on switch.

### 4.2 Cmd + Click Navigation

- URLs and file paths remain **plain, un-underlined text** by default to keep terminal output calm.
- Holding `⌘` and hovering reveals underlines and pointer affordances:
  - `http(s)://...` URLs → open in default browser (`NSWorkspace.shared.open`).
  - Relative or absolute file paths with optional line/column (`src/app/page.tsx:42:10`) → resolved against the tab's live working directory (OSC 7) and opened directly in `config.externalEditor` at that line (with safe Finder-reveal fallback for apps, packages, and executables).

### 4.3 Block Copy (OSC 133)

- Uses Ghostty's bundled shell integration (`OSC 133 A/B/C/D`) to track exact prompt, command, and output boundaries.
- `⌘⇧C` copies the command & output of the latest (or selected) command block directly to `NSPasteboard`, supplemented by a subtle hover pill (`Copy Command` / `Copy Output` / `Copy Command & Output`).

### 4.4 Read-Only Git Status & Unstaged Changes Launcher (`⌘⇧U`)

- **Zero Terminal Reflow:** `UnstagedChangesPopover` (`⌘⇧U`) mounts as a floating `ZStack` popover without resizing the terminal surface or firing a PTY `SIGWINCH`.
- **Git-Driven Diffs (Read-Only):** Decoupled from any specific CLI agent. `WorkspaceWatcher` (`FSEvents` + hardened read-only `/usr/bin/git status --porcelain` / `git diff --numstat`) detects disk edits made by any tool and updates sidebar line deltas and the `± N` pill automatically.
- **External Editor Launch:** Clicking any modified file launches it in `config.externalEditor`. Conch intentionally performs zero destructive Git mutation commands (`git checkout --`, `git add`, etc.)—see `ADR-007` in `docs/DECISIONS.md`.

### 4.5 Warp-Style Native Bottom Input Bar, Autocomplete & `⌃R` History Search

- **Bottom-Pinned Input & Bottom-Up Output:** Dock a single window-scoped persistent bottom input bar (`ActiveTerminalInputBridge` + `CommandInputTextView`) beneath idle tabs, anchoring output upward so the user's focal point stays fixed. Supports a live `docked_input_bar` toggle to switch between Docked and Classic raw-PTY mode. Automatically hand off into raw full-screen PTY passthrough when a foreground command exceeds the 150ms grace period or an interactive TUI (`agy`, `antigravity`, `vim`, `htop`, `fzf`) is active, and restore cleanly on OSC 133 completion.
- **Floating Autocomplete Popover:** Upward-anchored SwiftUI `ZStack` overlay (`AutocompletePopoverView`) positioned above the prompt cursor. Merges three fast sources: multi-shell history (`zsh`, `bash`, `fish` with graceful fallback), local filesystem paths relative to live `pwd`, and 10 curated `withfig/autocomplete` JSON specs (`git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity`). Automatically dismissed when overlays open or take focus.
- **Reverse Fuzzy History Search (`⌃R`):** Upward-anchored monochrome popover (`HistorySearchPopoverView`) triggered strictly from the docked Shell input bar (never intercepting raw PTY/TUI `⌃R`), with `All` / `Workspace` scope filtering, multi-token fuzzy ranking with active-workspace boost, and safe double-enter acceptance into the input bar.

### 4.6 Scrollback Search, Notifications, Multi-Window & Safety Guards

- **Native Scrollback Search (`⌘F` / `⌘G` / `⌘⇧G`):** Floating top-right monochrome pill (`TerminalSearchBar`) wired to Ghostty's built-in search engine with zero terminal reflow (`SIGWINCH`), visual down/up match traversal, and clean focus handoff with the docked input bar.
- **Native macOS Background Alerts (`NotificationCoordinator`):** System banners + sound via `UNUserNotificationCenter` (zero extra sidebar/tab badges) for long-running command completion (configurable `notifications_enabled` and `notification_threshold_seconds` in `config.toml` / Settings), OSC 9 / OSC 777 desktop notifications, and rate-limited `BEL` alerts—suppressed for the frontmost key window's active tab, with cross-window click-to-focus routing.
- **Multi-Window Support (`AppWindowCoordinator`, Option A):** `⌘N` opens a clean secondary scratch window seeded from the focused window's active workspace while keeping the primary window as the sole writer to `conch.sqlite` session state. Shared `ConchConfig` updates and live theme/font/appearance changes (`option_as_alt`, 7 dark + 7 light paired themes with live `follow_system_appearance` macOS Light ↔ Dark syncing via `SystemAppearanceObserver`) propagate across all open windows simultaneously.
- **Active-Process Guards, Diagnostics, Context Menu & Secure Entry:** `ActiveProcessGuard` protects active foreground processes on close/quit with confirmation sheets; `ConchTerminalView` provides a minimal native AppKit right-click context menu (`Copy`, `Paste`, `Clear Screen & Scrollback`, `Find…`, `Split Right`, `Split Down`, `Close Split` / `Close Tab`) with `Shift` bypass for mouse-capturing TUIs; **`Conch → Secure Keyboard Entry`** toggles Carbon Secure Event Input with balanced app-lifecycle management; `ConfigWarningBanner` surfaces line-accurate TOML parse diagnostics with click-to-open-line; `Help → Copy Diagnostics` (`DiagnosticsBuilder`) exports a privacy-safe diagnostic summary; optional `copy_on_select` copies mouse selections to the clipboard; `⌘⇧T` reopens closed tabs or split panes (bounded 10-item per-window undo stack); and `⌘/` toggles the read-only `ShortcutCardOverlay` reflecting live `[keybindings]` overrides.
- **macOS Folder Integration & Empty Launcher:** Dock drops, `open -a Conch <dir>`, **Finder → Services → Open in Conch** (`Info.plist` `CFBundleDocumentTypes` + `NSServices`), and sidebar/canvas `.fileURL` drag-and-drop all route through `ExternalFolderResolver` (rejecting files, missing paths, and macOS packages). When zero workspaces are open, the sidebar stays blank below `WORKSPACES` (drop outline scoped below the header) and the canvas shows a left-aligned launcher with uniform flat `EmptyStateActionRow` rows under `GET STARTED` (`Open Workspace`, `Open Home` `~`, and hint footer when no recent workspaces exist), plus up to 5 recent workspaces (`conch.recentWorkspacePaths`).

---

## 5. Configuration & Persistence Model

- **Automatic SQLite Session Persistence (`~/Library/Application Support/Conch/conch.sqlite`, schema v4):** Workspaces, workspace order, tabs (name, kind, initial command, last working directory, sort order), split trees (`split_layout`, `focused_pane_id`), per-pane scrollback (`pane_scrollback`), empty-session marker (`has_saved_session`), active selections, and per-tab/workspace command history persist automatically via `SQLiteSessionStore` (WAL mode, off `@MainActor`).
- **Global Config (`~/.config/conch/config.toml`):** Auto-materialized on first launch with neutral defaults and one-time environment auto-detection (`EnvironmentDetector`) for installed editor and AI CLI—installed fixed-pitch font family (`FixedPitchFontCatalog`), size, `font_ligatures`, OpenType `font_features`, `line_height` (`0.8`–`2.0`), all 14 paired theme presets (`conch-abyss`, `ghostty-dark`, `tokyo-night`, `catppuccin-mocha`, `dracula`, `night-owl`, `gruvbox-dark`, `conch-pearl`, `tomorrow-light`, `tokyo-night-day`, `catppuccin-latte`, `alucard`, `light-owl`, `gruvbox-light`) plus custom Ghostty/Kitty themes in `~/.config/conch/themes/`, `follow_system_appearance`, `cursor_style` (`block` / `bar` / `underline`), `cursor_blink`, optional subtle `background_opacity` (`0.5`–`1.0`) and behind-window `background_blur`, `default_shell`, `external_editor`, `docked_input_bar`, `option_as_alt`, `copy_on_select`, optional `[keybindings]` shortcut overrides (with `"none"` unbinding and live `⌘,` Settings → **Shortcuts** recording), notification settings, line-accurate TOML diagnostics (`ConfigWarningBanner`), and named tab presets (`[[presets.<name>.tabs]]`). Editable via `⌘,` Settings window or any text editor, and live-reloaded via `⌘⇧,`.
- **Named Tab Presets & `conch spawn [preset]`:** Per-repo `.conch.toml` is retired in favor of global presets in `~/.config/conch/config.toml`. Running `conch spawn` (or `conch spawn <name>`) in a Shell tab—or choosing **`Tabs → Spawn Preset`** from the menu bar—live-reloads `config.toml` and spawns the preset's tabs into the active workspace:
  ```toml
  # Tab presets for `conch spawn` and `conch spawn <name>`
  [[presets.default.tabs]]
  name = "Agent"
  kind = "agent"
  cmd = "agy"

  [[presets.default.tabs]]
  name = "Server"
  kind = "server"
  cmd = "pnpm dev"

  [[presets.default.tabs]]
  name = "Shell"
  kind = "shell"
  ```

---

## 6. Keyboard Shortcuts

| Shortcut      | Action                                             |
| :------------ | :------------------------------------------------- |
| `⌘N` / `⌘⇧W`  | New window / Close window                          |
| `⌘O`          | Add workspace folder                               |
| `⌃⇧W`         | Remove active workspace                            |
| `⌘T` / `⌘W`   | New tab / Close active split or tab (or scratch window) |
| `⌘⇧T`         | Reopen closed tab or split (per-window undo stack) |
| `⌘1` – `⌘9`   | Switch to tab 1–9 in active workspace              |
| `⌘⇧[` / `⌘⇧]` | Previous / Next tab (wraps)                        |
| `⌃⇧↑` / `⌃⇧↓` | Previous / Next workspace (wraps)                  |
| `⌃⇧1` – `⌃⇧9` | Switch to workspace 1–9                            |
| `⌘K`          | Clear screen & scrollback (focused pane)           |
| `⌘+` / `⌘-` / `⌘0` | Increase / Decrease / Reset font size (live)  |
| `⌘F` / `⌘G` / `⌘⇧G` | Search scrollback / Find next / Find previous |
| `⌃R`          | Reverse fuzzy command history search (input bar)   |
| `⌘P`          | Workspace Quick Switcher (open & recent)           |
| `⌘/`          | Keyboard Shortcuts card (read-only overlay)        |
| `⌘B`          | Toggle Workspace Sidebar                           |
| `⌘D` / `⌘⇧D`  | Split right / Split down                           |
| `⌘[` / `⌘]`   | Previous / Next split                              |
| `⌘⌥←→↑↓`      | Focus split direction                              |
| `⌘⇧↩`         | Zoom / Unzoom focused split                        |
| `⌘⌃=`         | Equalize splits (or double-click divider)          |
| `⌘⇧U`         | Toggle Unstaged Changes popover                    |
| `⌘⇧B`         | Toggle Git Worktrees overlay                       |
| `⌘⇧C`         | Copy last command & output (OSC 133)               |
| `⌘,`          | Open standalone macOS `Settings` window (`"Conch Settings"`) |
| `⌘⇧,`         | Reload `~/.config/conch/config.toml` live          |
| `Esc`         | Dismiss active overlay / popover                   |

---

## 7. Delivery Roadmap

- **v1.0.0 (Ready for Launch):**
  - **Foundation & Chrome:** Swift 6 + `libghostty-spm` persistent multi-workspace PTY host, animated `WorkspaceSidebar`, hidden-titlebar chrome, shrinking `TabBarView`, drag-to-reorder, double-click inline rename, 14 paired theme-synced dark/light palettes (`ConchPalette`) with Follow System (`follow_system_appearance`), and curated + user-installed fixed-pitch font picker (`FixedPitchFontCatalog`).
  - **Navigation, Controls, Search & Git:** `⌘ + Click` link/file resolution, `⌘⇧C` OSC 133 block copy, `⌘K` clear screen & scrollback, `⌘P` Quick Switcher, `⌘+`/`⌘-`/`⌘0` live font zoom, `⌘⇧,` live config reload, `⌘F` / `⌘G` / `⌘⇧G` native scrollback search, `WorkspaceWatcher` (`FSEvents` + Git), sidebar `+N -M` deltas, and read-only `⌘⇧U` Unstaged Changes launcher popover.
  - **Input, Shells & Autocomplete:** Optional docked multi-line input bar with live Classic toggle and 150ms PTY/TUI handoff, zero-config `zsh` / `bash` / `fish` integration + fallback, multi-shell history parsing, 10 bundled autocomplete specs (`git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity`), and `⌃R` reverse fuzzy history search.
  - **Splits, Persistence & Multi-Window:** Recursive `TerminalPane` / `TerminalSplitNode` split panes (`⌘D` / `⌘⇧D`, `⌘[` / `⌘]`, `⌘⌥←↑↓→`, `⌘⇧↩` split zoom, `⌘⌃=` / divider double-click equalize), `SQLiteSessionStore` v4 (`split_layout`, `focused_pane_id`, `pane_scrollback`, `has_saved_session`), global `config.toml` with neutral first-run auto-detection and `conch spawn [preset]` / `Tabs → Spawn Preset`, `option_as_alt`, and `⌘N` / `⌘⇧W` multi-window (`AppWindowCoordinator`).
  - **macOS Integration, Security & Launch Hardening:** Dock drops, `open -a Conch <dir>`, **Finder → Services → Open in Conch**, zero-workspace empty launcher with recent workspaces, `NotificationCoordinator` background alerts, `ActiveProcessGuard` close/quit guards, `ConfigWarningBanner` line-accurate diagnostics, `Help → Copy Diagnostics`, `⌘/` `ShortcutCardOverlay`, Sparkle 2 EdDSA-verified auto-updates, Phase 4 security hardening (`0700`/`0600` SQLite and `~/Library/Caches/com.Verzional.Conch/` staging with launch+quit cleanup, read-only `/usr/bin/git` probes, strict link allowlist), 2D-reflow restored-scrollback bottom anchoring across `zsh`/`bash`/`fish`, and split-pane `unfocusedPaneScrim`-only focus indication.
  - **Post-1.0 Personalization & Ergonomics:** Custom Ghostty/Kitty themes (`~/.config/conch/themes/`), visual knobs (`cursor_style`, `cursor_blink`, `font_ligatures`, `font_features`, `line_height`, `background_opacity`, `background_blur`), real-world dotfile/shell hardening (`zsh`/`bash`/`fish`), `copy_on_select`, Undo Close Tab / Split (`⌘⇧T`), and configurable `[keybindings]` synced live with menus, terminal/input interception, `⌘/` Shortcut Card, and Settings → **Shortcuts**.
  - **Post-1.0 Parallel Agent Workflows (P3):** Dedicated Git Worktrees overlay (`⌘⇧B` and sidebar context menu) backed by an isolated off-`@MainActor` `GitWorktreeService` to list, filter, open/switch, create (new or existing branch), safely remove (strictly non-forced, with `ActiveProcessGuard` protection), and prune Git worktrees without adding permanent sidebar chrome.
  - **Post-1.0 Global Drop-Down Quick Terminal (P3.2a):** Opt-in system-wide Carbon hotkey drop-down `NSPanel` (`quick_terminal_hotkey` unbound by default; `Window → Toggle Quick Terminal` always available; configurable `quick_terminal_position = "top" | "bottom"`, `quick_terminal_size = 0.25..0.75`, and `quick_terminal_autohide = true`) sliding cleanly over any macOS Space or full-screen app without switching Spaces, lazily creating a non-persisted scratch `AppState` (`persistsSession = false`), pausing Metal rendering while hidden, and preserving bare `Esc` for terminal apps.
  - **Post-1.0 Split Pane Drag-and-Drop (P3.2b):** Zero-teardown reparenting (`PersistentTerminalSurfaceHost`) and coordinator-scoped pane drag-and-drop (`AppWindowCoordinator`) with a hover-only top-center drag handle, Calm Monochrome 5-zone drop preview, `350ms` spring-loaded tab-bar switching, drop-on-tab-bar / context-menu extraction to a new tab, and cross-window live PTY transfers across regular Conch windows while preserving external `.fileURL` drops and keeping `QuickTerminalPanel` isolated.
