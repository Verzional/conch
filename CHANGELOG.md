# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **workspaces:** wire Ctrl+Shift+W shortcut to remove active workspace
- **ui:** refresh empty workspace launcher with mark and keyboard navigation
- **workspaces:** include closed recent workspaces in quick switcher
- **terminal:** add full cwd path and split focus indicator
- **theme:** expand to 14 palettes with Conch Abyss and Pearl
- **workspaces:** add Finder integration, folder drops, and empty launcher
- **shortcuts:** add read-only shortcut card overlay and keycaps
- **safety:** add close and quit guards, config warning banner, and copy diagnostics
- **diagnostics:** add privacy-safe diagnostics builder and FD limit reader
- **terminal:** wire active process detection across panes and workspaces
- **settings:** add grouped theme selector, option-as-alt picker, and light controls
- **theme:** add light theme presets, palettes, and contrast config
- **shortcuts:** add split pane commands and rebind unstaged changes
- **terminal:** add split pane layout, container, and popover hoisting
- **window:** add external folder routing, zero-workspace support, and pane close policy
- **persistence:** migrate session store to schema v4 with split tree and per-pane scrollback
- **config:** add option-as-alt setting and line-accurate config diagnostics
- **autocomplete:** support multi-shell history and fallback wiring
- **terminal:** add bash and fish shell integration
- **terminal:** add live docked input bar toggle and classic-mode preset menu
- **config:** extract environment detector for first-run defaults
- **autocomplete:** add npm, bun, and yarn specs
- **app:** add Cmd+N multi-window support with isolated secondary sessions
- **settings:** restyle settings window with monochrome controls and seamless titlebar
- **terminal:** add Ctrl+R reverse fuzzy command history search
- **notifications:** add native macOS background alerts and settings
- **terminal:** add native scrollback search overlay and shortcuts
- **terminal:** capture and seamlessly restore full-ANSI scrollback across restarts
- **persistence:** store and load per-tab terminal scrollback in SQLite
- **settings:** open config directly in configured external editor
- **navigation:** unify workspace and tab shortcuts and add workspace picker chord
- **terminal:** separate command blocks with blank line and bold header
- **ui:** add monochrome app icon
- **updates:** integrate Sparkle framework and in-app update menu
- **workspaces:** add unstaged changes popover and refine sidebar spacing
- **theme:** add theme-synced palette across window chrome
- **workspaces:** add off-main-actor FSEvents workspace watcher and Git diff engine
- **ui:** add workspace and tab reordering and inline tab renaming
- **config:** materialize default presets in global config on startup
- **persistence:** add SQLite session store, global presets, and conch spawn
- **terminal:** wire multi-line input bar, heredoc continuation, and upward autocomplete
- **autocomplete:** add off-main-actor completion engine, popover, and curated specs
- **terminal:** add docked native bottom input bar with raw PTY handoff
- **terminal:** add zero-config zsh integration and bottom-anchored command headers
- **terminal:** add per-block hover copy toolbar and OSC 133 block extraction
- **links:** add Cmd+Click URL and file path resolver with hover underlines
- **tabs:** add fluid tab transitions and sliding active highlight
- **terminal:** route host shortcuts past Ghostty and wire Phase 1 app commands
- **settings:** add native macOS settings window for appearance and environment
- **workspaces:** add centered workspace quick switcher overlay
- **tabs:** add shrinking tab bar with right-aligned hints and diff pill
- **config:** add global config and workspace tab recipe parser
- **ui:** add animated WorkspaceSidebar with full-screen aware toggle
- **terminal:** add persistent multi-workspace TerminalHostView and hidden titlebar
- **models:** add @Observable Workspace, TerminalTab, and AppState

### Changed

- **settings:** reorder environment rows above docked input toggle
- **menu:** move Spawn Preset to top of Tabs menu
- **shortcuts:** rebind tab cycling and unstaged changes chords
- **git:** simplify unstaged changes popover to read-only launcher
- **terminal:** key persistent input bridge by pane and lift dock reservation to tab container
- **theme:** add palette appearance tokens and live window appearance sync
- **terminal:** eliminate scrollback sanitization beach ball on exit and quit
- **core:** move external editor launcher to Utilities and prune retired recipe
- **terminal:** isolate pane height and inactive dock barHeight observations
- **structure:** adopt VSA layout and extract IconButton component

### Fixed

- **notifications:** coalesce agent OSC and bell alerts with per-tab replacement
- **switcher:** restore quick switcher autofocus and keyboard navigation
- **shell:** resolve fish integration, zsh nounset, and release date locale bugs
- **terminal:** anchor restored scrollback across 2D resize and simplify split focus
- **diagnostics:** redact raw config values and ignore relative PATH entries
- **shell:** move integration staging to private cache with env clearing and quoting
- **watcher:** harden Git subprocess environment, pipe bounds, and symlink checks
- **storage:** enforce private SQLite permissions and parameterized column checks
- **terminal:** enforce URL scheme allowlist and safe external editor fallback
- **menu:** replace dead default help item with shortcuts and issue link
- **workspace:** keep default shell tab name consistent
- **ui:** adapt overlay shadows, pane dim, and field cursors for light mode
- **terminal:** preserve caret on history scope toggle and guard focus handoff
- **settings:** use theme palette canvas color and clear focus on reopen
- **app:** bind workspace picker sheet, cross-window alerts, and config reload broadcast
- **workspaces:** center unstaged changes popover header controls
- **terminal:** match history search scope switcher to flat tab pill style
- **terminal:** polish history search scope toggle, column alignment, and count display
- **workspaces:** align unstaged changes popover header baseline
- **terminal:** preserve clipped block tails and clean up staged scrollbacks
- **workspaces:** harden git watcher reentrancy, timeout kill, and batch staging
- **persistence:** enforce checked SQLite rollbacks and atomic quit flush
- **verify:** preserve xcodebuild exit status in verification script
- **persistence:** harden SQLite session store and preserve untouched scrollbacks
- **workspaces:** raise open file limit and make git watcher race-free
- **terminal:** stop Ghostty from swallowing quit and standard macOS shortcuts
- **terminal:** keep autocomplete suppressed while scrolling command history
- **ui:** restore lockstep sidebar and input dock sliding without layout churn
- **ui:** guard ProMotion native Full Screen against Direct Scanout stutter
- **workspaces:** ignore home system folders and skip FSEvents on non-Git workspaces
- **terminal:** reuse persistent input bar and eliminate ViewBridge animation fences
- **workspaces:** present folder picker as async sheet and guard modal focus
- **release:** align generated Homebrew cask template with brew style
- **updates:** merge Sparkle feed keys into app bundle and enable automatic notarization
- **terminal:** sync surface geometry, trim bottom padding, and remap block copy shortcut
- **performance:** eliminate SwiftUI layout and focus loop stalling CursorUIViewService
- **terminal:** restore preset tabs as idle shells and unify docked input on command exit
- **tabs:** prevent half-width tab clipping and stabilize horizontal tab reorder
- **terminal:** prevent docked output clicks from stealing first responder
- **ux:** lock docked shell focus, prioritize path autocomplete, smooth tab reorder, and replace tab on spawn
- **tabs:** disable window move while hovering or dragging tab pills
- **tabs:** prevent window drag when reordering tabs horizontally
- **ui:** restore live workspace drag feedback and unblock horizontal tab reordering
- **ui:** use direct-manipulation reorder, sync renamed tab icons with presets, and align tab labels
- **terminal:** reload presets on spawn and keep preset shells alive on exit
- **ui:** restore sidebar collapse slide animation and prevent right-edge tab clipping
- **terminal:** add per-tab boot veil, opaque backing layer, and input bar lifecycle
- **terminal:** align bottom-anchored block extraction and unfocused hover interaction
- **terminal:** eliminate new-tab surface initialization flicker
- **shortcuts:** move workspace switching to Cmd+Option+1-9
- **window:** restore native titlebar fill and drag behavior

## [1.0.0] - 2026-12-19

### Added

- **Workspaces & Git:** Collapsible project-container sidebar (`⌘B`) with drag-to-reorder, `⌃⇧W` remove workspace, `⌘K` Quick Switcher (open & recent workspaces), zero-workspace empty launcher, real-time `FSEvents` + read-only `/usr/bin/git` branch and `+N -M` line deltas, and `⌘⇧U` Unstaged Changes launcher popover.
- **Terminal & Split Panes:** Persistent multi-workspace `libghostty-spm` sessions with full-ANSI scrollback restore, recursive horizontal and vertical splits (`⌘D` / `⌘⇧D`, `⌘[` / `⌘]`, `⌘⌥←↑↓→`), shrinking horizontal tab bar with drag-to-reorder and double-click inline rename, `⌘F` / `⌘G` / `⌘⇧G` scrollback search, `⌘ + Click` URL/file links, and `⌘⇧C` OSC 133 block copy.
- **Shells & Input:** Optional docked multi-line input bar with live Classic toggle (`docked_input_bar`) and 150ms handoff for long-running commands and TUIs, zero-config `zsh` / `bash` / `fish` integration (with fallback for other shells), upward-anchored autocomplete (10 bundled specs: `git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity` + history + live `pwd`), and `⌃R` reverse fuzzy command history search.
- **Themes & Chrome:** Calm Monochrome hidden-titlebar chrome with 14 theme-synced palettes (7 dark: `conch-abyss`, `ghostty-dark`, `tokyo-night`, `catppuccin-mocha`, `dracula`, `night-owl`, `gruvbox-dark`; 7 light: `conch-pearl`, `tomorrow-light`, `tokyo-night-day`, `catppuccin-latte`, `alucard`, `light-owl`, `gruvbox-light`), live light/dark `NSWindow` appearance sync, `option_as_alt` support, monochrome Settings window (`⌘,`), and `⌘/` Keyboard Shortcuts card.
- **macOS Integration & Persistence:** Finder **Open With → Conch**, Finder **Services → Open in Conch**, Dock/sidebar folder drops, native macOS completion/OSC/BEL notifications, active-process close/quit confirmation guards, line-accurate config warning banner, `⌘N` / `⌘⇧W` multi-window support, off-main-actor SQLite (WAL) persistence, `~/.config/conch/config.toml` with named tab presets (`conch spawn [preset]` + `Tabs → Spawn Preset`), Sparkle 2 auto-updates, and Homebrew Cask distribution.

### Security

- **Hardened Distribution & Updates:** Developer ID signing, Hardened Runtime, Apple notarization, and EdDSA-verified Sparkle 2 HTTPS auto-updates (`SUPublicEDKey`).
- **Strict Link Allowlist:** `⌘ + Click` and OSC 8 link handling restricts external URLs to `http`/`https` and validates local file paths strictly, blocking Ghostty's fallback URL opener and revealing apps/packages/executables in Finder.
- **Restrictive Permissions & Staging:** SQLite session files (`0700` dir / `0600` files) and temporary shell-integration/scrollback cache files (`~/Library/Caches/com.Verzional.Conch/`) swept on both launch and termination.
- **Hardened Git Probes & Diagnostics:** Direct `/usr/bin/git` invocation with `core.fsmonitor=false`, `diff.external=`, `--no-ext-diff`, `--no-textconv`, scrubbed `GIT_*` env vars, and symlink guards; privacy-safe **Help → Copy Diagnostics** redacting paths, workspace names, command history, and raw config values.
