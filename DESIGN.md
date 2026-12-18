# DESIGN.md — Conch Apple Design Tokens

> Token-only visual spec for SwiftUI/AppKit (`Conch/Components/ConchTheme.swift`). Zero HTML/CSS.

## Color Palettes (`@Environment(\.conchPalette)`)

All views read semantic tokens from `ConchPalette` (switched live via `ConchConfig.theme`). Window backgrounds (`NSWindow.backgroundColor`) use `palette.nsCanvas`; AppKit text views use `palette.nsTextPrimary`.

| Token | Ghostty Dark (`ghosttyDark`) | Tokyo Night (`tokyoNight`) | Catppuccin Mocha (`catppuccinMocha`) | Tokyo Night Day (`tokyoNightDay`) | Catppuccin Latte (`catppuccinLatte`) | Usage |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `canvas` / `nsCanvas` | `#111216` | `#1A1B26` | `#1E1E2E` | `#E1E2E7` | `#EFF1F5` | Terminal surface, tab bar, Settings canvas & titlebar |
| `sidebar` | `#16181E` | `#16161E` | `#181825` | `#D0D5E3` | `#E6E9EF` | Workspace sidebar & input well backgrounds |
| `elevated` | `#1C1F27` | `#1F2335` | `#242436` | `#EBECEF` | `#F7F8FB` | Floating popovers, pills, monochrome controls |
| `hairline` | `white @ 7%` | `#C0CAF5 @ 8%` | `#CDD6F4 @ 8%` | `#3760BF @ 12%` | `#4C4F69 @ 12%` | 1pt structural dividers & resting borders |
| `hairlineElevated` | `white @ 11%` | `#C0CAF5 @ 13%` | `#CDD6F4 @ 13%` | `#3760BF @ 22%` | `#4C4F69 @ 22%` | Active tab pill border, focused inputs, popover borders |
| `activeRow` | `white @ 6.5%` | `#C0CAF5 @ 7.5%` | `#CDD6F4 @ 7.5%` | `#3760BF @ 9%` | `#4C4F69 @ 9%` | Active workspace row, active tab/scope pill |
| `hoverRow` | `white @ 3.5%` | `#C0CAF5 @ 4%` | `#CDD6F4 @ 4%` | `#3760BF @ 5%` | `#4C4F69 @ 4.5%` | Hover row and button fill |
| `textPrimary` / `nsTextPrimary` | `white @ 92%` | `#C0CAF5 @ 94%` | `#CDD6F4 @ 94%` | `#3760BF @ 96%` | `#4C4F69 @ 96%` | Active titles, terminal/input text |
| `textSecondary` | `white @ 62%` | `#A9B1D6 @ 68%` | `#BAC2DE @ 68%` | `#6172B0 @ 88%` | `#5C5F77 @ 78%` | Inactive tabs, secondary labels |
| `textMuted` | `white @ 38%` | `#A9B1D6 @ 42%` | `#BAC2DE @ 42%` | `#6172B0 @ 62%` | `#6C6F85 @ 62%` | Section headers, shortcut hints, placeholders |
| `errorRose` | `#F43F5E` | `#F7768E` | `#F38BA8` | `#F52A65` | `#D20F39` | Error tint on folder/tab icons & armed revert ONLY |
| `diffGreen` | `#4ADE80 @ 95%` | `#9ECE6A @ 95%` | `#A6E3A1 @ 95%` | `#587539 @ 95%` | `#40A02B @ 95%` | Git `+N` additions ONLY |
| `diffRed` | `#F87171 @ 95%` | `#F7768E @ 95%` | `#F38BA8 @ 95%` | `#F52A65 @ 95%` | `#D20F39 @ 95%` | Git `-M` deletions ONLY |

## Typography & Density

- **Terminal & Docked Input:** Configurable monospaced (`SF Mono` default, `JetBrains Mono`, `Menlo`), `fontSize` clamped `9...32pt` (default `13pt`). Always resolve `"SF Mono"` via `NSFont.monospacedSystemFont` (never `NSFont(name:)`).
- **Chrome Labels:** Monospaced for workspace names, git branches, tab titles, and command rows; `.system(size: 10.5, weight: .medium)` with `tracking(0.8)` for uppercase section headers (`WORKSPACES`, `UNSTAGED CHANGES`, Settings sections).
- **Tabular Numerals:** Apply `.monospacedDigit()` on git line deltas (`+N -M`), match counters (`N / M`), font size (`13 pt`), and notification threshold (`5 s`).

## Layout, Chrome & Motion (`ConchTheme`)

- **Window Chrome:** `.windowStyle(.hiddenTitleBar)` with zero `"Conch"` title text in terminal windows; Settings (`⌘,`) blends `palette.canvas` behind a transparent `.fullSizeContentView` titlebar with visible `"Conch Settings"` title.
- **Dimensions:**
  - `headerHeight`: `32pt`
  - `sidebarWidth`: `224pt`
  - `collapsedTabLeadingPadding`: `119pt` (windowed) / `51pt` (full screen)
  - Tab pill width: `84pt` min – `144pt` max (hide `⌘1–9` hints below `112pt`)
  - Icon buttons: `24×24pt` hit target with `.contentShape(Rectangle())`
- **Corner Radii:** `.continuous` rounded rectangles — `8pt` floating popovers/cards, `6pt` inputs/dropdowns/steppers, `5pt` tab pills/scope pills/action buttons.
- **Motion (honor `accessibilityReduceMotion`):**
  - `sidebarAnimation`: `.snappy(duration: 0.22, extraBounce: 0)` (explicit `withAnimation` on `isSidebarVisible`, GPU `.offset(x:)` on sidebar toggle)
  - `tabAnimation`: `.snappy(duration: 0.16, extraBounce: 0)`
  - Overlay/dock show-hide swaps affecting `CommandInputTextView` remain zero-animation (`LP-002`).
