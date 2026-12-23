# Conch

A native macOS terminal built on `libghostty` with a workspace sidebar, per-project tabs, and split panes.

macOS 15+ · Apple Silicon & Intel · Signed & Notarized · MIT

| Conch Abyss | Conch Pearl |
| :---: | :---: |
| ![Conch Abyss dark theme](assets/conch-abyss.png) | ![Conch Pearl light theme](assets/conch-pearl.png) |

---

## Install

**Homebrew**

```sh
brew install --cask verzional/tap/conch
```

**Direct Download**

Download `Conch.dmg` from [GitHub Releases](https://github.com/Verzional/conch/releases) and drag `Conch.app` into `/Applications`. Updates are delivered through Sparkle (`Conch → Check for Updates…`).

---

## Features

**Workspaces & Layout**
- **Workspace sidebar** — group project folders in a collapsible sidebar with drag-to-reorder and a `⌘P` switcher for open and recent workspaces.
- **Persistent background sessions** — switching workspaces or tabs pauses Metal rendering while keeping shells, dev servers, and CLI agents running. Scrollback and layout restore across restarts via SQLite.
- **Splits, tabs & windows** — horizontal and vertical splits, drag-to-reorder tabs with double-click rename, and `⌘N` scratch windows that share config without overwriting your saved session.

**Shell & Input**
- **Optional docked input bar** — bottom-pinned multi-line command input that hands off to raw PTY for long-running commands and TUIs (`vim`, `fzf`, `htop`, CLI agents), or toggles off live for classic mode.
- **Built-in shell integration** — works out of the box with `zsh`, `bash`, and `fish` without modifying your dotfiles.
- **Autocomplete & history search** — merges shell history, live `pwd` paths, and 10 bundled command specs (`git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity`), plus `⌃R` fuzzy history search.

**Git & macOS**
- **Live Git status (read-only)** — `FSEvents` + `/usr/bin/git` show branch names and `+N -M` line deltas in the sidebar, with a `⌘⇧U` popover to open changed files in your editor.
- **14 dark & light themes** — 7 dark and 7 light paired palettes with optional live macOS Light ↔ Dark appearance syncing (`follow_system_appearance`), plus any installed fixed-pitch font selectable in Settings (`⌘,`).
- **Native macOS integration** — Finder *Services → Open in Conch*, `open -a Conch <folder>`, Dock and sidebar folder drops, background completion notifications, and active-process close/quit guards.

---

## Configuration

Settings (`⌘,`) write to `~/.config/conch/config.toml`, which Conch creates on first launch. Invalid lines surface in a non-blocking warning banner with line numbers.

```toml
font_family = "SF Mono"             # any installed fixed-pitch font
font_size = 13
theme = "conch-abyss"
follow_system_appearance = false    # true = auto-pair dark/light with macOS appearance
default_shell = ""                  # empty = system default ($SHELL)
external_editor = ""                # e.g. zed, code, cursor
notifications_enabled = true
notification_threshold_seconds = 5
docked_input_bar = true             # false = classic raw PTY input
option_as_alt = "false"             # false | true | left | right

# Named tab presets for `conch spawn [preset]` and `Tabs → Spawn Preset`
[[presets.default.tabs]]
name = "Agent"
kind = "agent"
cmd = "agy"
# icon = "sparkles"                 # optional SF Symbol override

[[presets.default.tabs]]
name = "Server"
kind = "server"
cmd = "pnpm dev"

[[presets.default.tabs]]
name = "Shell"
kind = "shell"
```

Run `conch spawn [preset]` in any tab — or pick **`Tabs → Spawn Preset`** from the menu bar — to reload `config.toml` and open that preset's tabs.

### Themes (14)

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
| `⌘P` | Workspace Quick Switcher (open & recent) |
| `⌘B` | Toggle workspace sidebar |
| `⌘⇧U` | Toggle Unstaged Changes popover |
| `⌃⇧↑` / `⌃⇧↓` | Previous / Next workspace |
| `⌃⇧1–9` | Jump to workspace 1–9 |

### Tabs

| Shortcut | Action |
| :--- | :--- |
| `⌘T` | New tab |
| `⌘W` | Close active split / tab (or scratch window) |
| `⌘⇧[` / `⌘⇧]` | Previous / Next tab |
| `⌘1–9` | Jump to tab 1–9 in active workspace |
| `Double-Click` | Rename tab |

### Splits

| Shortcut | Action |
| :--- | :--- |
| `⌘D` | Split right |
| `⌘⇧D` | Split down |
| `⌘[` / `⌘]` | Previous / Next split |
| `⌘⌥←↑↓→` | Focus split direction |
| `⌘⇧↩` | Zoom / Unzoom focused split |
| `⌘⌃=` | Equalize split ratios |
| `Double-Click Divider` | Reset divider split ratio to 50/50 |

### Terminal & App

| Shortcut | Action |
| :--- | :--- |
| `⌘K` | Clear screen & scrollback |
| `⌘+` / `⌘-` / `⌘0` | Increase / Decrease / Reset font size |
| `⌘F` / `⌘G` / `⌘⇧G` | Find / Find next / Find previous in scrollback |
| `⌃R` | Reverse fuzzy command history search |
| `⌘⇧C` | Copy last command & output (OSC 133) |
| `⌘N` / `⌘⇧W` | New window / Close window |
| `⌘/` | Keyboard Shortcuts card |
| `⌘,` | Open Settings |
| `⌘⇧,` | Reload `config.toml` from disk |
| `⌘ + Click` | Open `http`/`https` URL or local `file:line:col` |
| `Esc` | Dismiss active overlay |

### Docked Input Bar

| Shortcut | Action |
| :--- | :--- |
| `Tab` / `↑` `↓` / `Esc` | Accept, navigate, or dismiss autocomplete |
| `Shift+Enter` / `Option+Enter` | Insert newline |
| `⌘+Enter` | Submit multi-line input immediately |

---

## License

[MIT](LICENSE) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Architecture](docs/ARCHITECTURE.md)