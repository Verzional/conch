# DESIGN.md — Conch Apple Design Tokens

> Token-only visual spec for SwiftUI/AppKit (`Conch/Components/ConchTheme.swift`). Zero HTML/CSS.

## Color Palettes (`@Environment(\.conchPalette)`)

All views read semantic tokens from `ConchPalette` (switched live via `AppState.effectiveTheme`, resolving built-in `ConchConfig.theme` presets directly, pairing dark ↔ light automatically when `follow_system_appearance = true`, or resolving custom themes via `ConchPalette.derived(from:)`). Window backgrounds (`NSWindow.backgroundColor`) use `palette.nsCanvas` and per-window `NSWindow.appearance` (never global `NSApp.appearance`); AppKit text views use `palette.nsTextPrimary`.

For user-provided custom themes in `~/.config/conch/themes/`, `ConchPalette.derived(from:)` automatically classifies dark vs. light polarity from WCAG relative luminance of `background` (`> 0.35`) and derives `sidebar`, `elevated`, hairlines, row states, text hierarchy, `errorRose`, `diffGreen`, `diffRed`, and AppKit colors from `background`, `foreground`, and ANSI red/green to match Conch's Calm Monochrome contrast hierarchy.

### Dark Palettes (7)

| Token | Conch Abyss (`conchAbyss`, default) | Ghostty Dark (`ghosttyDark`) | Tokyo Night (`tokyoNight`) | Catppuccin Mocha (`catppuccinMocha`) | Dracula (`dracula`) | Night Owl (`nightOwl`) | Gruvbox Dark (`gruvboxDark`) | Usage |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `canvas` / `nsCanvas` | `#161520` | `#282C34` | `#1A1B26` | `#1E1E2E` | `#282A36` | `#011627` | `#282828` | Terminal surface, tab bar, Settings canvas & titlebar |
| `sidebar` | `#111019` | `#21252B` | `#16161E` | `#181825` | `#21222C` | `#01111D` | `#1D2021` | Workspace sidebar & input well backgrounds |
| `elevated` | `#1E1D2B` | `#2F343F` | `#1F2335` | `#242436` | `#343746` | `#0B2942` | `#3C3836` | Floating popovers, pills, monochrome controls |
| `hairline` | `#D4D0EC @ 8.5%` | `white @ 8%` | `#C0CAF5 @ 8%` | `#CDD6F4 @ 8%` | `#F8F8F2 @ 8%` | `#D6DEEB @ 9%` | `#EBDBB2 @ 9%` | 1pt structural dividers & resting borders |
| `hairlineElevated` | `#D4D0EC @ 16%` | `white @ 14%` | `#C0CAF5 @ 13%` | `#CDD6F4 @ 13%` | `#F8F8F2 @ 14%` | `#D6DEEB @ 16%` | `#EBDBB2 @ 15%` | Active tab pill border, focused inputs, popover borders |
| `activeRow` | `#CFC9ED @ 8%` | `white @ 7.5%` | `#C0CAF5 @ 7.5%` | `#CDD6F4 @ 7.5%` | `#F8F8F2 @ 8%` | `#D6DEEB @ 8%` | `#EBDBB2 @ 8%` | Active workspace row, active tab/scope pill |
| `hoverRow` | `#CFC9ED @ 4.5%` | `white @ 4%` | `#C0CAF5 @ 4%` | `#CDD6F4 @ 4%` | `#F8F8F2 @ 4%` | `#D6DEEB @ 4%` | `#EBDBB2 @ 4%` | Hover row and button fill |
| `textPrimary` / `nsTextPrimary` | `#E6E4F0 @ 95%` | `white @ 94%` | `#C0CAF5 @ 94%` | `#CDD6F4 @ 94%` | `#F8F8F2 @ 95%` | `#D6DEEB @ 95%` | `#EBDBB2 @ 95%` | Active titles, terminal/input text |
| `textSecondary` | `#A8A4BD @ 82%` | `#C4C8C6 @ 74%` | `#A9B1D6 @ 68%` | `#BAC2DE @ 68%` | `#F8F8F2 @ 68%` | `#80A4C2 @ 82%` | `#BDAE93 @ 80%` | Inactive tabs, secondary labels |
| `textMuted` | `#716D87 @ 86%` | `#C4C8C6 @ 46%` | `#A9B1D6 @ 42%` | `#BAC2DE @ 42%` | `#6272A4 @ 92%` | `#5F7E97 @ 85%` | `#928374 @ 88%` | Section headers, shortcut hints, placeholders |
| `errorRose` | `#F46A9B` | `#CC6566` | `#F7768E` | `#F38BA8` | `#FF5555` | `#EF5350` | `#FB4934` | Error tint on folder/tab icons ONLY |
| `diffGreen` | `#7CE0B8 @ 95%` | `#B6BD68 @ 95%` | `#9ECE6A @ 95%` | `#A6E3A1 @ 95%` | `#50FA7B @ 95%` | `#22DA6E @ 95%` | `#B8BB26 @ 95%` | Git `+N` additions ONLY |
| `diffRed` | `#F46A9B @ 95%` | `#CC6566 @ 95%` | `#F7768E @ 95%` | `#F38BA8 @ 95%` | `#FF5555 @ 95%` | `#EF5350 @ 95%` | `#FB4934 @ 95%` | Git `-M` deletions ONLY |
| `unfocusedPaneScrim` | `black @ 24%` | `black @ 24%` | `black @ 24%` | `black @ 24%` | `black @ 24%` | `black @ 24%` | `black @ 24%` | Sole split-pane focus indicator (unfocused dimming scrim) |

### Light Palettes (7)

| Token | Conch Pearl (`conchPearl`) | Tomorrow Light (`tomorrowLight`) | Tokyo Night Day (`tokyoNightDay`) | Catppuccin Latte (`catppuccinLatte`) | Alucard (`alucard`) | Light Owl (`lightOwl`) | Gruvbox Light (`gruvboxLight`) | Usage |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `canvas` / `nsCanvas` | `#FAF8F6` | `#FFFFFF` | `#E1E2E7` | `#EFF1F5` | `#FFFBEB` | `#FBFBFB` | `#FBF1C7` | Terminal surface, tab bar, Settings canvas & titlebar |
| `sidebar` | `#F1ECE8` | `#F3F3F3` | `#D0D5E3` | `#E6E9EF` | `#ECE9DF` | `#F0F0F0` | `#EBDBB2` | Workspace sidebar & input well backgrounds |
| `elevated` | `#FFFFFF` | `#EFEFEF` | `#EBECEF` | `#F7F8FB` | `#EFEDDC` | `#FFFFFF` | `#F9F5D7` | Floating popovers, pills, monochrome controls |
| `hairline` | `#3D3552 @ 11%` | `#4D4D4C @ 11%` | `#3760BF @ 12%` | `#4C4F69 @ 12%` | `#6C664B @ 16%` | `#403F53 @ 11%` | `#3C3836 @ 12%` | 1pt structural dividers & resting borders |
| `hairlineElevated` | `#3D3552 @ 21%` | `#4D4D4C @ 21%` | `#3760BF @ 22%` | `#4C4F69 @ 22%` | `#6C664B @ 28%` | `#403F53 @ 21%` | `#3C3836 @ 22%` | Active tab pill border, focused inputs, popover borders |
| `activeRow` | `#3D3552 @ 8%` | `#4D4D4C @ 8%` | `#3760BF @ 9%` | `#4C4F69 @ 9%` | `#6C664B @ 10%` | `#403F53 @ 8%` | `#3C3836 @ 8.5%` | Active workspace row, active tab/scope pill |
| `hoverRow` | `#3D3552 @ 4.5%` | `#4D4D4C @ 4.5%` | `#3760BF @ 5%` | `#4C4F69 @ 4.5%` | `#6C664B @ 5.5%` | `#403F53 @ 4.5%` | `#3C3836 @ 4.5%` | Hover row and button fill |
| `textPrimary` / `nsTextPrimary` | `#231F30 @ 95%` | `#4D4D4C @ 96%` | `#3760BF @ 96%` | `#4C4F69 @ 96%` | `#1F1F1F @ 96%` | `#403F53 @ 96%` | `#3C3836 @ 96%` | Active titles, terminal/input text |
| `textSecondary` | `#544D68 @ 86%` | `#4D4D4C @ 76%` | `#6172B0 @ 88%` | `#5C5F77 @ 78%` | `#1F1F1F @ 74%` | `#403F53 @ 76%` | `#504945 @ 82%` | Inactive tabs, secondary labels |
| `textMuted` | `#847D99 @ 86%` | `#8E908C @ 92%` | `#6172B0 @ 62%` | `#6C6F85 @ 62%` | `#6C664B @ 88%` | `#989FB1 @ 95%` | `#7C6F64 @ 82%` | Section headers, shortcut hints, placeholders |
| `errorRose` | `#C43D67` | `#C82829` | `#F52A65` | `#D20F39` | `#CB3A2A` | `#DE3D3B` | `#9D0006` | Error tint on folder/tab icons ONLY |
| `diffGreen` | `#1F7C5A @ 95%` | `#718C00 @ 95%` | `#587539 @ 95%` | `#40A02B @ 95%` | `#14710A @ 95%` | `#08916A @ 95%` | `#79740E @ 95%` | Git `+N` additions ONLY |
| `diffRed` | `#C43D67 @ 95%` | `#C82829 @ 95%` | `#F52A65 @ 95%` | `#D20F39 @ 95%` | `#CB3A2A @ 95%` | `#DE3D3B @ 95%` | `#9D0006 @ 95%` | Git `-M` deletions ONLY |
| `unfocusedPaneScrim` | `black @ 5.5%` | `black @ 5.5%` | `black @ 5.5%` | `black @ 5.5%` | `black @ 5.5%` | `black @ 5.5%` | `black @ 5.5%` | Sole split-pane focus indicator (unfocused dimming scrim) |

## Typography & Density

- **Terminal & Docked Input:** Configurable monospaced (curated built-ins `SF Mono` default, `JetBrains Mono` embedded, `Menlo`, `Monaco`, plus user-installed fixed-pitch fonts discovered via `NSFontManager` excluding `/System/Library/Fonts/Supplemental`), `fontSize` clamped `9...32pt` (default `13pt`). Always resolve `"SF Mono"` via `NSFont.monospacedSystemFont` (never `NSFont(name:)`).
- **Chrome Labels:** Monospaced for workspace names, git branches, tab titles, and command rows; `.system(size: 10.5, weight: .medium)` with `tracking(0.8)` for uppercase section headers (`WORKSPACES`, `UNSTAGED CHANGES`, Settings sections).
- **Tabular Numerals:** Apply `.monospacedDigit()` on git line deltas (`+N -M`), match counters (`N / M`), font size (`13 pt`), and notification threshold (`5 s`).

## Layout, Chrome & Motion (`ConchTheme`)

- **Window Chrome:** `.windowStyle(.hiddenTitleBar)` with zero `"Conch"` title text in terminal windows; Settings (`⌘,`) uses a fixed `560×404pt` two-column Calm Monochrome layout with a footerless `144pt` left navigation rail (`Appearance`, `Text & Cursor`, `General`) on `palette.sidebar` extending behind a transparent `.fullSizeContentView` titlebar (`titleVisibility = .hidden`), inset `SettingsGroupCard` containers with `1pt` `palette.hairline` internal row dividers, uniform `180pt` right-aligned controls (one control per row), and a pinned right-pane footer (`Reset Defaults` / `Open Config`).
- **Optional Subtle Window Opacity & Blur:** Default `background_opacity = 1.0` (`background_blur = false`) keeps `NSWindow` and `ConchTerminalView` strictly opaque with zero vibrancy/blur overhead. When `background_opacity < 1.0`, base chrome fills (`canvas`, `sidebar`) and the Ghostty surface apply the configured opacity (optionally backed by behind-window `NSVisualEffectView` blur when `background_blur = true`), while all floating overlays (`WorkspaceQuickSwitcher`, `WorktreesOverlay`, `ShortcutCardOverlay`, `UnstagedChangesPopover`, `AutocompletePopover`, `HistorySearchPopover`, `TerminalSearchBar`, `ConfigWarningBanner`) remain 100% opaque for legibility.
- **Dimensions:**
  - `headerHeight`: `32pt`
  - `sidebarWidth`: `224pt`
  - `collapsedTabLeadingPadding`: `119pt` (windowed) / `51pt` (full screen)
  - Tab pill width: `84pt` min – `144pt` max (hide `⌘1–9` hints below `112pt`)
  - Icon buttons: `24×24pt` hit target with `.contentShape(Rectangle())`
- **Corner Radii:** `.continuous` rounded rectangles — `10pt` floating modal/list cards (`WorkspaceQuickSwitcher`, `WorktreesOverlay`, `ShortcutCardOverlay`, `UnstagedChangesPopover`), `8pt` compact terminal bars/popovers (`TerminalSearchBar`, `HistorySearchPopover`, `BlockCopyPill`), `6pt` inputs/dropdowns/steppers, `5pt` tab pills/scope pills/action buttons.
- **Quick Terminal Panel:** Borderless non-activating flush full-width drop-down drawer `NSPanel` (`isOpaque = false`, `backgroundColor = .clear`, `hasShadow = true`) spanning the target display's `visibleFrame.width` flush to the top (`.top`) or bottom (`.bottom`) edge (`25%`–`75%` height, min `220pt`), clipped with `12pt` `.continuous` rounded corners strictly on the exposed edge (bottom corners when `.top`, top corners when `.bottom`) with a seamless `1pt` `palette.hairlineElevated` border along the exposed edge and corners, pure `TerminalHostView` (revealing a `28pt` compact tab strip only when 2+ tabs are open), and live `WindowBackgroundSync` opacity/blur. Slide-in (`0.18s` ease-out) and slide-out (`0.16s` ease-in) honor `accessibilityReduceMotion` (instant show/hide when Reduce Motion is enabled).
- **Split Pane Drag-and-Drop (Zero Permanent Chrome):**
  - **Hover-Only Drag Handle:** Zero layout height reserved; completely invisible (`opacity: 0`) when idle. A passive full-width top-edge `28pt` sensor (`12pt` horizontal inset, `hitTest` returns `nil` so row-0 selection and I-beam cursor stay untouched) reveals a centered `40×14pt` monochrome grip pill (`64×18pt` hit target at `y: 2pt`, `7pt` `.continuous`, `palette.elevated.opacity(0.92)`, `1pt` `palette.hairlineElevated`, 2×3 grip dots in `palette.textMuted` → `palette.textSecondary`, `NSCursor.openHand` on the pill only) with a `250ms` hide-grace timer. Dragged source panes dim to `opacity: 0.45`.
  - **5-Zone Drop Preview & Tab-Bar Feedback:** Outer edge bands (`min(25%, 140pt)` left/right, `min(25%, 120pt)` top/bottom, corner diagonals resolved by normalized band distance) and interior `.center` swap zone render a `4pt`-inset `6pt` `.continuous` preview (`palette.textPrimary.opacity(0.08)` fill, `1.5pt` `palette.textSecondary.opacity(0.55)` stroke) with a centered monochrome `"Swap"` pill (`palette.elevated.opacity(0.94)`, `1pt` `palette.hairlineElevated`) on `.center` drops. Dragging over inactive tab pills outlines them (`1.5pt` `palette.textSecondary.opacity(0.65)`) and spring-loads after `350ms`; hovering the trailing tab-bar extraction area displays a `2×18pt` `palette.textSecondary.opacity(0.75)` capsule indicator. All preview transitions honor `accessibilityReduceMotion`.
- **Motion (honor `accessibilityReduceMotion`):**
  - `sidebarAnimation`: `.snappy(duration: 0.22, extraBounce: 0)` (explicit `withAnimation` on `isSidebarVisible`, GPU `.offset(x:)` on sidebar toggle)
  - `tabAnimation`: `.snappy(duration: 0.16, extraBounce: 0)`
  - Overlay/dock show-hide swaps affecting `CommandInputTextView` remain zero-animation (`LP-002`).
