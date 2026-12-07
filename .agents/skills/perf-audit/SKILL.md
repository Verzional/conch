---
name: perf-audit
description: Performance, lifecycle, and verification-speed audit for Conch (Metal terminal surfaces, PTY resize, FSEvents/git I/O, WKWebView, build and test speed). Use when changes touch rendering, resizing, background I/O, or build/test setup.
---

# Performance Audit Checklist

## 1. Build & Compile Overhead

- [ ] No long chained SwiftUI/operator expressions that slow type-checking; split into named values or subviews.
- [ ] No unnecessary SPM/npm dependencies added.
- [ ] `mini-editor/node_modules` and `dist/` stay outside the Xcode target and are git-ignored.

## 2. Terminal Rendering & Resize Hygiene

- [ ] Inactive workspaces/tabs set `isSurfaceVisible = false` so Metal rendering pauses.
- [ ] `resizeThrottleMilliseconds = 40` is preserved to prevent `SIGWINCH` storms during the sidebar slide.
- [ ] Opening/closing `MiniEditorDrawer` causes zero PTY reflow.
- [ ] `@ObservedObject` stays isolated in `TerminalLeafView`, so terminal state changes do not invalidate parent views or sibling rows.

## 3. Background I/O, WKWebView & Memory Lifecycle

- [ ] `FSEvents` streams are debounced and ignore `.git/`, `node_modules/`, `DerivedData/`, `target/`, `dist/`.
- [ ] `git` subprocesses run off `@MainActor`, are cancellable, and never block the UI.
- [ ] A single warm `WKWebView` is reused across drawer open/close.
- [ ] `[weak self]` in observers, closures, and `WKScriptMessageHandler`; handlers are removed on teardown to avoid retain cycles.

## 4. Verification Speed & Test Footprint

- [ ] `ConchTests` stay fast, deterministic, and free of live shells, sleeps, or network.
- [ ] `ConchUITests` run only under `./scripts/verify.sh --full`.
