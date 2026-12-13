---
name: code-review
description: Adversarial diff, PR, and codebase review checklist for Conch (native macOS Swift 6 / SwiftUI / AppKit terminal with GhosttyTerminal, SQLite persistence, and FSEvents Git watcher). Use before presenting changes, reviewing a diff, or auditing the codebase.
---

# Code Review Skill

Review changes or target files adversarially. Read `.agents/rules/04-learned-patterns.md` and relevant tests first so past incidents (`LP-XXX`) are checked actively.

## Output Contract & Severity Rubric

Report findings grouped by severity. Every finding MUST include exact `file:line`, concrete trigger path, and minimal fix. Never report speculative issues or style nits.

- **P0 — Blocker:** Crash, data/scrollback loss, freeze/deadlock, sandbox/entitlement break, secret/path leak, broken verification gate, or regression of an `LP-XXX` incident.
- **P1 — High:** Concurrency/actor race, leaked FDs/monitors/subprocesses, silent error swallowing in persistence/Git mutations, shortcut drift, or responder/focus loop.
- **P2 — Medium:** VSA boundary leak, stale docs/tests, subtle UX edge case, or unnecessary complexity.
- **Nit:** Optional clarity improvement (report at most 3, only if clearly worthwhile).

If no issues exist in a category, omit it. End with a one-line **Verdict** (`Approve`, `Approve with follow-ups`, or `Request changes`).

## 1. Project, Signing, Scripts & Repo Integrity

- [ ] `ENABLE_APP_SANDBOX = NO` unchanged; no unintended entitlement or Sparkle/signing regressions.
- [ ] No secrets, tokens, `DEVELOPMENT_TEAM` IDs, or hardcoded local machine paths (`/Users/<name>`, `file://` local paths) in committed files (synthetic test fixtures must not look like real user paths).
- [ ] `docs/`, `scripts/`, `.agents/`, and `mini-editor/` (if present) stay outside the `Conch/` app target.
- [ ] Shell scripts (`scripts/*.sh`) use `set -euo pipefail`, preserve upstream exit codes across pipes (`PIPESTATUS[0]`), and clean up temp files via `trap`.
- [ ] Commit subjects follow Conventional Commits with domain concepts only (no raw filenames or paths).

## 2. Swift 6 Concurrency, Reentrancy & Lifetime

- [ ] Actor invariants are re-validated after every `await` (actors are reentrant; cached local copies may be stale across suspension points).
- [ ] Closures created inside `@MainActor` types and handed to C/GCD/Foundation callbacks (`FSEvents`, `Process.terminationHandler`, `NotificationCenter`) are `nonisolated` / `@Sendable` and never trap on background-thread isolation checks.
- [ ] Every `@unchecked Sendable` and `nonisolated(unsafe)` has an explicit written synchronization invariant that actually holds.
- [ ] No `!`, `try!`, or `as!` in production code.
- [ ] Escaping closures, observers, `NSEvent` local monitors, and `NSTrackingArea`s use `[weak self]` and tear down cleanly on deactivation, window detach, and `deinit`.

## 3. SQLite Durability & Scrollback Persistence

- [ ] `SQLiteSessionStore` opens with `WAL`, `foreign_keys = ON`, and `busy_timeout`, and wraps multi-statement writes in `BEGIN IMMEDIATE` with `ROLLBACK` on **any** failed prepare/step (never discarding `sqlite3_step` errors with `_ =` inside a commit path).
- [ ] Quit-time sync persistence (`applicationWillTerminate`) commits session + scrollbacks atomically without losing queued `pendingCommands` or racing against async teardown tasks.
- [ ] Untouched / unbooted tabs (`!hasCompletedInitialBoot`) never overwrite previously persisted scrollback; explicit `clear` clears scrollback only when `hasUserCommandActivity == true`.
- [ ] `TerminalScrollbackCodec` strips non-SGR escape sequences (OSC/cursor/erase/private modes) and enforces line + byte caps without splitting UTF-8 or ANSI sequences.

## 4. Terminal, AppKit, ViewBridge & Responder Invariants

- [ ] Strictly **one** persistent `CommandInputTextView` per window via `ActiveTerminalInputBridge` (`TerminalHostView`); never conditionally mount/unmount `NSTextView` across tab switches, workspace switches, or command handoffs (`LP-002`).
- [ ] No SwiftUI `.animation(...)` wraps `CommandInputTextView` or `WindowFullScreenReader`; frame mutations disable `CATransaction` + `NSAnimationContext`; `NSTextInsertionIndicator.automaticModeOptions` stays `[]`.
- [ ] AppKit layout hooks (`setFrameSize`, `viewDidMoveToWindow`) never mutate SwiftUI state synchronously during layout.
- [ ] Focus acquisition respects `canAttemptFocus` (key window, visible, no attached sheet, no modal window) and never steals focus from `NSOpenPanel` sheets or overlays.
- [ ] `DirectScanoutGuardWindow` attaches only in settled ProMotion (>60 Hz) Full Screen, detaches during transitions/exit, and never accepts key/main/mouse events.
- [ ] `GhosttyTerminal` input uses `sendKey(_:)` / `paste(text:)`, never `sendText`; `TerminalHostView` keeps all workspaces/tabs mounted with `isSurfaceVisible` toggling; `TerminalFileStaging.removeAllFiles()` runs on termination.

## 5. Architecture & Shortcut Truth-Table Parity

- [ ] VSA rules hold (`.agents/rules/02-swift-macos-architecture.md`): no sibling-slice imports; only `Features/Terminal/` imports `GhosttyTerminal` or uses `@ObservedObject` for `TerminalViewState`; `TerminalTab.terminalState` is `@ObservationIgnored`.
- [ ] Every `.keyboardShortcut(...)` in `ConchApp.swift` and every standard macOS app chord (`⌘Q`, `⌘H`, `⌘M`, `⌘⌥H`, `⌘⌃F`, `⌘,`) is mirrored 1:1 in `TerminalHostShortcuts.isHostShortcut(...)` and respected by `CommandInputTextView.performKeyEquivalent`.
- [ ] If `mini-editor/` exists: `MiniEditorDrawer` remains a floating `ZStack` overlay (zero PTY reflow), no TypeScript `any`, and `WKScriptMessageHandler` payloads are validated.

## 6. Subprocess, FSEvents & External Input Hygiene

- [ ] Background `git` runs off `@MainActor` with `GIT_OPTIONAL_LOCKS=0`, closes parent pipe write ends immediately after `process.run()`, drains `stdout` + `stderr` concurrently *before* resuming on `terminationHandler`, and escalates hung timeouts (`SIGTERM` -> `SIGKILL`) so worker threads and FDs cannot leak.
- [ ] Transient probe failures (`EMFILE`, timeout) do not misclassify a Git repo as `.nonGit`; `ProcessLimits.raiseFileDescriptorLimit()` runs once at startup.
- [ ] External paths (relative git paths, `Cmd + Click` files, OSC 7/8, TOML configs) reject NUL bytes, `..` traversal, and symlink escapes outside workspace roots.

## 7. UI Chrome, Theme & Verification

- [ ] Uses `@Environment(\.conchPalette)` + `ConchTheme` tokens; `errorRose` only for errors, `diffGreen`/`diffRed` only for git deltas; no `NSToolbar` or extra chrome (footers, visible scrollbars, title text).
- [ ] Required verification tier (`.agents/rules/01-verification-loop.md`) actually ran and passed; new logic and bug fixes include deterministic Swift Testing coverage.