#!/usr/bin/env bash
# Packs the Conch repository into repomix-output.md using repomix.config.json.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

if command -v repomix >/dev/null 2>&1; then
  exec repomix "$@"
else
  exec pnpm dlx repomix "$@"
fi
