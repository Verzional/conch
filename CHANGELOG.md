# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `⌃⇧W` (`Workspaces → Remove Workspace`) to remove the active workspace with active-process confirmation and sheet-stacking guard (while keeping plain `⌃W` PTY-owned).

## [1.0.0] - 2026-12-19

### Added

- **Workspaces & Git:** Project-container sidebar with drag-to-reorder, `⌘K` Quick Switcher (open & recent workspaces), zero-workspace empty launcher with recent workspaces, off-main-actor `FSEvents` + Git watcher showing live branch and `+N -M` line deltas, and read-only `⌘⇧U` Unstaged Changes launcher popover.
- **Terminal & Split Panes:** Persistent multi-workspace `GhosttyTerminal` (`libghostty-spm`) sessions with full-ANSI scrollback restore, `⌘D` / `⌘⇧D` horizontal and vertical splits (`⌘[` / `⌘]`, `⌘⌥←↑↓→`), shrinking horizontal tab bar with drag-to-reorder and double-click inline rename, `⌘F` / `⌘G` / `⌘⇧G` scrollback search, `⌘ + Click` URL/file links, and `⌘⇧C` OSC 133 block copy.
- **Shells & Input:** Optional docked multi-line input bar with live Classic toggle and automatic raw PTY/TUI handoff, zero-config `zsh` / `bash` / `fish` integration with fallback for other shells, upward-anchored autocomplete (10 bundled specs including `git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity` + history + live `pwd`), and `⌃R` reverse fuzzy command history search.
- **Themes & Chrome:** Calm Monochrome hidden-titlebar chrome with 14 theme-synced palettes (7 dark: `conch-abyss`, `ghostty-dark`, `tokyo-night`, `catppuccin-mocha`, `dracula`, `night-owl`, `gruvbox-dark`; 7 light: `conch-pearl`, `tomorrow-light`, `tokyo-night-day`, `catppuccin-latte`, `alucard`, `light-owl`, `gruvbox-light`), live light/dark window appearance sync, `option_as_alt` support, monochrome Settings window (`⌘,`), and read-only `⌘/` Keyboard Shortcuts card.
- **macOS Integration & Safety:** Dock drop, Finder **Open With → Conch**, Finder **Services → Open in Conch**, sidebar/canvas folder drag-and-drop, native background completion/OSC/BEL notifications, active-process close/quit confirmation guards, line-accurate config warning banner, `Help → Copy Diagnostics`, and `⌘N` / `⌘⇧W` multi-window support.
- **Persistence & Distribution:** Off-main-actor SQLite (WAL, schema v4) session, split-layout, scrollback, and history store; `~/.config/conch/config.toml` with neutral first-run auto-detection and named tab presets (`conch spawn [preset]` + `Tabs → Spawn Preset`); Sparkle 2 auto-updates; and Homebrew Cask distribution.
