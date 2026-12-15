# macOS Design Standards (Calm Monochrome)

UI invariants for **Conch**. Full visual spec: `docs/PRD.md` section 3. Tokens: `Conch/Components/ConchTheme.swift`.

---

## 1. Token Discipline

- Read color tokens from `@Environment(\.conchPalette)` (`ConchPalette`: `ghosttyDark`, `tokyoNight`, `catppuccinMocha` — `canvas`, `sidebar`, `elevated`, `hairline`, `hairlineElevated`, `activeRow`, `hoverRow`, `textPrimary`, `textSecondary`, `textMuted`, `errorRose`, `diffGreen`, `diffRed`, `nsCanvas`, `nsTextPrimary`) alongside `ConchTheme` layout and animation constants. Never scatter inline RGB/hex values in views or import `TerminalConfigAdapter` into non-terminal slices for window background colors.
- `errorRose` is reserved for folder/tab icons in an error state (and armed revert confirmation). `diffGreen`/`diffRed` are reserved for git line deltas (`+N -M`).
- Use monospaced typography (SF Mono / JetBrains Mono) for workspace names, branches, tabs, and terminal chrome.

## 2. Window Chrome Hygiene

- `.windowStyle(.hiddenTitleBar)` with zero "Conch" title text anywhere.
- Unified top header strip of `ConchTheme.headerHeight` (32pt) extending behind the traffic lights.
- Never inject a raw `NSToolbar` into the hidden-titlebar window (`NSTitlebarContainerView` occludes SwiftUI buttons).
- The persistent sidebar toggle lives in `.overlay(alignment: .topLeading)` and moves with `.offset(x:)`, not `.padding(.leading:)` or `.position(x:y:)`.
- Mutate `appState.isSidebarVisible` inside `withAnimation(ConchTheme.sidebarAnimation)` (`.snappy(duration: 0.22, extraBounce: 0)`).

## 3. Workspace Sidebar & Zero Chrome Bloat

- Fixed width (`ConchTheme.sidebarWidth`, 224pt), animated via a trailing-aligned container with `.clipped()` so text never squishes or flickers.
- No footer, no Settings button (Settings is `⌘,` / menu bar only), no status dots, no accent bars.
- Row line 1: monochrome folder icon + directory name. Row line 2 (git repos only): branch + `+N -M`; omit it with zero gap for non-git directories.

## 4. Tab Bar & Diff Pill

- Collapsed-sidebar leading clearance: `ConchTheme.collapsedTabLeadingPadding` (`119pt` windowed), `ConchTheme.collapsedTabFullScreenLeadingPadding` (`51pt` full screen).
- Content-hugging tabs (min `84pt`, max `144pt`), `+` immediately after the last tab, no visible scrollbar. Hide `⌘1–9` hints first (`< 112pt`); only then scroll silently with a right-edge fade mask.
- The far-right `± N` pill shows the unstaged file count only and is hidden at 0.

## 5. Keyboard-First Ergonomics

- Preserve canonical shortcuts (`ConchApp.swift`): `⌘N` (New Window), `⌘⇧W` (Close Window), `⌘T`, `⌘W` (closes tab, or closes a secondary scratch window on its last tab), `⌘O` (Add Workspace), `⌘1–9` (tabs), `⌃⇧1–9` & `⌃⇧↑/↓` (workspaces), `⌃⇧←/→` (previous/next tab), `⌘F` / `⌘G` / `⌘⇧G` (scrollback search), `⌃R` (docked input bar reverse fuzzy history search—kept terminal-owned, never in `TerminalHostShortcuts`), `⌘K` (Quick Switcher), `⌘B` (toggle sidebar), `⌘⇧D` (Unstaged Changes), `⌘⇧C` (copy last command & output), `⌘,` (Settings), `Esc`.
- URLs and file paths stay plain and un-underlined until `⌘` is held and hovered.
- Floating overlays (`UnstagedChangesPopover`, `WorkspaceQuickSwitcher`, `TerminalSearchBar`, `HistorySearchPopoverView`, `AutocompletePopoverView` SwiftUI `ZStack` overlay, and planned `MiniEditorDrawer`) must respect responder-chain focus hygiene and dismiss on `Esc` or alternate-screen TUI entry.
