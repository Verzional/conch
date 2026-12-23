#!/usr/bin/env bash
# Conch verification gatekeeper.
#   ./scripts/verify.sh          fast: build app + run ConchTests
#   ./scripts/verify.sh --full   Release build + all tests (unit + UI)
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
RESULT_BUNDLE="$PROJECT_DIR/DerivedData/verify/TestResults.xcresult"
DUMPED_LOG=0

dump_log_tail() {
  if [ "$DUMPED_LOG" -eq 0 ] && [ -s "$LOG_FILE" ]; then
    DUMPED_LOG=1
    echo "Last 60 lines of raw log:" >&2
    tail -n 60 "$LOG_FILE" >&2
  fi
}

cleanup() {
  local exit_code=$?
  if [ "$exit_code" -ne 0 ]; then
    dump_log_tail
  fi
  rm -f "$LOG_FILE"
}

on_signal() {
  local sig="$1"
  echo "✖ Interrupted by SIG${sig}." >&2
  dump_log_tail
  rm -f "$LOG_FILE"
  if [ "$sig" = "INT" ]; then
    exit 130
  else
    exit 143
  fi
}

trap cleanup EXIT
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM

SIGNING_FLAGS=(CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO)
TEST_FLAGS=(
  -parallel-testing-enabled NO
  -test-timeouts-enabled YES
  -default-test-execution-time-allowance 60
  -resultBundlePath "$RESULT_BUNDLE"
)

run_xcodebuild() {
  local status=0
  echo "▶ xcodebuild $*"
  : > "$LOG_FILE"
  DUMPED_LOG=0
  set +e
  if [ -n "${CI:-}" ]; then
    xcodebuild "$@" 2>&1 | tee "$LOG_FILE"
  elif command -v xcbeautify >/dev/null 2>&1; then
    xcodebuild "$@" 2>&1 | tee "$LOG_FILE" | xcbeautify
  elif command -v xcpretty >/dev/null 2>&1; then
    xcodebuild "$@" 2>&1 | tee "$LOG_FILE" | xcpretty
  else
    xcodebuild "$@" 2>&1 | tee "$LOG_FILE" \
      | grep -vE '^[[:space:]]+/' \
      | grep -E 'error:|warning:|^Test (Case|Suite)|^\*\* |BUILD (SUCCEEDED|FAILED)|Test run|Suite .* (started|passed|failed)|Test .* (started|passed|failed)'
  fi
  status=${PIPESTATUS[0]}
  set -e
  if [ "$status" -ne 0 ]; then
    echo "✖ xcodebuild failed (exit $status)." >&2
    dump_log_tail
    exit "$status"
  fi
}

COMMON=(-project Conch.xcodeproj -scheme Conch -destination 'platform=macOS' -derivedDataPath "$PROJECT_DIR/DerivedData/verify")

if command -v swift >/dev/null 2>&1 && swift format --version >/dev/null 2>&1; then
  echo "▶ swift format lint --strict -r Conch ConchTests ConchUITests"
  swift format lint --strict -r Conch ConchTests ConchUITests
fi

if [ "$FULL_MODE" -eq 1 ]; then
  run_xcodebuild "${COMMON[@]}" -configuration Release build "${SIGNING_FLAGS[@]}"
  rm -rf "$RESULT_BUNDLE"
  run_xcodebuild "${COMMON[@]}" test "${TEST_FLAGS[@]}" "${SIGNING_FLAGS[@]}"
else
  rm -rf "$RESULT_BUNDLE"
  run_xcodebuild "${COMMON[@]}" -only-testing:ConchTests test "${TEST_FLAGS[@]}" "${SIGNING_FLAGS[@]}"
fi

echo "✔ Verification passed."
