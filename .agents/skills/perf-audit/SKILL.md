---
name: perf-audit
description: Static and runtime performance, compositor, memory, FD, and test-speed audit for Conch (Ghostty Metal surfaces, AppKit/ViewBridge, ProMotion Full Screen, FSEvents/git I/O, SQLite). Use when auditing the codebase or changing rendering, resizing, animations, background I/O, persistence, or build/test setup.
disable-model-invocation: true
---

# Performance Audit Skill

Perform a **Static Hot-Path Audit** first, then **Safety-Gated Runtime Telemetry** (`references/macos-profiling.md`) whenever changes touch rendering, animations, AppKit/`NSTextView`, `FSEvents`, SQLite, or subprocesses.

> Baseline invariants (`LP-002`–`LP-004`, `LP-006`, `CommandInputTextView` persistence, `DirectScanoutGuardWindow`, `RLIMIT_NOFILE`, SQLite off-main) live in `.agents/rules/stack.md` and `.agents/rules/learned-patterns.md` — verify them without duplicating here.

## Safety & Evidence Rules

1. **Always cap live launches** with a hard auto-kill guard (`kill -9`) so a ViewBridge or WindowServer stall cannot freeze the host Mac.
2. **Measure the process triad together:** `Conch`, `CursorUIViewService`, and `WindowServer`.
3. **Cite evidence** for every runtime claim (`file:line` + `sample` / `lsof` / `vmmap` output).

## 1. SwiftUI `AttributeGraph` & `@Observable` Fan-Out

- [ ] `ContentView`, `TerminalHostView`, and `TerminalSplitContainerView` do not hold high-frequency `@State` (e.g. `paneHeight`, drag offsets, hover state) above `ForEach` loops; isolate layout state to the leaf/overlay that consumes it.
- [ ] High-frequency producers (`Workspace.applyGitSnapshot`, `reportBarHeightIfNeeded`, `reportPrefixWidthIfNeeded`, `hoveredLinkPreview`) guard writes with equality/threshold checks.

## 2. Ghostty Viewport Reads & Hover Teardown

- [ ] Passive hover and `Cmd`-hover read viewport cells via `surface.readCells(..., viewport: true)` (zero temp files) and deduplicate strictly by cell row (never per-pixel).
- [ ] Inactive `ConchTerminalView` instances tear down `hoverTrackingArea` and `flagsChangedMonitor` immediately when `isInteractionEnabled == false`.

## 3. FSEvents Coalescing & Ignore List

- [ ] `WorkspaceWatcher` coalesces overlapping `git` refreshes (`isRefreshing` / `needsFollowUpRefresh`) and keeps `CompletionEngine` fingerprint-cached with zero subprocesses.
- [ ] `WorkspaceWatcherFilter` ignores build/system trees (`node_modules`, `DerivedData`, `target`, `dist`, `.build`, `.next`, `.turbo`, `.nuxt`, `.svelte-kit`, `__pycache__`, `.venv`, `.DS_Store`, `Library`, `.Trash`, `.cache`, `.local`, `Applications`, `Movies`, `Music`, `Pictures`, `*.lock`) and narrows `.git/` strictly to `HEAD`, `index`, `MERGE_HEAD`, `REBASE_HEAD`, and `refs/heads/`.

## 4. Memory Lifecycle & Test Footprint

- [ ] Closing a pane/tab or removing a workspace releases its closures (`pane.captureScrollbackForPersistence`, `pane.needsConfirmClose`, `ActiveTerminalInputBridge` callbacks, `WorkspaceWatcher` entries, `TerminalLeafView` tasks).
- [ ] Bounded queues/caches (`SQLiteSessionStore.pendingCommands`, `CommandHistoryRing`, `TerminalBlockExtractor`) cannot grow unbounded.
- [ ] `ConchTests` stay fast and deterministic (no live shells, network, or sleeps); `ConchUITests` run only under `./scripts/verify.sh --full`.
