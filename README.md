# Conch

A native macOS developer terminal built on `libghostty` around persistent project workspaces.

macOS 15+ · Universal (Apple Silicon & Intel) · Signed & Notarized · MIT

| Conch Abyss | Conch Pearl |
| :---: | :---: |
| ![Conch Abyss dark theme](assets/conch-abyss.png) | ![Conch Pearl light theme](assets/conch-pearl.png) |

Juggling AI CLI agents, dev servers, and shells across multiple repositories usually means `tmux` config sprawl or losing background processes every time you switch projects. Conch keeps every project in its own persistent workspace with Metal-rendered Ghostty speed, live read-only Git diffs, and an optional docked input bar.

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

**1. Persistent Project Workspaces & Background Sessions**
- Collapsible workspace sidebar with drag-to-reorder and a `⌘P` Quick Switcher covering both open and closed recent workspaces.
- Background PTYs stay alive while Metal rendering pauses on switch, keeping AI agents, dev servers, and shells running uninterrupted.
- Automatic SQLite session persistence restores workspaces, tabs, split layouts, and full-ANSI scrollback across restarts.

**2. Named Tab Presets (`conch spawn`)**
- Define global `[[presets.<name>.tabs]]` in `~/.config/conch/config.toml` to spin up Agent, Server, and Shell tabs in one step.
- Run `conch spawn [preset]` in any tab — or choose **`Tabs → Spawn Preset`** from the menu bar — to live-reload config and launch that preset's tabs.

**3. Optional Docked Input Bar & Zero-Config Shells**
- Multi-line bottom-pinned input bar with a live Classic mode toggle (`docked_input_bar`) and automatic 150ms PTY/TUI handoff for long-running commands and TUIs (`vim`, `fzf`, `htop`, AI CLIs).
- Out-of-the-box `zsh`, `bash`, and `fish` shell integration without touching your dotfiles (with graceful fallback for other shells).
- Contextual autocomplete merging shell history, live `pwd` paths, and 10 bundled command specs (`git`, `pnpm`, `npm`, `bun`, `yarn`, `go`, `cargo`, `docker`, `gh`, `antigravity`), plus dynamic `package.json` scripts and Git branches.
- `⌃R` reverse fuzzy command history search scoped to the docked input bar so raw PTY/TUI `⌃R` is never intercepted.

**4. Live Git Status (`⌘⇧U`) & Dedicated Worktree UI (`⌘⇧B`)**
- `FSEvents` + hardened read-only `/usr/bin/git` show branch names and `+N -M` line deltas right in the sidebar.
- Press `⌘⇧U` (or click the `± N` pill) for a floating Unstaged Changes popover that opens modified files directly in your `external_editor`.
- Press `⌘⇧B` (or right-click a Git workspace in the sidebar → **Git Worktrees…**) to list, filter, open/switch, create (new or existing branch), safely remove (never `--force`), and prune Git worktrees for parallel AI CLI agents.

**5. Native macOS Terminal Craft**
- Split panes (`⌘D` / `⌘⇧D`) with zero-teardown zoom (`⌘⇧↩`), equalize (`⌘⌃=` / divider double-click), directional focus (`⌘⌥←↑↓→`), zero-teardown drag-and-drop to rearrange, swap, extract to a new tab (with spring-loaded tab-bar switching), or transfer live panes across windows (`⌘N`), undo close tab / split (`⌘⇧T`), and drag-to-reorder tabs with double-click rename.
- 14 paired dark/light themes (7 dark, 7 light) with live **Follow System** appearance syncing (`follow_system_appearance`), custom Ghostty/Kitty themes in `~/.config/conch/themes/` with automatic monochrome chrome derivation, curated + installed fixed-pitch font picker, live font zoom (`⌘+` / `⌘-` / `⌘0`), and power-user visual knobs for cursor style/blink, font ligatures & OpenType `font_features`, line height, and optional subtle window opacity/blur.
- `⌘K` clear screen & scrollback, `⌘F` / `⌘G` / `⌘⇧G` native scrollback search, `⌘ + Click` URL & `file:line:col` opening, `⌘⇧C` OSC 133 block copy, optional `copy_on_select`, customizable `[keybindings]` (in `config.toml` or `⌘,` Settings → **Shortcuts**), and a minimal native right-click terminal context menu (with `Shift + Right-Click` bypass for mouse-capturing TUIs).
- `⌘N` scratch windows, opt-in **Global Drop-Down Quick Terminal** (`Window → Toggle Quick Terminal` or a user-configured global hotkey overlaying any Space or full-screen app), `⌘⇧,` live config reload, **`Conch → Secure Keyboard Entry`**, Finder *Services → Open in Conch*, Dock and sidebar folder drops, background completion notifications, and active-process close/quit guards.

---

## Configuration

Settings (`⌘,`) write to `~/.config/conch/config.toml`, which Conch creates on first launch. Invalid lines surface in a non-blocking warning banner with line numbers.

```toml
font_family = "SF Mono"             # any installed fixed-pitch font
font_size = 13                      # 9..32
font_ligatures = true               # false disables calt, liga, dlig
font_features = ""                  # comma-separated OpenType tags, e.g. "ss01, -calt"
line_height = 1.0                   # 0.8..2.0 cell height multiplier
theme = "conch-abyss"
follow_system_appearance = false    # true = auto-pair dark/light with macOS appearance
cursor_style = "block"              # block | bar | underline
cursor_blink = true
background_opacity = 1.0            # 0.5..1.0 (1.0 = fully opaque)
background_blur = false             # behind-window blur when background_opacity < 1.0
default_shell = ""                  # empty = system default ($SHELL)
external_editor = ""                # e.g. zed, code, cursor
notifications_enabled = true
notification_threshold_seconds = 5  # 1..300
docked_input_bar = true             # false = classic raw PTY input
option_as_alt = "false"             # false | true | left | right
copy_on_select = false              # true = automatically copy mouse selections to clipboard
quick_terminal_hotkey = ""          # opt-in global hotkey, e.g. "ctrl+grave" (empty = unbound)
quick_terminal_position = "top"     # top | bottom
quick_terminal_size = 0.4           # 0.25..0.75 screen height fraction
quick_terminal_autohide = true      # hide Quick Terminal on focus loss

# Optional shortcut overrides (also editable in ⌘, Settings → Shortcuts; use "none" to unbind)
# [keybindings]
# reopen_closed = "cmd+shift+t"
# new_tab = "cmd+t"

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

### Themes (14 Built-In + Custom)

| Dark (7) | Light (7) |
| :--- | :--- |
| `conch-abyss` *(default)* | `conch-pearl` |
| `ghostty-dark` | `tomorrow-light` |
| `tokyo-night` | `tokyo-night-day` |
| `catppuccin-mocha` | `catppuccin-latte` |
| `dracula` | `alucard` |
| `night-owl` | `light-owl` |
| `gruvbox-dark` | `gruvbox-light` |

**Custom Themes (`~/.config/conch/themes/`):** Conch creates `~/.config/conch/themes/` automatically (and you can open it anytime via `⌘,` Settings → **Themes Folder**). Drop Ghostty (`key = value`, `palette = 0=#RRGGBB`) or Kitty (`key value`, `color0 #RRGGBB`) theme files—extensionless or `.theme` / `.conf` / `.toml`, including symlinks—into it and select them in Settings (`⌘,`) or set `theme = "<name>"` in `config.toml`. Conch automatically derives matching monochrome window chrome and live-reloads edits on `⌘⇧,`.

---

## Keyboard Shortcuts

Press `⌘/` inside Conch at any time to open the built-in shortcut card. Rebind or unbind (`"none"`) any host shortcut live in `⌘,` Settings → **Shortcuts** or under `[keybindings]` in `~/.config/conch/config.toml` (macOS system chords, `⌃R`, and `⌘1–9` / `⌃⇧1–9` remain protected).

| Shortcut | Action |
| :--- | :--- |
| `⌘P` | Workspace Quick Switcher (open & recent) |
| `⌘O` | Add workspace folder |
| `⌘T` / `⌘W` | New tab / Close active split or tab (or scratch window) |
| `⌘K` | Clear screen & scrollback |
| `⌘⇧U` | Toggle Unstaged Changes popover |
| `⌘⇧B` | Toggle Git Worktrees overlay |
| `⌃R` | Reverse fuzzy command history search |
| `⌘⇧C` | Copy last command & output (OSC 133) |
| `⌘D` / `⌘⇧↩` | Split right / Zoom or unzoom focused split |
| `⌘,` | Open Settings |
| `⌘/` | Keyboard Shortcuts card |

<details>
<summary>Full keyboard shortcuts reference</summary>

### Workspaces

| Shortcut | Action |
| :--- | :--- |
| `⌘O` | Add workspace folder |
| `⌃⇧W` | Remove active workspace |
| `⌘P` | Workspace Quick Switcher (open & recent) |
| `⌘B` | Toggle workspace sidebar |
| `⌘⇧U` | Toggle Unstaged Changes popover |
| `⌘⇧B` | Toggle Git Worktrees overlay |
| `⌃⇧↑` / `⌃⇧↓` | Previous / Next workspace |
| `⌃⇧1–9` | Jump to workspace 1–9 |

### Tabs

| Shortcut | Action |
| :--- | :--- |
| `⌘T` | New tab |
| `⌘W` | Close active split / tab (or scratch window) |
| `⌘⇧T` | Reopen closed tab or split |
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

</details>

---

## License

[MIT](LICENSE) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Architecture](docs/ARCHITECTURE.md)
