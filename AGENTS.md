# AGENTS.md — Conch

Native macOS 15+ (Universal — Apple Silicon & Intel) developer terminal built around persistent project workspaces (Workspace Sidebar + Horizontal Tab Bar), keeping background terminal sessions alive per repository.

- **Stack:** Swift 6, SwiftUI + AppKit (`Lakr233/libghostty-spm`, `Sparkle`, `SQLite3` WAL, `FSEvents`), Xcode 27+ filesystem-synchronized target (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`, `ENABLE_APP_SANDBOX = NO` must stay disabled).
- **Branch Flow:** Trunk-based (`feature/* -> main`) · Conventional Commits (`feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `style`, `chore`); subjects describe domain concepts, never raw filenames or paths. Run `./scripts/install-hooks.sh` once per clone; never bypass hooks (`--no-verify`). Regenerate changelog via `./scripts/changelog.sh`.

## Directory Map

```text
Conch/
├── AGENTS.md
├── DESIGN.md              # Calm Monochrome Apple/SwiftUI token spec
├── CONTRIBUTING.md        # Contributor setup, workflow & PR guidelines
├── SECURITY.md            # Vulnerability reporting & security model
├── CHANGELOG.md
├── assets/                # README preview screenshots
├── .github/               # Issue forms, PR template & CI workflow
├── docs/                  # PRD, ARCHITECTURE, TASKS, DECISIONS (outside Xcode target)
├── scripts/               # verify.sh, install-hooks.sh, changelog.sh, package.sh, release.sh, repomix.sh
├── .swift-format          # Swift 6 formatter & lint config (4-space indent, 115-col limit)
├── repomix.config.json    # Repomix context bundle config
├── .agents/
│   ├── hooks.json         # Fail-closed PreToolUse secret/lockfile/bloat/force-push guard
│   ├── rules/             # Trigger-gated rules (stack.md, ui.md, learned-patterns.md)
│   └── skills/            # Conch-specific perf-audit checklist
├── Conch.xcodeproj
├── Conch/                 # App target (App/, Core/, Features/, Components/, Utilities/, Resources/)
├── ConchTests/            # Swift Testing unit tests
└── ConchUITests/          # XCUITest UI tests
```

## Verification & Triage

- **Skip:** Markdown (`*.md`), comments, `.agents/` edits, static assets, or purely cosmetic copy/spacing tweaks with zero logic change.
- **Targeted First:** Run affected `ConchTests` suite/tests first before broader verification when iterating on a single slice.
- **Fast (`./scripts/verify.sh`):** Required after behavioral code, types, tests, or build config changes (`xcodebuild ... -only-testing:ConchTests test`).
- **Full (`./scripts/verify.sh --full`):** Required for entitlement, target, dependency, window-chrome/responder changes, or pre-release checks (Release build + `ConchTests` + `ConchUITests`).
- **Triage:** Keep passing output concise. On failure, read exact `file:line` output, inspect surrounding code before editing, fix natively with zero compiler/concurrency warnings, and re-run until green.

## Codebase Navigation (CodeGraph)

- Prefer CLI graph queries (`codegraph explore "<query>"`, `codegraph callers <sym>`, `codegraph impact <sym>`, `codegraph query <name>`) before broad greps or multi-file reads.
- Scope tests with `git diff --name-only HEAD | codegraph affected --stdin --quiet` when targeting changes; run `codegraph sync` if stale (`codegraph index` after upgrades).
- Static analysis only—verify dynamic dispatch/reflection separately; never read the SQLite index directly.

## Reference Index (Read On Demand)

- `docs/ARCHITECTURE.md` — System map, VSA boundaries, data flow, invariants
- `docs/PRD.md` — Scope, visual spec, keyboard shortcuts, acceptance criteria
- `docs/TASKS.md` — Active milestone backlog & roadmap
- `docs/DECISIONS.md` — Append-only architectural decision log (ADRs)
- `DESIGN.md` — Calm Monochrome palettes, typography, chrome dimensions, motion
- `.agents/rules/learned-patterns.md` — Empirical post-mortems (`LP-001`–`LP-008`)
- `.agents/skills/perf-audit/SKILL.md` — Compositor, ViewBridge, I/O, and FD audit
