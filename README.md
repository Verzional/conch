# Conch

[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)](https://github.com/Verzional/conch)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Ghostty](https://img.shields.io/badge/Core-libghostty--spm-111216?style=flat-square)](https://github.com/Lakr233/libghostty-spm)
[![License: MIT](https://img.shields.io/badge/License-MIT-444444?style=flat-square)](LICENSE)

A minimalistic native macOS terminal built around a workspace sidebar and horizontal tab bar, powered by `GhosttyTerminal`.

---

## Features

- **Workspace Sidebar & Live Git:** Project containers with persistent background sessions, drag-to-reorder, live branch and `+N -M` diff deltas, and the read-only `⌘⇧U` Unstaged Changes launcher popover.
- **Split Panes & Tabs:** Horizontal and vertical splits (`⌘D` / `⌘⇧D`, `⌘[` / `⌘]`, `⌘⌥←↑↓→`), shrinking tabs with drag-to-reorder, double-click inline rename, and full-ANSI scrollback restore across restarts.
- **Docked Multi-Line Input Bar:** Optional bottom-pinned input bar with a live Classic mode toggle and automatic raw PTY/TUI handoff.
- **Zero-Config Shell Integration:** Built-in `zsh`, `bash`, and `fish` integration with graceful fallback for other shells.
- **Autocomplete & Search:** Upward-anchored autocomplete (history, live `pwd`, and 10 bundled command specs), `⌃R` reverse fuzzy history search, and `⌘F` / `⌘G` / `⌘⇧G` scrollback search.
- **Calm Monochrome Themes:** 14 theme-synced palettes (7 dark, 7 light) with live `NSWindow` appearance sync and configurable `option_as_alt`.
- **macOS Integration & Safety:** Finder **Open With → Conch**, Finder **Services → Open in Conch**, Dock/sidebar folder drop, active-process close/quit guards, line-accurate config diagnostics, and Sparkle auto-updates.

---

## Installation

### Homebrew

```sh
brew install --cask verzional/tap/conch
```

### Direct Download

Download `Conch.dmg` from [GitHub Releases](https://github.com/Verzional/conch/releases) and drag `Conch.app` into `/Applications`.  
Updates are delivered automatically via Sparkle (`Conch → Check for Updates…`).

---

## Configuration

Conch creates `~/.config/conch/config.toml` on first launch (with one-time auto-detection for your installed external editor and AI CLI). Edit it directly or open it from Settings (`⌘,`):

```toml
font_family = "SF Mono"
font_size = 13
theme = "conch-abyss" # conch-abyss | ghostty-dark | tokyo-night | catppuccin-mocha | dracula | night-owl | gruvbox-dark | conch-pearl | tomorrow-light | tokyo-night-day | catppuccin-latte | alucard | light-owl | gruvbox-light
default_shell = ""
external_editor = ""
docked_input_bar = true
option_as_alt = "false" # false | true | left | right
notifications_enabled = true
notification_threshold_seconds = 5

# Tab presets for `conch spawn [preset]` and `Tabs → Spawn Preset`
[[presets.default.tabs]]
name = "Agent"
kind = "agent"
cmd = "agy"
# icon = "sparkles" # optional SF Symbol override

[[presets.default.tabs]]
name = "Server"
kind = "server"
cmd = "pnpm dev"

[[presets.default.tabs]]
name = "Shell"
kind = "shell"
```

Run `conch spawn [preset]` inside any tab—or choose **`Tabs → Spawn Preset`** from the menu bar—to reload `config.toml` and launch that preset's tabs.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘N` / `⌘⇧W` | New window / Close window |
| `⌘O` | Add workspace folder |
| `⌃⇧W` | Remove active workspace |
| `⌘T` / `⌘W` | New tab / Close active split or tab (or scratch window) |
| `⌘1` – `⌘9` | Switch to tab 1–9 in active workspace |
| `⌘⇧[` / `⌘⇧]` | Previous / Next tab (wraps) |
| `Double-Click` | Rename tab |
| `⌘D` / `⌘⇧D` | Split right / Split down |
| `⌘[` / `⌘]` | Previous / Next split |
| `⌘⌥←↑↓→` | Focus split direction |
| `⌃⇧↑` / `⌃⇧↓` | Previous / Next workspace (wraps) |
| `⌃⇧1` – `⌃⇧9` | Switch to workspace 1–9 |
| `⌘F` / `⌘G` / `⌘⇧G` | Search scrollback / Find next / Find previous |
| `⌃R` | Reverse fuzzy command history search (docked input bar) |
| `⌘K` | Workspace Quick Switcher (open & recent) |
| `⌘/` | Keyboard Shortcuts card |
| `⌘B` | Toggle workspace sidebar |
| `⌘⇧U` | Toggle Unstaged Changes popover |
| `⌘⇧C` | Copy last command & output |
| `⌘,` | Open Settings |
| `Tab` / `↑` `↓` / `Esc` | Accept, navigate, or dismiss autocomplete |
| `Shift+Enter` / `Option+Enter` | Insert newline in bottom input bar |
| `⌘+Enter` | Submit multi-line input immediately |
| `⌘ + Click` | Open URL in browser or local `file:line:col` in editor |

---

## License

[MIT](LICENSE)
