# Security Policy

## Supported Versions

| Version | Supported |
| :--- | :--- |
| `1.0.x` | Yes |
| `< 1.0.0` | No |

## Reporting a Vulnerability

Please do **not** file a public GitHub issue for security vulnerabilities.

Report vulnerabilities privately through GitHub Security Advisories:

- **Report privately:** <https://github.com/Verzional/conch/security/advisories/new>

Include a clear description of the issue, steps to reproduce, affected version/macOS release, and potential impact. We aim to acknowledge reports promptly and coordinate a fix before public disclosure.

## Security Model

### Why App Sandbox Is Disabled

Conch is distributed outside the Mac App Store with `ENABLE_APP_SANDBOX = NO`. A native developer terminal cannot operate effectively inside the App Sandbox while supporting its core workflows:

- Spawning arbitrary local user shells and developer CLIs (`zsh`, `bash`, `fish`, `git`, `pnpm`, `go`, `cargo`, etc.).
- Executing `/usr/bin/git` to inspect repository state and diff deltas in user-chosen workspace folders.
- Monitoring arbitrary project directories in real time via `FSEvents`.

### Built-In Mitigations

Because App Sandbox is disabled, Conch enforces defense-in-depth across distribution, updates, links, filesystem permissions, Git probes, and diagnostics:

- **Signed & Notarized Releases:** Every distributed DMG is signed with Developer ID, built with **Hardened Runtime**, and notarized by Apple.
- **Verified Auto-Updates:** Sparkle 2 checks for updates over HTTPS and verifies every update archive cryptographically using EdDSA (`SUPublicEDKey`).
- **Strict Link Allowlist:** `⌘ + Click` and OSC 8 link handling restricts external URLs to `http`/`https` and validates local file paths strictly. Ghostty's fallback URL opener is blocked, and applications, packages, and executables fall back safely to revealing the item in Finder rather than executing it directly.
- **Restrictive File Permissions:** Persistent session storage (`~/Library/Application Support/Conch/conch.sqlite`, including `-wal` and `-shm`) and temporary shell integration / scrollback staging files (`~/Library/Caches/com.Verzional.Conch/`) are restricted to `0700` directory and `0600` file POSIX permissions. Temporary staged files are swept on both cold launch and app termination.
- **Hardened Read-Only Git Probes:** Background Git status and diff probes invoke `/usr/bin/git` directly (never through a shell) with `core.fsmonitor=false`, `diff.external=`, `--no-ext-diff`, `--no-textconv`, scrubbed `GIT_*` environment overrides, and dangling-symlink path guards. Conch performs no destructive Git mutation commands (`git checkout --`, `git add`, etc.).
- **Privacy-Safe Diagnostics:** **Help → Copy Diagnostics** outputs only non-sensitive metadata (app version, macOS version, architecture, shell type, FD limits, active theme/font/toggle values, line-numbered warning summaries without raw line values, and aggregate window/workspace/tab/pane counts). It never includes environment variables, filesystem paths, workspace names, command history, or raw config values.
