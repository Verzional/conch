# Architectural Decision Log — Conch

Append-only record of non-trivial technical choices. Keep entries compact; split into `docs/adr/` only if this log exceeds ~20 ADRs.

## ADR-001: Vertical Slice Architecture + Centralized `@Observable` MV (No ViewModels)
- **Date:** 2026-12-06 · **Status:** Accepted
- **Context:** Live terminal PTYs cannot follow SwiftUI view lifetimes, and mutating per-workspace git stats must not trigger terminal surface redraws.
- **Decision:** Organize code into vertical slices (`App/`, `Core/`, `Features/`, `Components/`, `Utilities/`) backed by a single `@Observable` state tree (`AppState` → `[Workspace]` → `[TerminalTab]`) without per-view ViewModels. Isolate `GhosttyTerminal`'s `ObservableObject` (`TerminalViewState`) behind `@ObservationIgnored` on `TerminalTab` and `@ObservedObject` solely inside `TerminalLeafView`. *(Updated by ADR-008: `TerminalPane` now owns `TerminalViewState` as the sole `Core/` model importing `GhosttyTerminal`, and `Features/Terminal/` depends one-way on `Features/Autocomplete/`.)*
- **Consequences:** Fine-grained property-level SwiftUI invalidation and zero PTY tear-down across workspace switches; sibling feature slices must never cross-import each other.

## ADR-002: `Lakr233/libghostty-spm` Core with App Sandbox Disabled
- **Date:** 2026-12-06 · **Status:** Accepted
- **Context:** Conch needs native Metal terminal rendering, CoreText shaping, OSC 7/8/133 shell integration, arbitrary local CLI/shell spawning (`zsh`, `git`, `pnpm`, `agy`), and directory monitoring via `FSEvents`.
- **Decision:** Embed `GhosttyTerminal` (`libghostty-spm` `.exec` backend) and keep `ENABLE_APP_SANDBOX = NO`, distributing signed + notarized DMG builds with Sparkle auto-updates and Homebrew Cask.
- **Consequences:** Full native developer terminal ergonomics outside Mac App Store constraints; requires explicit Developer ID signing, notarization, and hardened runtime on every release.

## ADR-003: Single Window-Scoped Persistent Input Bar (`ActiveTerminalInputBridge`)
- **Date:** 2026-12-13 · **Status:** Accepted
- **Context:** Mounting a separate `CommandInputTextView` (`NSTextView`) per tab or dismantling it during command handoffs caused macOS ViewBridge (`CursorUIViewService`) bootstrap and animation-fence storms (`LP-002`).
- **Decision:** Hoist strictly one persistent `CommandInputTextView` per window in `TerminalHostView` controlled by `ActiveTerminalInputBridge`, swapping per-tab draft/history state and hiding without tearing down the `NSView`. *(Updated by ADR-008: bridge state is now keyed by `activePaneID` so split panes share the single window-scoped input view cleanly.)*
- **Consequences:** Flat 0% `CursorUIViewService` CPU/RSS and 0ms tab switching with zero PTY `SIGWINCH`; requires clearing bridge closures on tab deactivation/close.

## ADR-004: Off-MainActor `SQLite3` (WAL) Session, History & Scrollback Store
- **Date:** 2026-12-10 · **Status:** Accepted
- **Context:** `UserDefaults` could not atomically store ordered workspaces, tabs, global command frequencies, and full-ANSI scrollback without main-thread stalls or data loss on quit.
- **Decision:** Use macOS's built-in `SQLite3` inside `actor SQLiteSessionStore` (`WAL`, `foreign_keys = ON`, checked `BEGIN IMMEDIATE` transactions) with a linear `[UInt8]` ANSI sanitizer (`TerminalScrollbackCodec`) and atomic quit-time sync flush.
- **Consequences:** Zero external DB dependencies, fast reverse fuzzy history (`⌃R`), and durable scrollback restore; requires boot/activity guards and a `pendingCommands` queue (`LP-005`, `LP-006`).

## ADR-005: Option A Multi-Window Model (Primary Saved Window + Clean Secondary Windows)
- **Date:** 2026-12-15 · **Status:** Accepted
- **Context:** Users want `⌘N` scratch windows without clobbering their curated primary workspace layout in `conch.sqlite`, while still sharing live `ConchConfig` settings and read-only command history.
- **Decision:** Introduce `AppWindowCoordinator` managing one primary session (`persistsSession = true`) and zero or more isolated secondary sessions (`persistsSession = false`) seeded from the focused window's active workspace.
- **Consequences:** Secondary windows never mutate `workspaces`/`tabs`/`tab_scrollback` or `pendingCommands`; sheets and notification clicks must target the owning session's `NSWindow` (`LP-007`). *(Updated by ADR-008: schema v4 replaced `tab_scrollback` with per-pane `pane_scrollback`.)*

## ADR-006: Floating `ZStack` Overlays for Search, History, Diffs & Planned Mini Editor
- **Date:** 2026-12-06 · **Status:** Accepted
- **Context:** Split views or `.inspector` panels resize `TerminalSurfaceView` and fire PTY `SIGWINCH`, scrambling TUI layouts and reflowing output.
- **Decision:** Mount `TerminalSearchBar` (`⌘F`), `HistorySearchPopoverView` (`⌃R`), `AutocompletePopoverView`, `UnstagedChangesPopover` (`⌘⇧U`), `WorkspaceQuickSwitcher` (`⌘P`, open & recent; rebound from `⌘K` in ADR-011), `ShortcutCardOverlay` (`⌘/`), and planned `MiniEditorDrawer` (`WKWebView` + CodeMirror 6) *(superseded by ADR-007)* exclusively as floating `ZStack` overlays.
- **Consequences:** Guaranteed zero PTY reflow when toggling overlays; each overlay must explicitly coordinate responder focus and `Esc` dismissal.

## ADR-007: Drop Embedded Mini Editor Drawer & Git Mutation Actions
- **Date:** 2026-12-19 · **Status:** Accepted
- **Context:** The originally planned Phase 5 `MiniEditorDrawer` required bundling a separate Node/Vite/CodeMirror 6 web app inside a persistent `WKWebView`, adding build complexity, memory overhead, and JS-to-Swift responder friction—plus destructive Git mutation paths (`git checkout --`, `git add`, `trashItem`) inside the terminal host.
- **Decision:** Drop the embedded `MiniEditorDrawer` and prune Git mutation methods from `WorkspaceWatcher`. Keep `⌘⇧U` as a lightweight, read-only Unstaged Changes launcher that opens files directly in the user's configured `external_editor` (with safe Finder-reveal fallback for apps, packages, and executables).
- **Consequences:** Conch remains a pure native Swift 6 / `libghostty` terminal with a smaller attack surface, zero `WKWebView` memory footprint, strictly read-only `/usr/bin/git` probes, and no duplicate editor maintenance burden.

## ADR-008: Split-Pane Tree, Flat `ForEach(tab.allPanes)` Identity & SQLite Schema v4
- **Date:** 2026-12-17 · **Status:** Accepted
- **Context:** Adding arbitrary recursive horizontal/vertical splits (`⌘D` / `⌘⇧D`) inside a tab risked destroying live PTYs whenever a split wrapper re-parented SwiftUI views, and legacy single-pane `tab_scrollback` could not store per-pane scrollback or split ratios.
- **Decision:** Model each tab's layout as an immutable binary tree (`TerminalSplitNode`) of `TerminalPane` leaves—with `Core/TerminalPane.swift` as the sole `Core/` file importing `GhosttyTerminal`—compute pure frames in `TerminalSplitLayout`, and mount all leaves in a flat `ForEach(tab.allPanes)` inside `TerminalSplitContainerView` keyed by `pane.id` (with `ActiveTerminalInputBridge` keyed by `activePaneID` and unfocused panes dimmed solely by `unfocusedPaneScrim`). Upgrade `SQLiteSessionStore` to schema v4 (`tabs.split_layout`, `tabs.focused_pane_id`, `pane_scrollback`, `has_saved_session`), and permit a one-way `Features/Terminal/` → `Features/Autocomplete/` dependency.
- **Consequences:** Splitting, resizing, or collapsing sibling panes never tears down surviving `NSView`/PTY instances; every pane persists its own CWD and ANSI scrollback independently across relaunches.

## ADR-009: Multi-Shell Integration (`zsh` / `bash` / `fish`) & 2D-Reflow Restored-Scrollback Anchoring
- **Date:** 2026-12-19 · **Status:** Accepted
- **Context:** Users run `zsh`, `bash`, `fish`, and custom shells; restoring ANSI scrollback in docked mode caused bottom-anchor drift when long lines soft-wrapped and unwrapped across startup `SIGWINCH` resizes, and querying cursor position via DSR (`\e[6n`) raced with PTY input.
- **Decision:** Bundle zero-config integration scripts for `zsh` (`ZDOTDIR`), `bash` (`--rcfile ... -i`), and `fish` (`XDG_DATA_DIRS` vendor conf) staged in `0700`/`0600` files under `~/Library/Caches/com.Verzional.Conch/` (swept on launch and quit), with raw-PTY fallback for unsupported shells. Bottom-anchor restored scrollback using tracked `blank_above` padding, ANSI-stripped line lengths, and live `stty size` reflow without DSR `\e[6n`.
- **Consequences:** Consistent OSC 7/133 block copy, docked input, and bottom-anchored scrollback restore across `zsh`, `bash`, and `fish`, immune to narrow-to-wide 2D startup resize reflows.

## ADR-010: Deterministic Per-Tab Agent OSC + Deferred `BEL` Notification Coalescing
- **Date:** 2026-12-18 · **Status:** Accepted
- **Context:** Coding agents and CLI tools often emit both an OSC 9 / OSC 777 desktop notification and a terminal `BEL` (`\x07`) within milliseconds, causing duplicate system banners or stale alerts after the user already focused the tab.
- **Decision:** Route background alerts through `NotificationCoordinator` using deterministic per-tab `UNNotificationRequest` identifiers, a deferred `BEL` coalescing window cancelled immediately when an OSC notification arrives or the tab becomes active/closed, per-tab rate limiting, and pre-delivery re-validation across `AppWindowCoordinator` window sessions.
- **Consequences:** Single clean notification per background event with reliable cross-window click-to-focus routing and zero spurious banners on the frontmost key tab.

## ADR-011: Native Terminal Controls Alignment (`⌘K` → `⌘P`) & Zero-Teardown Split Zoom
- **Date:** 2026-12-23 · **Status:** Accepted
- **Context:** Standard macOS terminals reserve `⌘K` for Clear Screen & Scrollback, while `⌘P` is the established project/workspace quick-switcher muscle memory. Additionally, split-pane zoom (`⌘⇧↩`) needed to maximize the focused pane without tearing down sibling Ghostty `NSView`/PTY instances or bumping SQLite schema v4.
- **Decision:** Rebind Workspace Quick Switcher from `⌘K` to `⌘P` and bind `⌘K` to Ghostty `clear_screen` with idle docked-mode bottom re-anchoring and primary-session SQLite `pane_scrollback` clearing. Extend `TerminalTab` with ephemeral in-memory `zoomedPaneID: UUID?` (not persisted) and compute full-container zoomed frames in `TerminalSplitLayout.compute` while keeping hidden sibling panes mounted in the same flat `ForEach(tab.allPanes)` (preserving ADR-008) with non-zero frames, `isSurfaceVisible = false`, `.opacity(0)`, and `.allowsHitTesting(false)`.
- **Consequences:** Matches macOS terminal muscle memory (`⌘K`, `⌘+`/`⌘-`/`⌘0`, `⌘⇧↩`, `⌘⌃=`, `⌘⇧,`), keeps background sibling PTYs alive and paused during zoom, and preserves SQLite schema v4 unchanged.

## ADR-012: Isolated Off-`@MainActor` `GitWorktreeService` Boundary & Safe Non-Forced Removal
- **Date:** 2027-01-01 · **Status:** Accepted
- **Context:** Developers running parallel AI CLI agents need a fast native UI to list, switch, create, remove, and prune Git worktrees (`⌘⇧B`) without adding permanent chrome bloat to `WorkspaceSidebar` or violating `WorkspaceWatcher`'s strictly read-only passive boundary (ADR-007).
- **Decision:** Keep `WorkspaceWatcher.swift` strictly read-only and isolate all worktree lifecycle commands (`list`, `add`, `remove`, `prune`, and local branch listing) inside a dedicated stateless off-`@MainActor` `GitWorktreeService` wrapping `GitSubprocessRunner`. Enforce strict branch/destination validation (`GitWorktreeValidator`), `--` option terminators on every mutating invocation, canonical path deduplication (`resolvingSymlinksInPath`), window-scoped `ActiveProcessGuard` confirmation before removing an open worktree workspace, and zero `--force` / `-f` flags (never allowing main-worktree removal and surfacing Git's refusal cleanly on uncommitted changes).
- **Consequences:** Passive repo watching stays strictly read-only and deadlock-free (`LP-004`), user worktrees cannot be silently data-loss-deleted, and parallel worktree workflows integrate cleanly into Conch's Calm Monochrome floating overlay grammar.

## ADR-013: Non-Activating Carbon-Hotkey `NSPanel` Drop-Down Quick Terminal
- **Date:** 2027-01-01 · **Status:** Accepted
- **Context:** Developers frequently want an instant quake-style drop-down terminal over any macOS Space or full-screen app without switching Spaces, paying cold-launch PTY cost when unused, polluting `conch.sqlite` session state, hijacking a global shortcut on first launch, or stealing bare `Esc` from `vim`/`fzf`.
- **Decision:** Implement `GlobalHotKeyController` in `Utilities/` (pure Carbon `RegisterEventHotKey` with injectable hooks, zero `App/`/`Features/` imports) and `QuickTerminalController` in `App/` hosting a `.borderless` + `.nonactivatingPanel` `QuickTerminalPanel` (`level = .floating`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]`, `canBecomeKey = true`, `canBecomeMain = false`, identified via `WindowClassifier.isQuickTerminalWindow`). Leave `quick_terminal_hotkey` unbound (`nil`) by default while exposing **Window → Toggle Quick Terminal** immediately. Lazily allocate a dedicated non-persisted scratch `AppState` (`persistsSession = false`) on first show, toggle `TerminalHostView.isHostVisible` so Ghostty pauses Metal rendering when hidden while keeping shells alive, route key-window commands through `AppWindowCoordinator.activeAppState`, and never intercept bare `Esc`.
- **Consequences:** Zero cold-launch overhead for users who never open Quick Terminal, zero Space-switching disruption over full-screen apps, zero `conch.sqlite` pollution, full reuse of Conch's docked input bar / theme / opacity engine, and clean `LP-007` multi-window isolation.

## ADR-014: Zero-Teardown Ghostty Surface Reparenting & Coordinator-Scoped Pane Drag-and-Drop
- **Date:** 2027-01-01 · **Status:** Accepted
- **Context:** Auditing `libghostty-spm`'s `TerminalViewRepresentable@AppKit`, `TerminalViewState`, `AppTerminalView`, and `TerminalSurfaceCoordinator` revealed that `AppTerminalView` owns `TerminalSurfaceCoordinator` (and its live `TerminalSurface` / PTY child process), while `TerminalViewState` holds only weak references to `attachedView` and `surface`. Dismantling `TerminalSurfaceView` during a cross-tab or cross-window move deallocates `ConchTerminalView`, triggering `TerminalSurfaceCoordinator.deinit` → `surface?.free()` and spawning a replacement shell; returning a shared `NSView` directly from two `NSViewRepresentable` instances also risks outgoing SwiftUI teardown removing the view from its destination superview.
- **Decision:** Strongly retain each pane's single `ConchTerminalView` on `TerminalPane.retainedPlatformView` (released explicitly only on genuine close/teardown) and mount it inside `PersistentTerminalSurfaceHost`, where each SwiftUI mount site owns a dedicated lightweight `SurfaceContainerNSView` that adopts `retainedPlatformView` and only detaches it in `dismantleNSView` if still its own superview. Guard `TerminalLeafView.onDisappear` with per-mount `activeMountToken` + `activeInputBridgeID` tokens so outgoing SwiftUI teardown never clobbers destination callbacks or `ActiveTerminalInputBridge` (`LP-002`). Coordinate pane drag sessions (`activePaneDrag`, custom `com.Verzional.Conch.pane-drag` pasteboard strictly isolated from `.fileURL` drops) and atomic zero-teardown transfers (`movePane`, `extractPaneToNewTab`) in `AppWindowCoordinator`, owning each regular window's single `ActiveTerminalInputBridge` on `WindowSession`, enforcing the non-empty workspace invariant on source detachment, persisting only primary sessions (`ADR-005`), and excluding `QuickTerminalPanel`.
- **Consequences:** Moving, swapping, or extracting a split pane within a tab, across tabs, or across regular `NSWindow`s preserves the exact `TerminalPane`, `TerminalViewState`, `ConchTerminalView`, `TerminalSurface`, live PTY, and scrollback with zero restart or boot-veil flash while keeping zero permanent pane titlebars and preserving external `.fileURL` drops.
