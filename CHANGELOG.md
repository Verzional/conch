# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2027-01-01

### Added

- **Workspaces & Git:** Collapsible persistent-workspace sidebar (`⌘B`) with drag-to-reorder, `⌃⇧W` remove workspace, `⌘P` Quick Switcher (open & recent workspaces), zero-workspace empty launcher, real-time `FSEvents` + read-only `/usr/bin/git` branch and `+N -M` line deltas, and `⌘⇧U` Unstaged Changes launcher popover.
- **Dedicated Git Worktree UI (`⌘⇧B`):** Floating Calm Monochrome Git Worktrees overlay (`⌘⇧B` and sidebar context menu) backed by an isolated off-`@MainActor` `GitWorktreeService` to list, filter, open/switch, create (new or existing branch), safely remove (never `--force`, with `ActiveProcessGuard` protection), and prune Git worktrees for parallel agent workflows.
- **Terminal & Split Panes:** Persistent multi-workspace `libghostty-spm` sessions with full-ANSI scrollback restore, recursive horizontal and vertical splits (`⌘D` / `⌘⇧D`, `⌘[` / `⌘]`, `⌘⌥←↑↓→`), zero-teardown split zoom (`⌘⇧↩`), split equalize (`⌘⌃=` / divider double-click), shrinking horizontal tab bar with drag-to-reorder and double-click inline rename, native right-click terminal context menu (with `Shift` bypass for mouse-capturing TUIs), `⌘K` clear screen & scrollback, `⌘+` / `⌘-` / `⌘0` live font zoom, `⌘F` / `⌘G` / `⌘⇧G` scrollback search, `⌘ + Click` URL/file links, and `⌘⇧C` OSC 133 block copy.
- **Split Pane Drag-and-Drop:** Zero-teardown split pane drag-and-drop via a hover-only top-center drag handle and Calm Monochrome 5-zone drop preview to rearrange or swap live panes within a tab, move or swap across tabs (with `350ms` spring-loaded tab-bar switching and drop-on-tab-bar / context-menu extraction to a new tab), and transfer live panes across regular Conch windows (`⌘N`) without restarting PTYs or losing scrollback.
- **Undo Close Tab / Split (`⌘⇧T`):** Ephemeral per-window closed-session undo stack (capacity 10) restoring closed split panes in-place at their exact side and ratio without tearing down sibling PTYs, and restoring closed multi-pane tabs at their original index with fresh IDs and working directories.
- **Global Drop-Down Quick Terminal:** Opt-in system-wide Carbon hotkey drop-down `NSPanel` (`Window → Toggle Quick Terminal`, unbound by default) sliding over any macOS Space or full-screen app without switching Spaces, hosting a non-persisted scratch session that reuses Conch's live terminal, docked-input, theme, and opacity engine (pausing Metal rendering while hidden), configured via `quick_terminal_hotkey`, `quick_terminal_position`, `quick_terminal_size`, and `quick_terminal_autohide`.
- **Shells & Input:** Optional docked multi-line input bar with live Classic toggle (`docked_input_bar`) and 150ms handoff for long-running commands and TUIs, zero-config `zsh` / `bash` / `fish` integration (with fallback for other shells), upward-anchored autocomplete (10 bundled specs: `git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity` + history + live `pwd`), `⌃R` reverse fuzzy command history search, and optional `copy_on_select` clipboard copy.
- **Themes, Fonts & Visual Controls:** Calm Monochrome hidden-titlebar chrome with 14 paired theme-synced palettes (7 dark / 7 light), live Follow System appearance syncing (`follow_system_appearance`), Ghostty- and Kitty-compatible custom themes in `~/.config/conch/themes/` with automatic chrome derivation, installed fixed-pitch font picker, `option_as_alt`, `cursor_style` (`block` / `bar` / `underline`), `cursor_blink`, `font_ligatures`, OpenType `font_features`, `line_height` (`0.8`–`2.0`), optional subtle `background_opacity` (`0.5`–`1.0`) / behind-window `background_blur`, monochrome Settings window (`⌘,`), `⌘⇧,` live config reload, and `⌘/` Keyboard Shortcuts card.
- **Configurable `[keybindings]` & Shortcuts Pane:** `[keybindings]` TOML customization (with `"none"` unbinding, reserved-chord protection for macOS chords and `⌃R`, and duplicate/unknown-action diagnostics) synced live across SwiftUI menus, terminal/input views, `⌘/` Shortcut Card, and the **Shortcuts** recorder pane in `⌘,` Settings.
- **macOS Integration, Persistence & Distribution:** Universal macOS 15+ binary (`arm64` Apple Silicon & `x86_64` Intel), Finder **Open With → Conch**, Finder **Services → Open in Conch**, Dock/sidebar folder drops, native macOS completion notifications and coalesced Agent OSC/BEL `"Ready for input"` alerts, active-process close/quit confirmation guards, line-accurate config warning banner, `⌘N` / `⌘⇧W` multi-window support, off-main-actor SQLite (WAL) persistence, `~/.config/conch/config.toml` with named tab presets (`conch spawn [preset]` + `Tabs → Spawn Preset`), Sparkle 2 auto-updates, and Homebrew Cask distribution.

### Fixed

- **Real-World Dotfile & Shell Integration Hardening:** Isolated Zsh integration hooks with `emulate -L zsh`, added Powerlevel10k instant-prompt docked startup guard and `zle-line-init`/`zle-keymap-select` prompt guards, added Bash 5.1+ array `PROMPT_COMMAND` support, trailing-semicolon/newline trimming, `DEBUG` trap chaining (`bash-preexec`/Atuin/Starship), and Classic-mode `Ctrl+L` prompt redraw, extended Fish prompt wrapping to `fish_mode_prompt` with Nix-safe `XDG_DATA_DIRS` filtering, enforced `0700` permissions + symlink refusal on `~/Library/Caches/com.Verzional.Conch/`, and quoted whitespace-containing `default_shell` paths and versioned Nix shell binaries across all launch paths.

### Security

- **Hardened Distribution & Updates:** Developer ID signing, Hardened Runtime, Apple notarization, and EdDSA-verified Sparkle 2 HTTPS auto-updates (`SUPublicEDKey`).
- **Strict Link Allowlist:** `⌘ + Click` and OSC 8 link handling restricts external URLs to `http`/`https` and validates local file paths strictly, blocking Ghostty's fallback URL opener and revealing apps/packages/executables in Finder.
- **Restrictive Permissions & Staging:** SQLite session files (`0700` dir / `0600` files) and temporary shell-integration/scrollback cache files (`~/Library/Caches/com.Verzional.Conch/`) swept on both launch and termination.
- **Hardened Git Probes & Diagnostics:** Direct `/usr/bin/git` invocation with `core.fsmonitor=false`, `diff.external=`, `--no-ext-diff`, `--no-textconv`, scrubbed `GIT_*` env vars, and symlink guards; privacy-safe **Help → Copy Diagnostics** redacting paths, workspace names, command history, and raw config values.
- **Secure Keyboard Entry:** Native **`Conch → Secure Keyboard Entry`** menu toggle backed by refcount-balanced Carbon `EnableSecureEventInput` / `DisableSecureEventInput` lifecycle management across app activation, deactivation, and termination.
