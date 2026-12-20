---
trigger: glob
globs: "*View.swift, *Bar.swift, *Popover.swift, *Switcher.swift, *Sidebar.swift, *Button.swift, *Glyph.swift, *Theme.swift, Conch/Components/**/*.swift"
description: >-
  Calm Monochrome token rules, hidden-titlebar chrome traps, shortcut parity,
  and AppKit overlay focus hygiene for Conch UI.
---

# UI, macOS Chrome & Accessibility Standards

> Palette hexes, chrome dimensions, and the full shortcut table live in `DESIGN.md`, `Conch/Components/ConchTheme.swift`, `ConchApp.swift`, and `docs/PRD.md` — do not duplicate numbers here.

## Theme & Color Restraint

- Read tokens strictly from `@Environment(\.conchPalette)` across all **14 presets (7 dark + 7 light)** (default `conchAbyss` / `conchPearl`, live `NSWindow` appearance sync via `WindowBackgroundSync`). Never scatter inline RGB/hex or import `TerminalConfigAdapter` into non-terminal slices.
- `errorRose` is strictly for error-state folder/tab icons. `diffGreen`/`diffRed` are strictly for git `+N -M` deltas. Split-pane focus uses `unfocusedPaneScrim` only.

## Hidden-Titlebar Chrome

- `.windowStyle(.hiddenTitleBar)` with zero `"Conch"` title text in terminal windows and zero `NSToolbar`.
- Sidebar toggle lives in `.overlay(alignment: .topLeading)` and moves with `.offset(x:)` (never `.padding`/`.position`) under `ConchTheme.sidebarAnimation`.
- Sidebar is trailing-aligned and `.clipped()`, footerless, with non-Git line 2 omitted at zero gap. Hide the `± N` pill at `0`.

## Focus, Shortcuts & Overlays

- Mirror every `.keyboardShortcut(...)` and standard macOS app chord 1:1 in `TerminalHostShortcuts`; keep `⌃R`, `⌘⇧←/→`, and `⌃⇧←/→` terminal-owned.
- Interactive text-input overlays (`WorkspaceQuickSwitcher`, `TerminalSearchBar`, `HistorySearchPopoverView`) must use a borderless AppKit `NSTextField` (shared field editor, `LP-002` safe) gated on `window.isKeyWindow` (`LP-007`), never SwiftUI `TextField` + `@FocusState`.
- Keep overlays zero-reflow (no `SIGWINCH`), `Esc`-dismissible, plain un-underlined links until `⌘`-hover, `accessibilityReduceMotion`-aware, `.accessibilityLabel` on icon-only buttons, and `.contentShape(Rectangle())` hit targets.
