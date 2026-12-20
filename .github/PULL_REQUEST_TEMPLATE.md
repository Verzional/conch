## Summary

<!-- Briefly describe what this PR changes and why. -->

## Verification Checklist

- [ ] PR title follows **Conventional Commits** (`feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `style`, `chore`) with **no raw filenames or paths**.
- [ ] `./scripts/verify.sh` passes with zero Swift 6 compiler or concurrency warnings (or `./scripts/verify.sh --full` for entitlement, target, dependency, or window-chrome changes; N/A for docs-only PRs).
- [ ] Vertical Slice Architecture (VSA) boundaries are respected (see `docs/ARCHITECTURE.md` — only `Features/Terminal/` and `Core/TerminalPane` import `GhosttyTerminal`, and only `TerminalLeafView` uses `@ObservedObject`).
- [ ] `README.md`, `DESIGN.md`, and `docs/` are synced if user-facing behavior, config keys, themes, or keyboard shortcuts changed.
