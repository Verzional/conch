# Conch

[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple)](https://github.com/Verzional/conch)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![libghostty](https://img.shields.io/badge/Core-libghostty--spm-161520?style=flat-square)](https://github.com/Lakr233/libghostty-spm)
[![License: MIT](https://img.shields.io/badge/License-MIT-444444?style=flat-square)](LICENSE)

A minimalistic, native macOS 15+ workspace-based developer terminal powered by `libghostty`. Built for multi-tab project workflows with persistent background PTYs, split panes, and Calm Monochrome chrome.

<!-- TODO before tagging v1.0.0: capture and commit both docs/assets/conch-abyss.png and docs/assets/conch-pearl.png -->
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/conch-abyss.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/conch-pearl.png">
    <img alt="Conch terminal showing the workspace sidebar, tab bar, split panes, and live Git deltas" src="docs/assets/conch-abyss.png" width="900">
  </picture>
</p>

---

## Install

Requires **macOS 15 (Sequoia) or later** on **Apple Silicon or Intel**.

### Homebrew Cask

```sh
brew install --cask verzional/tap/conch
```

### Direct Download

Download the signed and notarized `Conch.dmg` from [GitHub Releases](https://github.com/Verzional/conch/releases) and drag `Conch.app` into `/Applications`.

Conch includes automatic updates over HTTPS verified with EdDSA via **Sparkle 2** (`Conch → Check for Updates…`).

---

## Highlights

- **Workspace Sidebar & Persistent PTYs:** Group project containers in a collapsible sidebar (`⌘B`) with drag-to-reorder and persistent background sessions. Switching workspaces or tabs pauses inactive Metal rendering while keeping dev servers, CLI agents, and scrollback alive across restarts.
- **Split Panes & Shrinking Tabs:** Recursive horizontal and vertical splits (`⌘D` / `⌘⇧D`, `⌘[` / `⌘]`, `⌘⌥←↑↓→`) with full-ANSI scrollback restore, drag-to-reorder tabs, and double-click inline renaming.
- **Optional Docked Input Bar:** Bottom-pinned multi-line input bar with a live Classic raw-PTY toggle (`docked_input_bar`) and automatic 150ms handoff for long-running commands and interactive TUIs.
- **Zero-Config Shell Integration & Autocomplete:** First-class `zsh`, `bash`, and `fish` integration (with graceful fallback for other shells), upward-anchored autocomplete (multi-shell history, live `pwd`, and 10 bundled command specs: `git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity`), and `⌃R` reverse fuzzy history search.
- **14 Curated Dark & Light Themes:** Signature **Conch Abyss** and **Conch Pearl** palettes alongside 12 faithful upstream themes (7 Dark, 7 Light) with live `NSWindow` appearance sync.
- **Read-Only Git Status & Unstaged Launcher:** Real-time `FSEvents` + hardened read-only `/usr/bin/git` branch and `+N -M` deltas in the sidebar, plus the `⌘⇧U` Unstaged Changes popover that launches files directly in your `external_editor`.
- **macOS Native Integration:** Finder **Open With → Conch**, Finder **Services → Open in Conch**, Dock/sidebar folder drops, native macOS completion notifications, and privacy-safe **Help → Copy Diagnostics**.
- **Active Process Guards & Multi-Window:** Close/quit confirmation sheets protect active foreground processes, and `⌘N` opens clean secondary scratch windows sharing live config without mutating your primary saved session.

---

## Configuration

Conch auto-creates `~/.config/conch/config.toml` on first launch (with one-time detection for your installed external editor and AI CLI). Edit it directly or open it from Settings (`⌘,`). Invalid lines surface in a non-blocking, line-accurate warning banner.

```toml
font_family = "SF Mono"
font_size = 13
theme = "conch-abyss"
default_shell = ""
external_editor = ""
notifications_enabled = true
notification_threshold_seconds = 5
docked_input_bar = true
option_as_alt = "false" # false | true | left | right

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

Run `conch spawn [preset]` inside any tab—or select **`Tabs → Spawn Preset`** from the menu bar—to live-reload `config.toml` and launch that preset's tabs.

### Themes (14 Presets)

| Dark (7) | Light (7) |
| :--- | :--- |
| `conch-abyss` *(default)* | `conch-pearl` |
| `ghostty-dark` | `tomorrow-light` |
| `tokyo-night` | `tokyo-night-day` |
| `catppuccin-mocha` | `catppuccin-latte` |
| `dracula` | `alucard` |
| `night-owl` | `light-owl` |
| `gruvbox-dark` | `gruvbox-light` |

---

## Keyboard Shortcuts

Press `⌘/` inside Conch at any time to open the built-in shortcut card.

### Workspaces

| Shortcut | Action |
| :--- | :--- |
| `⌘O` | Add workspace folder |
| `⌃⇧W` | Remove active workspace |
| `⌘K` | Workspace Quick Switcher (open & recent) |
| `⌘B` | Toggle workspace sidebar |
| `⌘⇧U` | Toggle Unstaged Changes popover |
| `⌃⇧↑` / `⌃⇧↓` | Previous / Next workspace (wraps) |
| `⌃⇧1–9` | Jump to workspace 1–9 |

### Tabs

| Shortcut | Action |
| :--- | :--- |
| `⌘T` | New tab |
| `⌘W` | Close active split / tab (or scratch window) |
| `⌘⇧[` / `⌘⇧]` | Previous / Next tab (wraps) |
| `⌘1–9` | Jump to tab 1–9 in active workspace |
| `Double-Click` | Rename tab |

### Splits

| Shortcut | Action |
| :--- | :--- |
| `⌘D` | Split right |
| `⌘⇧D` | Split down |
| `⌘[` / `⌘]` | Previous / Next split |
| `⌘⌥←↑↓→` | Focus split direction |

### Terminal & App

| Shortcut | Action |
| :--- | :--- |
| `⌘F` / `⌘G` / `⌘⇧G` | Find / Find next / Find previous in scrollback |
| `⌃R` | Reverse fuzzy command history search |
| `⌘⇧C` | Copy last command & output (OSC 133) |
| `⌘N` / `⌘⇧W` | New window / Close window |
| `⌘/` | Keyboard Shortcuts card |
| `⌘,` | Open Settings |
| `⌘ + Click` | Open `http`/`https` URL or local `file:line:col` |

### Docked Input Bar

| Shortcut | Action |
| :--- | :--- |
| `Tab` / `↑` `↓` / `Esc` | Accept, navigate, or dismiss autocomplete |
| `Shift+Enter` / `Option+Enter` | Insert newline |
| `⌘+Enter` | Submit multi-line input immediately |

---

## Documentation & Community

- [Architecture Specification](docs/ARCHITECTURE.md) — System map, VSA boundaries, and engineering invariants
- [Design Tokens](DESIGN.md) — Calm Monochrome palettes, typography, chrome dimensions, and motion
- [Contributing Guide](CONTRIBUTING.md) — Setup, workflow, hooks, and PR guidelines
- [Security Policy](SECURITY.md) — Vulnerability reporting and security model
- [Changelog](CHANGELOG.md) — Release history
- [License](LICENSE) — MIT
