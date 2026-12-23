---
trigger: model_decision
description: >-
  Empirical post-mortems and platform/framework traps (LP-001 through LP-008)
  specific to Conch. Consult before modifying Ghostty, AppKit/ViewBridge,
  ProMotion Full Screen, FSEvents/git, SQLite, scrollback, shell integration,
  or multi-window code, and append a new entry after resolving any non-obvious bug.
---

# Learned Patterns Ledger (`LP-XXX`)

> Keep entries concise (<= 6 lines each). Prune or archive obsolete entries if this ledger exceeds 25 patterns to prevent context bloat.

| ID | Category | Title | Heuristic Summary | Date |
| :-- | :-- | :-- | :-- | :-- |
| LP-001 | AppKit / Ghostty | GhosttyTerminal swallows host shortcuts | Route Conch & macOS chords via `ConchTerminalView` (`TerminalHostShortcuts`); keep `⌃R` terminal-owned | 2026-12-07 |
| LP-002 | AppKit / ViewBridge | `NSTextView` churn stalls `CursorUIViewService` | One persistent `CommandInputTextView` per window; never wrap in root animations or restyle per keystroke | 2026-12-13 |
| LP-003 | Compositor / ProMotion | ProMotion Full Screen Direct Scanout stutter | Attach non-key 2×2 `DirectScanoutGuardWindow` only while settled in >60 Hz Full Screen; detach on transitions | 2026-12-13 |
| LP-004 | OS Limits / Git Watcher | GUI `RLIMIT_NOFILE` (256) causes `EMFILE` git failures | Raise `RLIMIT_NOFILE` via `ProcessLimits`, drain pipes concurrently, split `nil` vs `.nonGit`, attach `FSEvents` lazily | 2026-12-13 |
| LP-005 | Persistence / SQLite | Unbooted tabs wipe scrollback & early FK drops | Guard quit capture with boot/activity flags, flush atomically, queue `pendingCommands` | 2026-12-13 |
| LP-006 | Performance / Persistence | Quadratic scrollback sanitizer beach-balls quit & Agent exit | Sanitize linearly over `[UInt8]`, read file tail off `@MainActor`, skip clean tabs on quit | 2026-12-14 |
| LP-007 | AppKit / Multi-Window | Global window lookups mis-target sheets, alerts & Settings focus | Target the owning session `NSWindow` for sheets/notifications, check `window.isKeyWindow`, reset Settings focus per open | 2026-12-15 |
| LP-008 | Shell Integration / Reflow | Restored-scrollback 2D reflow & cross-shell footguns | Track `blank_above` + stripped widths + live `stty size`; guard fish/zsh/bash 3.2 parsing quirks | 2026-12-19 |

## Entry Template

### LP-XXX: [Concise Pattern Title]

- **Context / Problem:** [What failed, error codes encountered, or subtle platform/framework trap.]
- **Bad Pattern:** [What causes the issue.]
- **Rule / Good Pattern:** [Exact invariant or pattern to follow.]

---

## Entries

### LP-001: GhosttyTerminal swallows host shortcuts

- **Context / Problem:** `AppTerminalView.performKeyEquivalent(with:)` checks `ghostty_surface_key_is_binding` and consumes Cmd/`⌃⇧` chords (`⌘N`, `⌘⇧W`, `⌘T`, `⌘W`, `⌘O`, `⌘D`, `⌘[`, `⌘]`, `⌘⌥←↑↓→`, `⌘P`, `⌘K`, `⌘=`/`⌘+`/`⌘-`/`⌘0`, `⌘B`, `⌘1–9`, `⌘,`, `⌘⇧,`, `⌘F`/`⌘G`/`⌘⇧G`, `⌘⇧D`, `⌘⇧↩`, `⌘⌃=`, `⌘⇧U`, `⌘⇧C`, `⌘⇧[`, `⌘⇧]`, `⌘/`, `⌃⇧W`, `⌃⇧1–9`, `⌃⇧↑/↓`, and macOS `⌘Q`/`⌘H`/`⌘M`/`⌘⌥H`/`⌘⌃F`) before AppKit reaches the SwiftUI menu bar.
- **Bad Pattern:** Adding `.keyboardShortcut` menu commands without mirroring them in `TerminalHostShortcuts`—or adding terminal-owned chords like `⌃R` to `TerminalHostShortcuts` where they break raw PTY/TUI apps (`vim`, `fzf`, `agy`, `ssh`).
- **Rule / Good Pattern:** `ConchTerminalView` (configured via `TerminalViewState.makePlatformView` in `TerminalSurfaceBootstrapper`) returns `false` from `performKeyEquivalent` for `TerminalHostShortcuts`. Mirror every new menu/system chord 1:1 with tests; keep `⌃R` intercepted strictly in `CommandInputTextView`.

### LP-002: `NSTextView` churn & root animations stall `CursorUIViewService`

- **Context / Problem:** On macOS 14+, `NSTextView` hosts an out-of-process `NSTextInsertionIndicator` (`CursorUIViewService.xpc`, 30 MB Jetsam limit). Dismantling/recreating `CommandInputTextView`, mutating `insertionPointColor` on every keystroke, or wrapping it in root `NSAnimationContext` fences spiked `CursorUIViewService` to ~93% CPU / 1.7 GB RAM and wedged `WindowServer`.
- **Bad Pattern:** Conditionally mounting `TerminalInputBar` per tab, passing animated bindings (`$isFullScreen.animation(...)`) to root observers, calling `applyStyling` inside `textDidChange`, or racing async `makeFirstResponder(nil)` with focus acquisition.
- **Rule / Good Pattern:** Keep strictly one persistent `CommandInputTextView` per window in `TerminalHostView`, clear `NSTextInsertionIndicator.automaticModeOptions` on macOS 14+, disable implicit `CATransaction`/`NSAnimationContext` in `setFrameSize`/`setFrameOrigin`, resign `firstResponder` in `TerminalCommandEditor` when `isFocused` becomes `false` even while `isVisible == true`, use `NSTextField` (shared field editor) for text-input overlays instead of SwiftUI `TextField` / extra `NSTextView`s, scope chrome animations strictly to chrome overlays, and only restyle when font/color changes.

### LP-003: ProMotion native Full Screen triggers Direct Scanout stutter

- **Context / Problem:** On 120 Hz ProMotion MacBooks, native macOS Full Screen over Ghostty's `CAMetalLayer` enters a WindowServer Direct Scanout path that stutters tab drags, animations, and macOS's top menu bar while Conch sits at <2% CPU.
- **Bad Pattern:** Running `CVDisplayLink`/`CALayer` animation pulses (burns CPU/GPU) or leaving ProMotion Full Screen unguarded.
- **Rule / Good Pattern:** `WindowFullScreenReader` attaches `DirectScanoutGuardWindow` (2×2 borderless, `alpha = 0.01`, non-key/non-main, `ignoresMouseEvents = true`, `.fullScreenAuxiliary`) strictly while settled in Full Screen on `>60 Hz` displays, detaching on transitions, screen changes, and close.

### LP-004: GUI `RLIMIT_NOFILE` (256) causes `EMFILE` git failures and false `.nonGit` downgrades

- **Context / Problem:** `launchd` GUI apps inherit a 256 soft FD limit. PTYs, SQLite WAL files, FSEvents, and concurrent `git` pipes exhaust 256 FDs (`EMFILE`), misclassifying Git repos as `.nonGit`; watching `~` unconditionally also flooded FSEvents with `~/Library`.
- **Bad Pattern:** Leaving the 256 FD limit untouched, starting recursive `FSEventStream`s before confirming a Git repo, or collapsing transient subprocess failures/timeouts into `.nonGit`.
- **Rule / Good Pattern:** Call `ProcessLimits.raiseFileDescriptorLimit()` once at launch, close parent pipe write ends after `process.run()`, drain `stdout`+`stderr` concurrently before `terminationHandler`, return `nil` separately from `.nonGit`, and attach `FSEventStreamHandle` lazily only when `snapshot.branch != nil`.

### LP-005: Unbooted tabs wipe persisted SQLite scrollback and early commands hit FK drops

- **Context / Problem:** Capturing scrollback on quit from an unbooted `TerminalPane` reads an empty screen and overwrites saved `pane_scrollback` (schema v4); recording commands before `workspaces` commits violates `PRAGMA foreign_keys = ON`.
- **Bad Pattern:** Capturing scrollback from all panes unconditionally on quit, splitting metadata and scrollback transactions, or ignoring FK insert failures.
- **Rule / Good Pattern:** Capture scrollback only when `TerminalPane.hasCompletedInitialBoot == true`, clear saved scrollback on empty capture only when `TerminalPane.hasUserCommandActivity == true`, commit metadata + scrollbacks + queued `pendingCommands` atomically in `saveSessionAndScrollbacksSync`, and never write from secondary scratch windows (`!persistsSession`).

### LP-006: Quadratic scrollback sanitizer beach-balls quit and Agent exit

- **Context / Problem:** `TerminalScrollbackCodec` previously built filtered output via `String.UnicodeScalarView.append(contentsOf:)` (O(N²) `memmove`), freezing `@MainActor` at 97% CPU for 90s on large colorful scrollback after Agent exits and on `⌘Q`.
- **Bad Pattern:** Appending slices via `String` in a loop, reading multi-MB Ghostty dumps on `@MainActor`, and re-capturing clean panes on quit.
- **Rule / Good Pattern:** Sanitize linearly over contiguous `[UInt8]`, read only the dump tail off `@MainActor` (only `performBindingAction` runs on main), track per-pane `TerminalPane.scrollbackGeneration` so quit captures only dirty panes, and keep quit SQLite `busy_timeout` short.

### LP-007: Global window lookups mis-target sheets, alerts, and reused Settings windows

- **Context / Problem:** With multiple windows (`⌘N`) and `Settings` (`⌘,`), `NSApp.keyWindow` attached `⌘O` sheets to `Settings`, `NotificationCoordinator` unconditionally raised Window 1 before `onSelectTab`, active tabs in non-key Conch windows suppressed notifications, and SwiftUI reused the `Settings` `NSWindow` without re-clearing initial focus.
- **Bad Pattern:** Using `NSApp.keyWindow` / `primaryAppWindow()` instead of session-owned `NSWindow`s, ignoring `window.isKeyWindow` for frontmost tab checks, or gating Settings focus reset on a one-shot boolean.
- **Rule / Good Pattern:** Resolve sheets and notification focus through `AppWindowCoordinator`'s per-session `NSWindow`, gate alert suppression on `isActive && (window?.isKeyWindow ?? true)`, and reset Settings initial `firstResponder` per `openGeneration` + `NSWindow.willCloseNotification`.

### LP-008: Restored-scrollback 2D reflow & cross-shell footguns

- **Context / Problem:** Restored scrollback wrapped incorrectly on startup `SIGWINCH` and tripped subtle differences across `fish`, `zsh` (`nounset`), and macOS `/bin/bash 3.2`.
- **Bad Pattern:** Anchoring bottom padding with a static line count or DSR `\e[6n`, using fish `eval --` / unquoted `(string join \n ...)` / block-scoped `read -l` inside `if` / unsplit `XDG_DATA_DIRS`, or leaving unguarded `$PROMPT`/`$RPROMPT` in `zsh` and raw `trap -p WINCH` parsing in bash 3.2.
- **Rule / Good Pattern:** Track `blank_above` + ANSI-stripped line lengths and query live `stty size` (with `IFS=' '` splitting); pipe fish `string join \n` to `string collect`, split `XDG_DATA_DIRS` on `:`, hoist `read -l` above `if`, avoid `eval --`; use `${PROMPT-}`/`${RPROMPT-}` and `[[ -z "${VAR:-}" ]]` in `zsh`; parse `trap -p WINCH` with `set --` in bash 3.2.
