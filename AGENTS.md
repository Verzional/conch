# AGENTS.md — Conch Agentic Workflow Guide

Welcome to **Conch**. This file specifies repository architecture, verification protocols, and pointers to domain rules and specialized skills.

---

## 1. Project Overview & Tech Stack

Conch is a minimalistic native macOS developer terminal built around a **Workspace Sidebar** (project containers) and a **Horizontal Tab Bar**. Each workspace keeps its terminal sessions (AI agent, dev server, shell) alive in the background. Product spec: `docs/PRD.md`; architecture spec: `docs/ARCHITECTURE.md`; roadmap: `docs/TASKS.md`.

- **Core Stack:** Swift, SwiftUI + targeted AppKit/WebKit bridges, `Lakr233/libghostty-spm` (`GhosttyTerminal`). Xcode 27+, filesystem-synchronized project. Build settings: `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`, `ENABLE_APP_SANDBOX = NO` (must stay disabled).
- **UI & Styling:** "Calm Monochrome" tokens in `Conch/Components/ConchTheme.swift`; hidden-titlebar window chrome.
- **Tooling:** `xcodebuild`, Swift Testing (`ConchTests`), XCUITest (`ConchUITests`); planned `pnpm` + Vite + TypeScript + CodeMirror 6 in `mini-editor/`.

---

## 2. Directory Architecture

```text
Conch/
├── AGENTS.md
├── CHANGELOG.md
├── .agents/
│   ├── rules/
│   │   ├── 00-general-engineering.md
│   │   ├── 01-verification-loop.md
│   │   ├── 02-swift-macos-architecture.md
│   │   ├── 03-macos-design-standards.md
│   │   └── 04-learned-patterns.md
│   └── skills/
│       ├── code-review/SKILL.md
│       └── perf-audit/SKILL.md
├── docs/                  # PRD.md, ARCHITECTURE.md, TASKS.md (outside the Xcode target)
├── scripts/               # verify.sh, install-hooks.sh, changelog.sh, repomix.sh
├── repomix.config.json    # Repomix Markdown bundle configuration
├── mini-editor/           # Vite + TS + CodeMirror 6 bundle (outside the Xcode target)
├── Conch.xcodeproj
├── Conch/                 # App target (vertical slices)
│   ├── App/               # Entry point, root layout, AppState
│   ├── Core/              # Shared @Observable models
│   ├── Features/          # Slices: Terminal, Workspaces, ...
│   ├── Components/        # Shared UI primitives + ConchTheme
│   └── Utilities/         # Cross-cutting SwiftUI/AppKit helpers
├── ConchTests/            # Swift Testing unit tests
└── ConchUITests/          # XCUITest UI tests
```

---

## 3. Engineering Operating Standards

### Git Branch & Commit Protocol

- Branch flow: trunk-based on `main` (`feature/* -> main`, or direct atomic commits to `main`).
- Commit format: Conventional Commits (`<type>(<scope>): <subject>`). Run `./scripts/install-hooks.sh` once per clone to enforce it. Subjects describe domain concepts, never raw file names or paths.
- Regenerate the changelog with `./scripts/changelog.sh`.

### Verification Scoping

Follow `.agents/rules/01-verification-loop.md`:

- **Skip checks:** Docs/markdown (`*.md`), comments, `.agents/` edits, static assets, or purely cosmetic copy/spacing tweaks with no logic change.
- **Fast gatekeeper (`./scripts/verify.sh`):** Required after modifying behavioral logic, types, tests, or project config.
- **Full build / release check (`./scripts/verify.sh --full`):** Required for entitlement/target/dependency changes or pre-release validation.

---

## 4. Conventional Commit Standards

| Type       | Description                                                      |
| :--------- | :--------------------------------------------------------------- |
| `feat`     | A new user-facing feature or capability                          |
| `fix`      | A bug fix                                                        |
| `refactor` | Code restructuring without functional change                     |
| `perf`     | Performance improvement                                          |
| `test`     | Adding or updating tests                                         |
| `docs`     | Documentation changes                                            |
| `style`    | Code formatting only (whitespace/indentation) — never UI changes |
| `chore`    | Build scripts, tooling, or configuration                         |

---

## 5. Domain Rules & Specialized Skills

Consult `.agents/rules/` for architectural invariants and empirical post-mortems, and `.agents/skills/` for focused audits:

- **General Engineering** (`.agents/rules/00-general-engineering.md`): Concurrency, null safety, tooling compliance, decomposition.
- **Verification Loop** (`.agents/rules/01-verification-loop.md`): Execution tiers and triage.
- **Architecture** (`.agents/rules/02-swift-macos-architecture.md`): VSA, `@Observable` boundary, terminal lifecycle.
- **Design Standards** (`.agents/rules/03-macos-design-standards.md`): Tokens, window chrome, shortcuts.
- **Learned Patterns** (`.agents/rules/04-learned-patterns.md`): Post-mortem ledger (`LP-XXX`).
- **Code Review** (`.agents/skills/code-review/SKILL.md`): Adversarial diff/PR checklist before presenting changes.
- **Performance Audit** (`.agents/skills/perf-audit/SKILL.md`): Rendering, resize, I/O, and test-speed audit.
