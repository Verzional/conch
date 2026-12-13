---
name: perf-audit
description: Static and runtime performance, compositor, memory, FD, and test-speed audit for Conch (Ghostty Metal surfaces, AppKit/ViewBridge, ProMotion Full Screen, FSEvents/git I/O, SQLite). Use when auditing the codebase or changing rendering, resizing, animations, background I/O, persistence, or build/test setup.
---

# Performance Audit Skill

Perform a two-layer audit: **Static Hot-Path Audit** first, followed by **Safety-Gated Runtime Telemetry** (see `references/macos-profiling.md`) whenever changes touch rendering, animations, AppKit/NSTextView, FSEvents, SQLite, or subprocesses.

## Non-Negotiable Safety & Evidence Rules

1. **Never launch Conch unbounded during profiling.** Always wrap live test launches in a hard 3–5 second auto-kill guard (`kill -9`) so a ViewBridge or WindowServer stall can never freeze the host Mac.
2. **Always measure the process triad together:** `Conch`, `CursorUIViewService`, and `WindowServer`. Conch can sit at <2% CPU while wedging macOS via `CursorUIViewService` or ProMotion Direct Scanout.
3. **Every runtime claim needs measurements** (`file:line` + command output / `sample` stacks / `lsof` or `vmmap` numbers).

## 1. SwiftUI `AttributeGraph` & `@Observable` Fan-Out

- [ ] Root views (`ContentView`, `TerminalHostView`) do not hold frequently changing `@State` (such as `paneHeight`, drag offsets, or hover state) above `ForEach(appState.workspaces) { ForEach(workspace.tabs) { ... } }`; isolate high-frequency layout state to the leaf/overlay that consumes it.
- [ ] `@ObservedObject` (`TerminalViewState`) remains strictly inside `TerminalLeafView` so terminal output never invalidates parent containers, sidebar rows, or sibling tabs.
- [ ] High-frequency producers (`Workspace.applyGitSnapshot`, `reportBarHeightIfNeeded`, `reportPrefixWidthIfNeeded`, `hoveredLinkPreview`) guard writes with equality/threshold checks before mutating `@Observable` or `@State`.

## 2. AppKit, ViewBridge & ProMotion Compositor Hygiene

- [ ] Strictly one persistent `CommandInputTextView` per window; zero `makeNSView`/`dismantleNSView` churn across tab switches, workspace switches, or command handoffs (`LP-002`).
- [ ] `Coordinator.textDidChange` does not re-apply font/color/`textStorage` styling on every keystroke (`TerminalInputDockLayout.shouldReapplyStyling`).
- [ ] No animated frame changes leak into `CommandInputTextView` or `NSTextInsertionIndicator` during `⌘B` sidebar slides or Full Screen transitions (zero `NSVB_ViewServiceImplicitAnimationDecodingProxy` / `withHostWindowFrameAnimationInProgress` spikes).
- [ ] ProMotion Full Screen keeps `DirectScanoutGuardWindow` attached only while settled in >60 Hz Full Screen, without causing `WindowServer` stalls or focus theft.
- [ ] Inactive `ConchTerminalView` instances tear down `hoverTrackingArea` and `flagsChangedMonitor` immediately when `isInteractionEnabled == false`.

## 3. Ghostty Metal Surface, Resize & Scrollback Budget

- [ ] Inactive tabs set `state.isSurfaceVisible = false` so Metal rendering pauses.
- [ ] `resizeThrottleMilliseconds = 40` is preserved; inactive tabs hold resting bottom spacer height so switching tabs triggers zero PTY `SIGWINCH`.
- [ ] Passive hover and `Cmd`-hover read viewport cells via `surface.readCells(..., viewport: true)` (zero temp files) and deduplicate strictly by cell row (never per-pixel).
- [ ] Scrollback capture runs only on command finish (debounced) and quit, capped by `TerminalScrollbackCodec` line/byte limits.

## 4. Background I/O, FSEvents, SQLite & File Descriptor Budget

- [ ] `WorkspaceWatcher` attaches `FSEventStream` **only** after confirming a workspace is a Git repo (tearing down streams for `.nonGit` workspaces like `~`).
- [ ] `WorkspaceWatcherFilter` ignores build/system trees (`node_modules`, `DerivedData`, `target`, `dist`, `.build`, `Library`, `.Trash`, `.cache`, `.local`, `Applications`, `Movies`, `Music`, `Pictures`, `*.lock`) and narrows `.git/` strictly to `HEAD`, `index`, `MERGE_HEAD`, `REBASE_HEAD`, and `refs/heads/`.
- [ ] Overlapping `git` refreshes per workspace coalesce (`isRefreshing` / `needsFollowUpRefresh`); `CompletionEngine` stays fingerprint-cached with zero subprocesses.
- [ ] `ProcessLimits.raiseFileDescriptorLimit()` raises `RLIMIT_NOFILE` above macOS GUI's 256 default, and `lsof` FD counts (`PIPE`, `KQUEUE`, `REG`) stay flat across repeated git refreshes and tab switches.
- [ ] All SQLite reads/writes (except one-shot startup load and quit-time sync flush) run inside `actor SQLiteSessionStore` off `@MainActor`.

## 5. Memory Lifecycle & Abandoned Objects

- [ ] Closing a tab or removing a workspace releases its closures/references (`tab.captureScrollbackForPersistence`, `ActiveTerminalInputBridge` callbacks, `WorkspaceWatcher` entries, `TerminalLeafView` tasks).
- [ ] Bounded caches/queues: `SQLiteSessionStore.pendingCommands`, `CommandHistoryRing`, and `TerminalBlockExtractor` caches cannot grow unbounded.
- [ ] If `mini-editor/` exists: single warm `WKWebView` reused across drawer open/close, zero PTY reflow, and `WKScriptMessageHandler` removed on teardown.

## 6. Build & Test Footprint

- [ ] No long chained SwiftUI expressions that degrade type-checking speed; no unnecessary SPM/npm dependencies.
- [ ] `ConchTests` remain fast, deterministic, and free of live shells, real network, or unnecessary sleeps; `ConchUITests` run only under `./scripts/verify.sh --full`.