# Architectural Decision Log — Conch

Append-only record of non-trivial technical choices. Keep entries compact; split into `docs/adr/` only if this log exceeds ~20 ADRs.

## ADR-001: Vertical Slice Architecture + Centralized `@Observable` MV (No ViewModels)
- **Date:** 2026-12-06 · **Status:** Accepted
- **Context:** Live terminal PTYs cannot follow SwiftUI view lifetimes, and mutating per-workspace git stats must not trigger terminal surface redraws.
- **Decision:** Organize code into vertical slices (`App/`, `Core/`, `Features/`, `Components/`, `Utilities/`) backed by a single `@Observable` state tree (`AppState` → `[Workspace]` → `[TerminalTab]`) without per-view ViewModels. Isolate `GhosttyTerminal`'s `ObservableObject` (`TerminalViewState`) behind `@ObservationIgnored` on `TerminalTab` and `@ObservedObject` solely inside `TerminalLeafView`.
- **Consequences:** Fine-grained property-level SwiftUI invalidation and zero PTY tear-down across workspace switches; sibling feature slices must never cross-import each other.

## ADR-002: `Lakr233/libghostty-spm` Core with App Sandbox Disabled
- **Date:** 2026-12-06 · **Status:** Accepted
- **Context:** Conch needs native Metal terminal rendering, CoreText shaping, OSC 7/8/133 shell integration, arbitrary local CLI/shell spawning (`zsh`, `git`, `pnpm`, `agy`), and directory monitoring via `FSEvents`.
- **Decision:** Embed `GhosttyTerminal` (`libghostty-spm` `.exec` backend) and keep `ENABLE_APP_SANDBOX = NO`, distributing signed + notarized DMG builds with Sparkle auto-updates and Homebrew Cask.
- **Consequences:** Full native developer terminal ergonomics outside Mac App Store constraints; requires explicit Developer ID signing, notarization, and hardened runtime on every release.

## ADR-003: Single Window-Scoped Persistent Input Bar (`ActiveTerminalInputBridge`)
- **Date:** 2026-12-13 · **Status:** Accepted
- **Context:** Mounting a separate `CommandInputTextView` (`NSTextView`) per tab or dismantling it during command handoffs caused macOS ViewBridge (`CursorUIViewService`) bootstrap and animation-fence storms (`LP-002`).
- **Decision:** Hoist strictly one persistent `CommandInputTextView` per window in `TerminalHostView` controlled by `ActiveTerminalInputBridge`, swapping per-tab draft/history state and hiding without tearing down the `NSView`.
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
- **Consequences:** Secondary windows never mutate `workspaces`/`tabs`/`tab_scrollback` or `pendingCommands`; sheets and notification clicks must target the owning session's `NSWindow` (`LP-007`).

## ADR-006: Floating `ZStack` Overlays for Search, History, Diffs & Planned Mini Editor
- **Date:** 2026-12-06 · **Status:** Accepted
- **Context:** Split views or `.inspector` panels resize `TerminalSurfaceView` and fire PTY `SIGWINCH`, scrambling TUI layouts and reflowing output.
- **Decision:** Mount `TerminalSearchBar` (`⌘F`), `HistorySearchPopoverView` (`⌃R`), `AutocompletePopoverView`, `UnstagedChangesPopover` (`⌘⇧U`), `WorkspaceQuickSwitcher` (`⌘K`, open & recent), `ShortcutCardOverlay` (`⌘/`), and planned `MiniEditorDrawer` (`WKWebView` + CodeMirror 6) *(superseded by ADR-007)* exclusively as floating `ZStack` overlays.
- **Consequences:** Guaranteed zero PTY reflow when toggling overlays; each overlay must explicitly coordinate responder focus and `Esc` dismissal.

## ADR-007: Drop Embedded Mini Editor Drawer & Git Mutation Actions
- **Date:** 2026-12-19 · **Status:** Accepted
- **Context:** The originally planned Phase 5 `MiniEditorDrawer` required bundling a separate Node/Vite/CodeMirror 6 web app inside a persistent `WKWebView`, adding build complexity, memory overhead, and JS-to-Swift responder friction—plus destructive Git mutation paths (`git checkout --`, `git add`, `trashItem`) inside the terminal host.
- **Decision:** Drop the embedded `MiniEditorDrawer` and prune Git mutation methods from `WorkspaceWatcher`. Keep `⌘⇧U` as a lightweight, read-only Unstaged Changes launcher that opens files directly in the user's configured `external_editor` (with safe Finder-reveal fallback for apps, packages, and executables).
- **Consequences:** Conch remains a pure native Swift 6 / `libghostty` terminal with a smaller attack surface, zero `WKWebView` memory footprint, strictly read-only `/usr/bin/git` probes, and no duplicate editor maintenance burden.
