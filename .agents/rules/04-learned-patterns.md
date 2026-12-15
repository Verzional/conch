# Living Post-Mortem & Empirical Patterns Ledger

> **Purpose**: Captures empirical framework quirks, platform traps, and post-mortems specific to **Conch**.
> **Loading Invariant**: Consult this ledger before modifying unfamiliar, stateful, or platform-sensitive subsystems. Append a new `LP-XXX` entry whenever an unexpected bug or framework trap is resolved.

---

## Learned Patterns Index

| ID     | Category         | Title                                   | Heuristic Summary                                                                                                         | Date Added |
| :----- | :--------------- | :-------------------------------------- | :------------------------------------------------------------------------------------------------------------------------ | :--------- |
| LP-001 | AppKit / Ghostty | GhosttyTerminal swallows host shortcuts | Ghostty's `performKeyEquivalent` claims Cmd/`⌃⇧` chords before the menu bar; route Conch and standard macOS shortcuts through `ConchTerminalView` | 2026-12-07 |
| LP-002 | AppKit / ViewBridge | `NSTextView` churn stalls `CursorUIViewService` | Keep one persistent `CommandInputTextView` per window, never wrap it in root animations, and never restyle on every keystroke | 2026-12-13 |
| LP-003 | Compositor / ProMotion | ProMotion Full Screen Direct Scanout stutter | Attach non-key 2×2 `DirectScanoutGuardWindow` only while settled in >60 Hz Full Screen; detach on transitions/exit | 2026-12-13 |
| LP-004 | OS Limits / Git Watcher | GUI `RLIMIT_NOFILE` (256) causes `EMFILE` git failures | Raise `RLIMIT_NOFILE` via `ProcessLimits`, drain pipes concurrently, distinguish transient `nil` from `.nonGit`, attach `FSEvents` lazily | 2026-12-13 |
| LP-005 | Persistence / SQLite | Unbooted tabs wipe scrollback & early FK drops | Guard quit capture with `hasCompletedInitialBoot`/`hasUserCommandActivity`, flush atomically, queue `pendingCommands` | 2026-12-13 |
| LP-006 | Performance / Persistence | Quadratic scrollback sanitizer beach-balls quit & Agent exit | Sanitize via contiguous `[UInt8]`, read only the file tail, keep capture I/O off `@MainActor`, skip clean tabs on quit | 2026-12-14 |

---

## Entry Template

```markdown
### LP-XXX: <Concise Pattern Title>

- **Context / Problem**: <What failed, symptoms, error codes, or subtle trap encountered.>
- **Bad Pattern**: <What causes the issue.>
- **Rule / Good Pattern**: <Exact invariant or pattern to follow.>
```

---

## Entries

### LP-001: GhosttyTerminal swallows host shortcuts

- **Context / Problem**: Only `⌘B` worked; `⌘N`, `⌘⇧W`, `⌘T`, `⌘W`, `⌘O`, `⌘K`, `⌘1–9`, `⌘,`, `⌘F`, `⌘G`, `⌘⇧G`, `⌘⇧D`, `⌘⇧C`, `⌃⇧` navigation chords (`⌃⇧1–9`, `⌃⇧↑/↓`, `⌃⇧←/→`), and standard macOS app chords (`⌘Q`, `⌘H`, `⌘M`, `⌘⌥H`, `⌘⌃F`) did nothing while a terminal had focus. `AppTerminalView.performKeyEquivalent(with:)` asks Ghostty whether the chord is one of its own bindings (`ghostty_surface_key_is_binding`) and consumes it before AppKit reaches the SwiftUI menu bar. Ghostty's default macOS keymap binds most of those chords (including `super+q = quit`, which `libghostty-spm` does not wire to `NSApp.terminate`).
- **Bad Pattern**: Adding `.keyboardShortcut` menu commands or relying on standard macOS app shortcuts and assuming they fire while a `TerminalSurfaceView` is first responder—or putting terminal-owned chords like `⌃R` into `TerminalHostShortcuts` where they would break raw PTY / TUI tools (`vim`, `fzf`, `agy`, `ssh`).
- **Rule / Good Pattern**: Terminal surfaces are created through `ConchTerminalView` (configured via `TerminalViewState.makePlatformView` in `TerminalSurfaceBootstrapper`), which returns `false` from `performKeyEquivalent` for chords listed in `TerminalHostShortcuts`. Whenever a new menu shortcut or system chord is added, add it to `TerminalHostShortcuts` and its unit test in the same change. Keep `⌃R` strictly out of `TerminalHostShortcuts` (intercepted only in `CommandInputTextView` while the docked input bar is first responder) so raw PTYs/TUIs preserve native `⌃R`.

### LP-002: `NSTextView` churn & root animations stall `CursorUIViewService`

- **Context / Problem**: On macOS 14–27, `NSTextView` hosts an out-of-process `NSTextInsertionIndicator` (`NSRemoteView` inside `CursorUIViewService.xpc`, 30 MB Jetsam limit). Repeatedly mounting/dismantling `CommandInputTextView` across tab switches and command handoffs, mutating `insertionPointColor` on every keystroke, or running root `NSAnimationContext` layout animations (`$isFullScreen.animation(...)` or animated parent frames) triggered ViewBridge `NSViewServiceMarshal bootstrap:withReply:` and `NSVB_ViewServiceImplicitAnimationDecodingProxy` geometry ping-pong storms — spiking `CursorUIViewService` to ~93% CPU and 1.7 GB peak RAM and cascading into `WindowServer` / shutdown stalls.
- **Bad Pattern**: Conditionally mounting/destroying `TerminalInputBar` per `TerminalLeafView`, passing animated bindings (`$isFullScreen.animation(...)`) to root window observers, calling `applyStyling` (`insertionPointColor` / `textStorage`) inside `Coordinator.textDidChange`, or dispatching async `makeFirstResponder(nil)` calls that race with `requestFocusIfNeeded`.
- **Rule / Good Pattern**: Keep strictly ONE persistent `CommandInputTextView` hosted at `TerminalHostView` (hidden via `isHidden` / opacity rather than destroyed), clear `NSTextInsertionIndicator.automaticModeOptions` on macOS 14+, disable implicit `CATransaction` / `NSAnimationContext` inside `setFrameSize` / `setFrameOrigin`, scope Full Screen / sidebar offset animations strictly to chrome views (`TabBarView`, sidebar toggle overlay), and only re-apply styling when `font` or `textColor` actually changes.

### LP-003: ProMotion native Full Screen triggers Direct Scanout stutter

- **Context / Problem**: On 120 Hz ProMotion MacBooks, native macOS Full Screen over Ghostty's `CAMetalLayer` causes WindowServer to enter a Direct Scanout path that stutters tab drags, animations, and macOS's own top menu bar even while Conch sits idle at <2% CPU.
- **Bad Pattern**: Relying on `CVDisplayLink` / `CALayer` animation pulses (burns CPU/GPU) or leaving a ProMotion Full Screen window unguarded.
- **Rule / Good Pattern**: `WindowFullScreenReader` attaches `DirectScanoutGuardWindow` (a 2x2 borderless, `alpha = 0.01`, non-key/non-main, `ignoresMouseEvents = true` child `NSWindow` with `.fullScreenAuxiliary`) strictly when settled in Full Screen on displays with `maximumFramesPerSecond > 60`, detaching it during enter/exit transitions, screen changes, and close.

### LP-004: GUI `RLIMIT_NOFILE` (256) causes `EMFILE` git failures and false `.nonGit` downgrades

- **Context / Problem**: macOS GUI apps launched via `launchd` inherit a soft file-descriptor limit of 256. Multiple Ghostty PTY surfaces, SQLite WAL files, FSEvents streams, and concurrent `git` subprocess pipes exhaust 256 FDs, causing `Process.run()` to fail with `EMFILE`—which previously made `WorkspaceWatcher` misclassify real Git repos as `.nonGit`. Watching `~` unconditionally also flooded `FSEvents` with `~/Library` writes.
- **Bad Pattern**: Leaving the default soft FD limit untouched, starting recursive `FSEventStream`s before confirming a folder is a Git repo, or collapsing transient subprocess failures/timeouts into `.nonGit`.
- **Rule / Good Pattern**: Raise `RLIMIT_NOFILE` at startup via `ProcessLimits.raiseFileDescriptorLimit()`, close parent pipe write ends immediately after `process.run()`, drain `stdout` and `stderr` concurrently before resuming on `terminationHandler`, return `nil` (retryable transient failure) separately from `.nonGit`, and attach `FSEventStreamHandle` lazily only after `snapshot.branch != nil`.

### LP-005: Unbooted tabs wipe persisted SQLite scrollback and early commands hit FK drops

- **Context / Problem**: Capturing scrollback on quit from a tab that never finished booting reads an empty screen and overwrites previously saved scrollback in `tab_scrollback`. Separately, recording a command in `command_history` before the initial `workspaces` row commits fails `FOREIGN KEY` constraints (`PRAGMA foreign_keys = ON`).
- **Bad Pattern**: Capturing scrollback from all mounted tabs unconditionally on quit, saving session metadata and scrollbacks in separate transactions, or ignoring FK insert failures on early commands.
- **Rule / Good Pattern**: Only capture scrollback when `tab.hasCompletedInitialBoot == true`, only delete scrollback on empty capture when `tab.hasUserCommandActivity == true`, commit session metadata + scrollbacks atomically in one WAL transaction (`saveSessionAndScrollbacksSync`), and buffer early `recordCommand` calls in a bounded `pendingCommands` queue flushed on snapshot commit.


### LP-006: Quadratic scrollback sanitizer beach-balls quit and Agent exit

- **Context / Problem**: A `cpu_resource.diag` showed Conch's main thread at 97% CPU for 90 s inside `TerminalScrollbackCodec.filterEscapeSequencesKeepingSGR` → `String.UnicodeScalarView.append(contentsOf:)` → `String.+` → `_platform_memmove`, reached from `TerminalLeafView.scheduleScrollbackSnapshotSave()` after a command (e.g. an `agy` session) finished. Each SGR sequence copied the whole accumulated string (O(N²)) over megabytes of colorful scrollback, and the same capture ran for every booted tab on `⌘Q`.
- **Bad Pattern**: Building output through `String` / `String.UnicodeScalarView` appends in a loop, reading a full multi-MB Ghostty scrollback dump on `@MainActor`, and re-capturing clean tabs at quit time.
- **Rule / Good Pattern**: Sanitize over contiguous `[UInt8]` in a single linear pass, read only the tail of Ghostty's dump (`readTailForPersistence`), do file reads + sanitizing + SQLite writes off `@MainActor` (only the `performBindingAction` dump request stays on main), track per-tab `scrollbackGeneration` so quit only captures dirty tabs, and keep the quit-time SQLite `busy_timeout` short.
