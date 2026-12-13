# Conch

[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)](https://github.com/Verzional/conch)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Ghostty](https://img.shields.io/badge/Core-libghostty--spm-111216?style=flat-square)](https://github.com/Lakr233/libghostty-spm)
[![License: MIT](https://img.shields.io/badge/License-MIT-444444?style=flat-square)](LICENSE)

A native macOS terminal built around a workspace sidebar and horizontal tab bar, powered by `GhosttyTerminal`.

## Installation

### Homebrew

```sh
brew install --cask verzional/tap/conch
```

### Direct Download

Download `Conch.dmg` from [GitHub Releases](https://github.com/Verzional/conch/releases), open it, and drag `Conch.app` into `/Applications`.

Conch checks for updates automatically via Sparkle (`Conch → Check for Updates…`).

## Features

- **Persistent Workspaces & Sessions:** Organize terminals by project in a collapsible sidebar (`⌘B`). Switching workspaces keeps running processes alive in the background while pausing rendering on inactive surfaces. Workspace order, tabs, custom names/icons, working directories, and command history are saved automatically in SQLite (`~/Library/Application Support/Conch/conch.sqlite`).
- **Live Git Status & Unstaged Changes (`⌘⇧D`):** Watches open workspaces via `FSEvents` and updates each workspace's current branch and line diff (`+N -M`) in the sidebar. Click the `± N` pill in the tab bar or press `⌘⇧D` to view unstaged files, stage or revert individual files, stage all, or open a file in your editor.
- **Docked Multi-Line Input & Autocomplete:** A bottom input bar for shell tabs with multi-line and `<<EOF` heredoc support, zero-config zsh integration, and automatic handoff to raw terminal input for running commands and interactive TUIs (`vim`, `htop`, `fzf`, `agy`, etc.). Includes an upward autocomplete popover backed by `~/.zsh_history`, live `pwd` paths, `package.json` scripts, `.git` branches, and common CLI specs (`git`, `pnpm`, `go`, `cargo`, `docker`, `gh`, `antigravity`).
- **Tabs & Global Presets:** Drag to reorder workspaces and tabs, switch tabs with `⌃⇧←` / `⌃⇧→` or `⌘1–9`, double-click any tab to rename it inline, and launch predefined tab sets on demand with `conch spawn [preset]`.
- **`⌘ + Click` Links & Block Copy:** URLs and file paths stay un-underlined until you hold `⌘`. Click web URLs to open them in your browser, or `file:line:col` paths to open them in your configured editor. Press `⌘⇧C` to copy the last command and output, or hover any command block for the 3-icon copy toolbar.
- **Themes & Settings (`⌘,`):** Includes `ghostty-dark`, `tokyo-night`, and `catppuccin-mocha` themes synced across the terminal canvas and window chrome, plus configurable font family, font size, default shell, and external editor.

## Configuration

Conch creates `~/.config/conch/config.toml` on first launch. You can edit it directly or open Settings (`⌘,`):

```toml
font_family = "SF Mono"
font_size = 13
theme = "ghostty-dark" # ghostty-dark | catppuccin-mocha | tokyo-night
default_shell = ""
external_editor = "code"

# Tab presets for `conch spawn` and `conch spawn <name>`
[[presets.default.tabs]]
name = "Agent"
kind = "agent"
cmd = "antigravity"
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

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘O` | Add workspace folder |
| `⌘T` / `⌘W` | New tab / Close active tab |
| `⌘1` – `⌘9` | Switch to tab 1–9 in active workspace |
| `⌃⇧←` / `⌃⇧→` | Previous / Next tab (wraps) |
| `⌃⇧↑` / `⌃⇧↓` | Previous / Next workspace (wraps) |
| `⌃⇧1` – `⌃⇧9` | Switch to workspace 1–9 |
| `⌘K` | Workspace Quick Switcher |
| `⌘B` | Toggle workspace sidebar |
| `⌘⇧D` | Toggle Unstaged Changes popover |
| `⌘⇧C` | Copy last command & output |
| `⌘,` | Open Settings |
| `Tab` / `↑` `↓` / `Esc` | Accept, navigate, or dismiss autocomplete |
| `Shift+Enter` / `Option+Enter` | Insert newline in bottom input bar |
| `⌘+Enter` | Submit multi-line input immediately |
| `⌘ + Click` | Open URL in browser or local `file:line:col` in editor |

## License

[MIT](LICENSE)
