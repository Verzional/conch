---
name: code-review
description: Adversarial diff/PR review checklist for Conch (SwiftUI/AppKit macOS terminal with GhosttyTerminal and a WKWebView mini editor). Use before presenting changes or when reviewing a diff.
---

# Code Review Checklist

Review the diff adversarially. Report findings grouped by category, with file and line references.

## 1. Project, Signing, Entitlements & Repo Integrity

- [ ] App Sandbox still disabled (`ENABLE_APP_SANDBOX = NO`); no entitlement changes slipped in.
- [ ] No secrets, tokens, `DEVELOPMENT_TEAM` IDs, or absolute local machine paths (home-directory or `file://` URLs) in committed files; use repository-relative paths.
- [ ] `docs/`, `scripts/`, and `mini-editor/` are not pulled into the `Conch/` app target.
- [ ] Commit subjects follow Conventional Commits and contain no raw file names or paths.

## 2. Concurrency, State & Data Boundaries

- [ ] UI/state work is on `@MainActor`; `FSEvents`, `git` subprocesses, TOML parsing, and indexing run off-main and return `Sendable` snapshots.
- [ ] `@Observable` MV is used for models; `@ObservedObject` appears only in `Features/Terminal/`; `TerminalTab.terminalState` is `@ObservationIgnored`.
- [ ] No `!`, `try!`, `as!`; no TypeScript `any`.
- [ ] External input (TOML configs, `WKScriptMessageHandler` payloads, OSC strings, paths) is validated.
- [ ] Escaping closures and message handlers use `[weak self]`.

## 3. Domain & Framework Invariants

- [ ] Rules in `.agents/rules/02-swift-macos-architecture.md` hold: VSA dependency rules, no sibling-slice imports, only `Features/Terminal/` imports `GhosttyTerminal`.
- [ ] `TerminalHostView` still mounts all workspaces and tabs with `isSurfaceVisible` toggling; `resizeThrottleMilliseconds = 40` preserved.
- [ ] `TerminalFileStaging.removeAllFiles()` still runs on termination.
- [ ] `MiniEditorDrawer` stays a floating `ZStack` overlay (no `HSplitView`/`.inspector`), so no PTY reflow.
- [ ] `GhosttyTerminal` input uses `sendKey(_:)` / `paste(text:)`, not `sendText`.
- [ ] `.agents/rules/04-learned-patterns.md` consulted for touched subsystems.

## 4. macOS UI, Chrome & Responder Hygiene

- [ ] `ConchTheme` tokens only; `errorRose` only for error icons, `diffGreen`/`diffRed` only for git deltas.
- [ ] No `NSToolbar` in the hidden-titlebar window; sidebar toggle moves via `.offset(x:)`.
- [ ] No added chrome (footers, badges, title text, visible scrollbars).
- [ ] Shortcuts intact; overlays dismiss on `Esc`; focus does not fight Ghostty's responder chain.

## 5. Verification

- [ ] The tier required by `.agents/rules/01-verification-loop.md` ran (`./scripts/verify.sh` or `--full`) and passed cleanly.
- [ ] New pure logic and bug fixes have Swift Testing coverage.
