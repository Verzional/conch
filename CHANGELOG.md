# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **Custom User Themes (`~/.config/conch/themes/`):** Load Ghostty- and Kitty-compatible user theme files (extensionless or `.theme` / `.conf` / `.toml`, including dotfiles symlinks) alongside the 14 built-in presets, with automatic Calm Monochrome `ConchPalette` chrome derivation, Settings picker support, Diagnostics reporting, and live multi-window + Ghostty reload via `⌘⇧,`.
- **Power-User Visual Config Knobs:** Added `cursor_style` (`block` / `bar` / `underline`), `cursor_blink`, `font_ligatures`, OpenType `font_features`, `line_height` (`0.8`–`2.0`), and optional subtle `background_opacity` (`0.5`–`1.0`) / behind-window `background_blur` across `config.toml`, live Ghostty surfaces + window chrome, `⌘,` Settings, and Diagnostics while keeping the default `1.0` opaque path bit-for-bit unchanged.
- **Copy-on-Select (`copy_on_select`):** Added optional automatic clipboard copy on mouse selection in `~/.config/conch/config.toml` and `⌘,` Settings → **General**, applied live to Ghostty surfaces (`copy-on-select = clipboard` / `false`) and reported in Diagnostics.
- **Undo Close Tab / Split (`⌘⇧T`):** Added ephemeral per-window closed-session undo stack (capacity 10) restoring closed split panes in-place at their exact side and ratio without tearing down sibling PTYs, and restoring closed multi-pane tabs at their original index with fresh IDs and working directories.
- **Configurable `[keybindings]` & Settings Shortcuts Pane:** Added `[keybindings]` TOML customization (with `"none"` unbinding, reserved-chord protection for macOS chords and `⌃R`, and duplicate/unknown-action diagnostics) synced live across SwiftUI menus, `TerminalHostShortcuts` / `ConchTerminalView` / `CommandInputTextView`, `⌘/` Shortcut Card, and a new **Shortcuts** recorder pane in `⌘,` Settings.
- **Universal macOS Binary (`arm64` + `x86_64`):** Release packaging now builds and verifies a universal macOS binary for both Apple Silicon and Intel Macs (including `Sparkle.framework` slice verification), and removes the `arm64`-only Homebrew Cask restriction.
- **Dedicated Git Worktree UI (`⌘⇧B`):** Added a floating Calm Monochrome Git Worktrees overlay (`⌘⇧B` and sidebar context menu) backed by an isolated off-`@MainActor` `GitWorktreeService` to list, filter, open/switch, create (new or existing branch), safely remove (never `--force`, with `ActiveProcessGuard` protection), and prune Git worktrees for parallel agent workflows.
- **Global Drop-Down Quick Terminal:** Added an opt-in system-wide Carbon hotkey drop-down `NSPanel` (`Window → Toggle Quick Terminal`, unbound by default) that slides over any macOS Space or full-screen app without switching Spaces, lazily hosts a non-persisted scratch session reusing Conch's live terminal/docked-input/theme/opacity engine (pausing Metal rendering while hidden), and exposes `quick_terminal_hotkey`, `quick_terminal_position`, `quick_terminal_size`, and `quick_terminal_autohide` in `config.toml` and `⌘,` Settings → **General**.
- **Split Pane Drag-and-Drop:** Added zero-teardown split pane drag-and-drop via a hover-only top-center drag handle and Calm Monochrome 5-zone drop preview to rearrange or swap live panes within a tab, move or swap across tabs (with `350ms` spring-loaded tab-bar switching and drop-on-tab-bar / context-menu extraction to a new tab), and transfer live panes across regular Conch windows (`⌘N`) without restarting PTYs or losing scrollback (`QuickTerminalPanel` remains isolated).

### Fixed

- **Real-World Dotfile & Shell Integration Hardening:** Isolated Zsh integration hooks with `emulate -L zsh`, added Powerlevel10k instant-prompt docked startup guard and `zle-line-init`/`zle-keymap-select` prompt guards, added Bash 5.1+ array `PROMPT_COMMAND` support, trailing-semicolon/newline trimming, `DEBUG` trap chaining (`bash-preexec`/Atuin/Starship), and Classic-mode `Ctrl+L` prompt redraw, extended Fish prompt wrapping to `fish_mode_prompt` with Nix-safe `XDG_DATA_DIRS` filtering, enforced `0700` permissions + symlink refusal on `~/Library/Caches/com.Verzional.Conch/`, and quoted whitespace-containing `default_shell` paths and versioned Nix shell binaries across all launch paths.

## [1.0.0] - 2026-12-23

### Added

- **Workspaces & Git:** Collapsible persistent-workspace sidebar (`⌘B`) with drag-to-reorder, `⌃⇧W` remove workspace, `⌘P` Quick Switcher (open & recent workspaces), zero-workspace empty launcher, real-time `FSEvents` + read-only `/usr/bin/git` branch and `+N -M` line deltas, and `⌘⇧U` Unstaged Changes launcher popover.
- **Terminal & Split Panes:** Persistent multi-workspace `libghostty-spm` sessions with full-ANSI scrollback restore, recursive horizontal and vertical splits (`⌘D` / `⌘⇧D`, `⌘[` / `⌘]`, `⌘⌥←↑↓→`), zero-teardown split zoom (`⌘⇧↩`), split equalize (`⌘⌃=` / divider double-click), shrinking horizontal tab bar with drag-to-reorder and double-click inline rename, native right-click terminal context menu (with `Shift` bypass for mouse-capturing TUIs), `⌘K` clear screen & scrollback, `⌘+` / `⌘-` / `⌘0` live font zoom, `⌘F` / `⌘G` / `⌘⇧G` scrollback search, `⌘ + Click` URL/file links, and `⌘⇧C` OSC 133 block copy.
- **Shells & Input:** Optional docked multi-line input bar with live Classic toggle (`docked_input_bar`) and 150ms handoff for long-running commands and TUIs, zero-config `zsh` / `bash` / `fish` integration (with fallback for other shells), upward-anchored autocomplete (10 bundled specs: `git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity` + history + live `pwd`), and `⌃R` reverse fuzzy command history search.
- **Themes, Fonts & Chrome:** Calm Monochrome hidden-titlebar chrome with 14 paired theme-synced palettes (7 dark: `conch-abyss`, `ghostty-dark`, `tokyo-night`, `catppuccin-mocha`, `dracula`, `night-owl`, `gruvbox-dark`; 7 light: `conch-pearl`, `tomorrow-light`, `tokyo-night-day`, `catppuccin-latte`, `alucard`, `light-owl`, `gruvbox-light`), live Follow System 7:7 dark/light appearance syncing (`follow_system_appearance`), installed fixed-pitch font picker, `option_as_alt` support, monochrome Settings window (`⌘,`), `⌘⇧,` live config reload, and `⌘/` Keyboard Shortcuts card.
- **macOS Integration & Persistence:** Finder **Open With → Conch**, Finder **Services → Open in Conch**, Dock/sidebar folder drops, native macOS completion notifications and coalesced Agent OSC/BEL `"Ready for input"` alerts, active-process close/quit confirmation guards, line-accurate config warning banner, `⌘N` / `⌘⇧W` multi-window support, off-main-actor SQLite (WAL) persistence, `~/.config/conch/config.toml` with named tab presets (`conch spawn [preset]` + `Tabs → Spawn Preset`), Sparkle 2 auto-updates, and Homebrew Cask distribution.

### Security

- **Hardened Distribution & Updates:** Developer ID signing, Hardened Runtime, Apple notarization, and EdDSA-verified Sparkle 2 HTTPS auto-updates (`SUPublicEDKey`).
- **Strict Link Allowlist:** `⌘ + Click` and OSC 8 link handling restricts external URLs to `http`/`https` and validates local file paths strictly, blocking Ghostty's fallback URL opener and revealing apps/packages/executables in Finder.
- **Restrictive Permissions & Staging:** SQLite session files (`0700` dir / `0600` files) and temporary shell-integration/scrollback cache files (`~/Library/Caches/com.Verzional.Conch/`) swept on both launch and termination.
- **Hardened Git Probes & Diagnostics:** Direct `/usr/bin/git` invocation with `core.fsmonitor=false`, `diff.external=`, `--no-ext-diff`, `--no-textconv`, scrubbed `GIT_*` env vars, and symlink guards; privacy-safe **Help → Copy Diagnostics** redacting paths, workspace names, command history, and raw config values.
- **Secure Keyboard Entry:** Native **`Conch → Secure Keyboard Entry`** menu toggle backed by refcount-balanced Carbon `EnableSecureEventInput` / `DisableSecureEventInput` lifecycle management across app activation, deactivation, and termination.
