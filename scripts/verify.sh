#!/usr/bin/env bash
# Conch verification gatekeeper.
#   ./scripts/verify.sh          fast: build app + run ConchTests (+ mini-editor verify if present)
#   ./scripts/verify.sh --full   Release build + all tests (unit + UI) (+ mini-editor verify/build if present)
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

FULL_MODE=0
for arg in "$@"; do
  case "$arg" in
    --full) FULL_MODE=1 ;;
    -h|--help) sed -n '2,4p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done

LOG_FILE="$(mktemp -t conch-verify.XXXXXX)"
cleanup() { rm -f "$LOG_FILE"; }
trap cleanup EXIT

SIGNING_FLAGS=(CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO)

run_xcodebuild() {
  local status=0
  echo "▶ xcodebuild $*"
  : > "$LOG_FILE"
  set +e
  if command -v xcbeautify >/dev/null 2>&1; then
    xcodebuild "$@" 2>&1 | tee "$LOG_FILE" | xcbeautify
  elif command -v xcpretty >/dev/null 2>&1; then
    xcodebuild "$@" 2>&1 | tee "$LOG_FILE" | xcpretty
  else
    xcodebuild "$@" 2>&1 | tee "$LOG_FILE" \
      | grep -vE '^[[:space:]]+/' \
      | grep -E 'error:|warning:|^Test (Case|Suite)|^\*\* |BUILD (SUCCEEDED|FAILED)|Test run|Suite .* (started|passed|failed)|Test .* (started|passed|failed)' || true
  fi
  status=${PIPESTATUS[0]}
  set -e
  if [ "$status" -ne 0 ]; then
    echo "✖ xcodebuild failed (exit $status). Last 60 lines of raw log:" >&2
    tail -n 60 "$LOG_FILE" >&2
    exit "$status"
  fi
}

COMMON=(-project Conch.xcodeproj -scheme Conch -destination 'platform=macOS' -derivedDataPath "$PROJECT_DIR/DerivedData/verify")

if [ "$FULL_MODE" -eq 1 ]; then
  run_xcodebuild "${COMMON[@]}" -configuration Release build "${SIGNING_FLAGS[@]}"
  run_xcodebuild "${COMMON[@]}" test "${SIGNING_FLAGS[@]}"
else
  run_xcodebuild "${COMMON[@]}" -only-testing:ConchTests test "${SIGNING_FLAGS[@]}"
fi

if [ -f mini-editor/package.json ]; then
  echo "▶ pnpm --dir mini-editor verify"
  pnpm --dir mini-editor verify
  if [ "$FULL_MODE" -eq 1 ]; then
    echo "▶ pnpm --dir mini-editor build"
    pnpm --dir mini-editor build
  fi
else
  echo "ℹ mini-editor/package.json not found; skipping mini-editor checks."
fi

echo "✔ Verification passed."
