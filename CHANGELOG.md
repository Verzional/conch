# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.2.0] - 2026-12-15

### Added

- **app:** add Cmd+N multi-window support with isolated secondary sessions
- **settings:** restyle settings window with monochrome controls and seamless titlebar
- **terminal:** add Ctrl+R reverse fuzzy command history search

### Fixed

- **terminal:** preserve caret on history scope toggle and guard focus handoff
- **settings:** use theme palette canvas color and clear focus on reopen
- **app:** bind workspace picker sheet, cross-window alerts, and config reload broadcast
- **workspaces:** center unstaged changes popover header controls
- **terminal:** match history search scope switcher to flat tab pill style
- **terminal:** polish history search scope toggle, column alignment, and count display

## [1.1.0] - 2026-12-15

### Added

- **notifications:** add native macOS background alerts and settings
- **terminal:** add native scrollback search overlay and shortcuts

### Fixed

- **workspaces:** align unstaged changes popover header baseline

## [1.0.9] - 2026-12-14

### Changed

- **terminal:** eliminate scrollback sanitization beach ball on exit and quit

## [1.0.8] - 2026-12-14

### Changed

- **core:** move external editor launcher to Utilities and prune retired recipe
- **terminal:** isolate pane height and inactive dock barHeight observations

### Fixed

- **terminal:** preserve clipped block tails and clean up staged scrollbacks
- **workspaces:** harden git watcher reentrancy, timeout kill, and batch staging
- **persistence:** enforce checked SQLite rollbacks and atomic quit flush

## [1.0.7] - 2026-12-13

### Fixed

- **verify:** preserve xcodebuild exit status in verification script
- **persistence:** harden SQLite session store and preserve untouched scrollbacks
- **workspaces:** raise open file limit and make git watcher race-free
- **terminal:** stop Ghostty from swallowing quit and standard macOS shortcuts

## [1.0.6] - 2026-12-13

### Added

- **terminal:** capture and seamlessly restore full-ANSI scrollback across restarts
- **persistence:** store and load per-tab terminal scrollback in SQLite

## [1.0.5] - 2026-12-13

### Added

- **settings:** open config directly in configured external editor
- **navigation:** unify workspace and tab shortcuts and add workspace picker chord
- **terminal:** separate command blocks with blank line and bold header

### Fixed

- **terminal:** keep autocomplete suppressed while scrolling command history

## [1.0.4] - 2026-12-13

### Fixed

- **ui:** restore lockstep sidebar and input dock sliding without layout churn
- **ui:** guard ProMotion native Full Screen against Direct Scanout stutter
- **workspaces:** ignore home system folders and skip FSEvents on non-Git workspaces
- **terminal:** reuse persistent input bar and eliminate ViewBridge animation fences
- **workspaces:** present folder picker as async sheet and guard modal focus

## [1.0.3] - 2026-12-13

### Added

- **ui:** add monochrome app icon

### Fixed

- **release:** align generated Homebrew cask template with brew style

## [1.0.2] - 2026-12-13

### Fixed

- **updates:** merge Sparkle feed keys into app bundle and enable automatic notarization

## [1.0.1] - 2026-12-13

### Added

- **updates:** integrate Sparkle framework and in-app update menu

## [1.0.0] - 2026-12-12

### Added

- **workspaces:** add unstaged changes popover and refine sidebar spacing
- **theme:** add theme-synced palette across window chrome
- **workspaces:** add off-main-actor FSEvents workspace watcher and Git diff engine

### Fixed

- **terminal:** sync surface geometry, trim bottom padding, and remap block copy shortcut
- **performance:** eliminate SwiftUI layout and focus loop stalling CursorUIViewService
- **terminal:** restore preset tabs as idle shells and unify docked input on command exit
- **tabs:** prevent half-width tab clipping and stabilize horizontal tab reorder
- **terminal:** prevent docked output clicks from stealing first responder
- **ux:** lock docked shell focus, prioritize path autocomplete, smooth tab reorder, and replace tab on spawn

## [0.2.0] - 2026-12-12

### Added

- **ui:** add workspace and tab reordering and inline tab renaming
- **config:** materialize default presets in global config on startup
- **persistence:** add SQLite session store, global presets, and conch spawn

### Fixed

- **tabs:** disable window move while hovering or dragging tab pills
- **tabs:** prevent window drag when reordering tabs horizontally
- **ui:** restore live workspace drag feedback and unblock horizontal tab reordering
- **ui:** use direct-manipulation reorder, sync renamed tab icons with presets, and align tab labels
- **terminal:** reload presets on spawn and keep preset shells alive on exit
