# Autonomous Verification Protocol

Match verification effort to change risk. Self-verify before declaring behavioral work complete.

---

## 1. Execution Scoping

- **Skip Verification:**
  - Markdown/documentation (`*.md`), comments, or `.agents/` rule/skill edits
  - Purely cosmetic UI tweaks (copy text, spacing/padding, icons, color tokens) with zero behavioral/type/logic change
  - Static assets (images, fonts, fixtures)
- **Fast Gatekeeper (`./scripts/verify.sh`):**
  - Behavioral Swift/TypeScript code, models, feature slices, AppKit/WebKit bridges, utilities, type definitions, tests, or build config
- **Full Build / Release Check (`./scripts/verify.sh --full`):**
  - Entitlement, target, Xcode project structure, or dependency (SPM/npm) changes
  - Window-chrome or responder-chain changes that warrant UI tests
  - Pre-release validation

---

## 2. Gatekeeper & Resource Cleanup

1. **Primary Gatekeeper:**
   ```bash
   ./scripts/verify.sh
   ```
   Runs `xcodebuild` for the `Conch` scheme (`platform=macOS`) as `test -only-testing:ConchTests` (compiles the app + unit tests, then runs unit tests). When `mini-editor/package.json` exists it also runs `pnpm --dir mini-editor verify`.
2. **Full Mode:**
   ```bash
   ./scripts/verify.sh --full
   ```
   Release build, the full test suite (`ConchTests` + `ConchUITests`), and `pnpm --dir mini-editor build` when `mini-editor/` is set up.
3. **Resource Cleanup:** The script keeps the raw `xcodebuild` log in a temp file, removed on `EXIT`. On failure it prints the tail of the raw log. It uses `set -o pipefail` and `PIPESTATUS` so filtering never masks a build/test failure.

---

## 3. Autonomous Triage Procedure

If verification fails:

1. **Read the exact error output:** Extract file path, line number, and compiler/test message.
2. **Inspect before editing:** Read the failing code in context. No shotgun fixes.
3. **Fix the root cause natively:** Resolve type, concurrency, or logic errors without suppression hacks.
4. **Re-run `./scripts/verify.sh`:** Report green only after it passes with zero regressions.

---

## 4. Regression Testing Standard

- Use Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect(...)`) in `ConchTests/`.
- Keep unit tests fast and deterministic: in-memory values or temp-directory fixtures, no sleeps, no live shell/PTY dependencies.
- Accompany bug fixes and new pure logic (path resolution, diff parsing, TOML decoding, tab sizing) with tests.
- Keep `ConchUITests/` out of the default gatekeeper; it runs only under `--full`.
