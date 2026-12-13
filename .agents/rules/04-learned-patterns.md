# Living Post-Mortem & Empirical Patterns Ledger

> **Purpose**: Captures empirical framework quirks, platform traps, and post-mortems specific to **Conch**.
> **Loading Invariant**: Consult this ledger before modifying unfamiliar, stateful, or platform-sensitive subsystems. Append a new `LP-XXX` entry whenever an unexpected bug or framework trap is resolved.

---

## Learned Patterns Index

| ID     | Category         | Title                                   | Heuristic Summary                                                                                                         | Date Added |
| :----- | :--------------- | :-------------------------------------- | :------------------------------------------------------------------------------------------------------------------------ | :--------- |
| LP-001 | AppKit / Ghostty | GhosttyTerminal swallows host shortcuts | Ghostty's `performKeyEquivalent` claims Cmd chords before the menu bar; route Conch shortcuts through `ConchTerminalView` | 2026-12-07 |
| LP-002 | AppKit / ViewBridge | `NSTextView` churn stalls `CursorUIViewService` | Keep one persistent `CommandInputTextView` per window, never wrap it in root animations, and never restyle on every keystroke | 2026-12-13 |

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

- **Context / Problem**: Only `⌘B` worked; `⌘T`, `⌘W`, `⌘K`, `⌘1–9`, `⌘,`, `⌘⇧D`, and `⌘⌥↑/↓` did nothing while a terminal had focus. `AppTerminalView.performKeyEquivalent(with:)` asks Ghostty whether the chord is one of its own bindings (`ghostty_surface_key_is_binding`) and consumes it before AppKit reaches the SwiftUI menu bar. Ghostty's default macOS keymap binds most of those Cmd chords.
- **Bad Pattern**: Adding `.keyboardShortcut` menu commands and assuming they fire while a `TerminalSurfaceView` is first responder.
- **Rule / Good Pattern**: Terminal surfaces are created through `ConchTerminalView` (set via `TerminalViewState.makePlatformView` in `TerminalLeafView`), which returns `false` from `performKeyEquivalent` for chords listed in `TerminalHostShortcuts`. Whenever a new menu shortcut is added (for example `⌘⇧C`, `⌘S`), add it to `TerminalHostShortcuts` and its unit test in the same change.

### LP-002: `NSTextView` churn & root animations stall `CursorUIViewService`

- **Context / Problem**: On macOS 14–27, `NSTextView` hosts an out-of-process `NSTextInsertionIndicator` (`NSRemoteView` inside `CursorUIViewService.xpc`, 30 MB Jetsam limit). Repeatedly mounting/dismantling `CommandInputTextView` across tab switches and command handoffs, mutating `insertionPointColor` on every keystroke, or running root `NSAnimationContext` layout animations (`$isFullScreen.animation(...)` or animated parent frames) triggered ViewBridge `NSViewServiceMarshal bootstrap:withReply:` and `NSVB_ViewServiceImplicitAnimationDecodingProxy` geometry ping-pong storms — spiking `CursorUIViewService` to ~93% CPU and 1.7 GB peak RAM and cascading into `WindowServer` / shutdown stalls.
- **Bad Pattern**: Conditionally mounting/destroying `TerminalInputBar` per `TerminalLeafView`, passing animated bindings (`$isFullScreen.animation(...)`) to root window observers, calling `applyStyling` (`insertionPointColor` / `textStorage`) inside `Coordinator.textDidChange`, or dispatching async `makeFirstResponder(nil)` calls that race with `requestFocusIfNeeded`.
- **Rule / Good Pattern**: Keep strictly ONE persistent `CommandInputTextView` hosted at `TerminalHostView` (hidden via `isHidden` / opacity rather than destroyed), clear `NSTextInsertionIndicator.automaticModeOptions` on macOS 14+, disable implicit `CATransaction` / `NSAnimationContext` inside `setFrameSize` / `setFrameOrigin`, scope Full Screen / sidebar offset animations strictly to chrome views (`TabBarView`, sidebar toggle overlay), and only re-apply styling when `font` or `textColor` actually changes.
