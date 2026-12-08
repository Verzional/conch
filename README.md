# Conch

[![Platform](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)](https://github.com/Verzional/conch)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Ghostty](https://img.shields.io/badge/Core-libghostty--spm-111216?style=flat-square)](https://github.com/Lakr233/libghostty-spm)

Minimalistic native macOS developer terminal built around a **Workspace Sidebar** and a **Horizontal Tab Bar**, powered by `GhosttyTerminal`.

## Features

- **Persistent Multi-Workspace PTYs:** Switch between project containers without killing running AI agents, dev servers, or shells; inactive surfaces pause Metal rendering automatically.
- **Native Multi-Line Bottom Input Bar:** Docked calm monochrome command editor for `Shell` tabs with auto-growing `<<EOF` heredoc and multi-line support (up to 8 visible lines), automatic 150ms raw-PTY handoff for interactive TUIs (`antigravity`, `vim`, `htop`, `fzf`), and zero-config bundled zsh integration.
- **Upward Autocomplete Popover:** Off-`@MainActor` completion engine merging `~/.zsh_history`, live `pwd` paths, dynamic `package.json` scripts & `.git` branches, and curated specs (`git`, `pnpm`, `go`, `cargo`, `docker`, `gh`, `antigravity`/`agy`).
- **`Cmd + Click` Links & Per-Block Copy:** Plain, un-underlined output by default; hold `⌘` to underline and open URLs or local `file:line:col` paths in your editor, and copy command/output blocks via `⌘⇧C` or the 3-icon per-block hover toolbar.
- **Calm Monochrome UI:** Hidden-titlebar 32pt header strip, animated 224pt workspace sidebar (`⌘B`), shrinking tabs (`84pt–170pt`) with `⌘1–9` hints, Workspace Quick Switcher (`⌘K`), `.conch.toml` tab recipes, and live Theme & Font Settings (`⌘,`).

## Installation

Download the latest `Conch.app` archive from [GitHub Releases](https://github.com/Verzional/conch/releases) and move `Conch.app` into `/Applications`.

> **Unsigned app note:** Until notarized builds are enabled, macOS Gatekeeper may flag downloaded `.app` archives. Clear the quarantine attribute once before launching:
> ```sh
> xattr -cr /Applications/Conch.app
> ```

## Build from Source

Requires **macOS 15+** and **Xcode 27+**.

```sh
git clone https://github.com/Verzional/conch.git
cd conch
xcodebuild -project Conch.xcodeproj -scheme Conch -configuration Release -destination 'platform=macOS' build
```

Or open `Conch.xcodeproj` in Xcode and run (`⌘R`).

## Configuration

### Global Config (`~/.config/conch/config.toml`)

Editable directly or via **Settings (`⌘,`)**:

```toml
font_family = "SF Mono"
font_size = 13
theme = "ghostty-dark" # ghostty-dark | catppuccin-mocha | tokyo-night
default_shell = ""
external_editor = "code"
```

### Workspace Recipe (`.conch.toml`)

Place `.conch.toml` in a project root to auto-spawn its default tabs:

```toml
[[tabs]]
name = "Agent"
kind = "agent"
cmd = "antigravity"

[[tabs]]
name = "Server"
kind = "server"
cmd = "pnpm dev"

[[tabs]]
name = "Shell"
kind = "shell"
```

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘T` / `⌘W` | New tab / Close active tab |
| `⌘1` – `⌘9` | Switch to tab 1–9 in active workspace |
| `⌘⌥1` – `⌘⌥9` | Switch to workspace 1–9 |
| `⌘K` | Workspace Quick Switcher |
| `⌘B` | Toggle Workspace Sidebar |
| `⌘⇧C` | Copy last command block output |
| `⌘,` | Open Settings |
| `Tab` / `↑` `↓` / `Esc` | Accept, navigate, or dismiss autocomplete |
| `Shift+Enter` / `Option+Enter` | Insert newline in bottom input bar |
| `⌘+Enter` | Submit multi-line input immediately |
| `Cmd + Click` | Open URL in browser or local `file:line:col` in editor |

## Development

```sh
./scripts/verify.sh        # Fast gatekeeper: build + ConchTests
./scripts/verify.sh --full # Release build + ConchTests + ConchUITests
```
