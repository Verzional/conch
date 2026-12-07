# Living Post-Mortem & Empirical Patterns Ledger

> **Purpose**: Captures empirical framework quirks, platform traps, and post-mortems specific to **Conch**.
> **Loading Invariant**: Consult this ledger before modifying unfamiliar, stateful, or platform-sensitive subsystems. Append a new `LP-XXX` entry whenever an unexpected bug or framework trap is resolved.

---

## Learned Patterns Index

| ID     | Category         | Title                                   | Heuristic Summary                                                                                                         | Date Added |
| :----- | :--------------- | :-------------------------------------- | :------------------------------------------------------------------------------------------------------------------------ | :--------- |
| LP-001 | AppKit / Ghostty | GhosttyTerminal swallows host shortcuts | Ghostty's `performKeyEquivalent` claims Cmd chords before the menu bar; route Conch shortcuts through `ConchTerminalView` | 2026-12-07 |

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
