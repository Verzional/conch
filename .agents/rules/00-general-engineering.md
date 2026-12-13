# General Engineering Standards

Foundational code-quality, safety, typing, and modularity rules for **Conch** (Swift / SwiftUI / AppKit on macOS, plus TypeScript in `mini-editor/`).

---

## 1. Concurrency & State Safety

- The app target builds with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES`. UI and `@Observable` state mutations stay on `@MainActor`.
- Run `FSEvents`, `Process` (`git`), `SQLiteSessionStore` (`SQLite3` WAL), TOML parsing, and completion indexing off the main actor (Swift `actor`s or background tasks). Publish **immutable `Sendable` value snapshots** back to `@MainActor` models.
- Respect Swift 6 actor reentrancy: re-validate actor state after every `await` suspension point rather than assuming pre-`await` locals still hold.
- Mark closures handed to C, GCD, or Foundation callbacks (`FSEvents`, `Process.terminationHandler`, `NotificationCenter`) as `nonisolated` / `@Sendable` so they never trap on background-thread `@MainActor` isolation checks.
- Capture `[weak self]` in escaping closures, AppKit delegates, notification observers, and `WKScriptMessageHandler` implementations (Phase 5 / planned).
- Do not use `@unchecked Sendable` unless the synchronization invariant is documented next to it.

## 2. Null Safety & Defensive Boundaries

- No force unwraps (`!`), `try!`, or force casts (`as!`) in production code.
- TypeScript (`mini-editor/`, Phase 5 / planned): no `any` (use `unknown` + narrowing); explicit return types on exported functions.
- Validate untrusted input at system boundaries with explicit error handling: global `~/.config/conch/config.toml` presets, relative git paths (reject NUL bytes, `..` traversal, and symlink escapes outside workspace roots), ANSI scrollback sanitization, OSC 7/8/133 strings, filesystem paths, and `WKScriptMessageHandler` payloads (Phase 5 / planned).

## 3. Clean Tooling Compliance

- Code must build with zero compiler warnings and zero concurrency warnings.
- No inline suppression bypasses (`// eslint-disable`, `@preconcurrency` shortcuts, `nonisolated(unsafe)`) unless strictly justified for external FFI/generated code, with a comment explaining why.

## 4. Pure Core / Imperative Shell & Decomposition

- Keep path resolution, diff parsing, TOML decoding, and tab-width calculations pure and deterministic.
- Isolate side effects (PTY, AppKit, `WKWebView`, filesystem, subprocesses) at slice edges.
- Decompose SwiftUI `body` implementations longer than ~80 lines into focused subviews. Keep `body` free of side effects, disk I/O, and async work (use `.task` / `.onChange`).
