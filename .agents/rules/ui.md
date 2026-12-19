---
trigger: glob
globs: "*View.swift, *Bar.swift, *Popover.swift, *Switcher.swift, *Sidebar.swift, *Button.swift, *Glyph.swift, *Theme.swift, Conch/Components/**/*.swift"
description: >-
  Calm Monochrome visual token adherence, macOS hidden-titlebar window chrome,
  shortcut parity, focus hygiene, and accessibility standards for Conch UI.
---

# UI, macOS Chrome & Accessibility Standards (Calm Monochrome)

- **Visual Truth:** Follow `DESIGN.md` and `Conch/Components/ConchTheme.swift`. Read color tokens strictly from `@Environment(\.conchPalette)` (`ConchPalette`: `ghosttyDark`, `tokyoNight`, `catppuccinMocha` — including `nsCanvas` and `nsTextPrimary`) alongside `ConchTheme` layout and animation constants. Never scatter inline RGB/hex values in views or import `TerminalConfigAdapter` into non-terminal slices for window backgrounds.
- **Color Restraint:** `errorRose` is reserved for folder/tab icons in an error state and armed revert confirmations. `diffGreen` / `diffRed` are reserved for git line deltas (`+N -M`). Use monospaced typography (`SF Mono` / `JetBrains Mono`) for workspace names, branches, tabs, and terminal chrome, with `.monospacedDigit()` for aligned numeric counters.

## Window Chrome & Layout Hygiene

- `.windowStyle(.hiddenTitleBar)` with zero `"Conch"` title text anywhere in terminal windows. Unified top header strip of `ConchTheme.headerHeight` (`32pt`) extending behind traffic lights.
- Never inject a raw `NSToolbar` into the hidden-titlebar window (`NSTitlebarContainerView` occludes SwiftUI buttons).
- Persistent sidebar toggle lives in `.overlay(alignment: .topLeading)` and moves with `.offset(x:)`, never `.padding(.leading:)` or `.position(x:y:)`. Mutate `appState.isSidebarVisible` inside `withAnimation(ConchTheme.sidebarAnimation)`.
- Sidebar is fixed width (`ConchTheme.sidebarWidth`, `224pt`), animated via a trailing-aligned `.clipped()` container so text never squishes or flickers. Zero footer, zero Settings button (`⌘,` / menu bar only), zero status dots or accent bars. Omit row line 2 with zero gap for non-Git directories.
- Collapsed-sidebar tab clearance: `ConchTheme.collapsedTabLeadingPadding` (`119pt` windowed), `ConchTheme.collapsedTabFullScreenLeadingPadding` (`51pt` full screen). Content-hugging tabs (`84pt`–`144pt`), `+` immediately after the last tab, no visible scrollbar; hide `⌘1–9` hints first (`< 112pt`), then scroll silently with a right-edge fade mask.
- Far-right `± N` pill displays unstaged file count only and hides at `0`.

## Keyboard-First Ergonomics & Accessibility

- Preserve canonical shortcuts (`ConchApp.swift`) mirrored 1:1 in `TerminalHostShortcuts`: `⌘N` (New Window), `⌘⇧W` (Close Window), `⌘T`, `⌘W` (close tab, or close secondary scratch window on last tab), `⌘O` (Add Workspace), `⌘1–9` (tabs), `⌃⇧1–9` & `⌃⇧↑/↓` (workspaces), `⌘⇧[/]` (previous/next tab), `⌘F`/`⌘G`/`⌘⇧G` (scrollback search), `⌘K` (Quick Switcher), `⌘B` (toggle sidebar), `⌘⇧U` (Unstaged Changes), `⌘⇧C` (copy last command & output), `⌘,` (Settings), `Esc`. Keep `⌃R` terminal-owned (never in `TerminalHostShortcuts`).
- URLs and file paths remain plain and un-underlined until `⌘` is held and hovered.
- Floating overlays (`UnstagedChangesPopover`, `WorkspaceQuickSwitcher`, `TerminalSearchBar`, `HistorySearchPopoverView`, `AutocompletePopoverView`, planned `MiniEditorDrawer`) must respect responder-chain focus hygiene, avoid PTY reflow (`SIGWINCH`), and dismiss on `Esc` or alternate-screen TUI entry.
- Respect `@Environment(\.accessibilityReduceMotion)` on chrome transitions, maintain crisp contrast across all 3 dark palettes, provide `.accessibilityLabel` on icon-only buttons, and ensure explicit `.contentShape(Rectangle())` hit targets.
