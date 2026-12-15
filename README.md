# Conch

[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)](https://github.com/Verzional/conch)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Ghostty](https://img.shields.io/badge/Core-libghostty--spm-111216?style=flat-square)](https://github.com/Lakr233/libghostty-spm)
[![License: MIT](https://img.shields.io/badge/License-MIT-444444?style=flat-square)](LICENSE)

A minimalistic native macOS terminal built around a workspace sidebar and horizontal tab bar, powered by `GhosttyTerminal`.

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

Conch creates `~/.config/conch/config.toml` on first launch. Edit it directly or open it from Settings (`⌘,`):

```toml
font_family = "SF Mono"
font_size = 13
theme = "ghostty-dark" # ghostty-dark | catppuccin-mocha | tokyo-night
default_shell = ""
external_editor = "code"
notifications_enabled = true
notification_threshold_seconds = 5

# Tab presets for `conch spawn` and `conch spawn <name>`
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

Run `conch spawn` (or `conch spawn <preset>`) inside any tab to reload `config.toml` and replace the current tab with that preset's tabs.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘N` / `⌘⇧W` | New window / Close window |
| `⌘O` | Add workspace folder |
| `⌘T` / `⌘W` | New tab / Close active tab (or scratch window on last tab) |
| `⌘1` – `⌘9` | Switch to tab 1–9 in active workspace |
| `⌃⇧←` / `⌃⇧→` | Previous / Next tab (wraps) |
| `⌃⇧↑` / `⌃⇧↓` | Previous / Next workspace (wraps) |
| `⌃⇧1` – `⌃⇧9` | Switch to workspace 1–9 |
| `⌘F` / `⌘G` / `⌘⇧G` | Search scrollback / Find next / Find previous |
| `⌃R` | Reverse fuzzy command history search (docked input bar) |
| `⌘K` | Workspace Quick Switcher |
| `⌘B` | Toggle workspace sidebar |
| `⌘⇧D` | Toggle Unstaged Changes popover |
| `⌘⇧C` | Copy last command & output |
| `⌘,` | Open Settings |
| `Tab` / `↑` `↓` / `Esc` | Accept, navigate, or dismiss autocomplete |
| `Shift+Enter` / `Option+Enter` | Insert newline in bottom input bar |
| `⌘+Enter` | Submit multi-line input immediately |
| `⌘ + Click` | Open URL in browser or local `file:line:col` in editor |

---

## License

[MIT](LICENSE)
