#!/usr/bin/env bash
# Regenerates the [Unreleased] section of CHANGELOG.md from Conventional Commits.
# Format: Keep a Changelog 1.1.0 + Semantic Versioning 2.0.0. Released "## [X.Y.Z]" sections are preserved.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

CHANGELOG="CHANGELOG.md"

latest_tag="$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)"
if [ -n "$latest_tag" ]; then
  range="${latest_tag}..HEAD"
else
  range="HEAD"
fi

TMP_NEW="$(mktemp -t conch-changelog.XXXXXX)"
TMP_OUT="$(mktemp -t conch-changelog-out.XXXXXX)"
trap 'rm -f "$TMP_NEW" "$TMP_OUT"' EXIT

git log --no-merges --pretty=format:%s "$range" | python3 -c '
import re, sys
sections = {"Added": [], "Changed": [], "Deprecated": [], "Removed": [], "Fixed": [], "Security": []}
mapping = {"feat": "Added", "refactor": "Changed", "perf": "Changed", "fix": "Fixed",
           "sec": "Security", "security": "Security", "revert": "Removed"}
pat = re.compile(r"^(?P<type>[a-z]+)(?:\((?P<scope>[^)]+)\))?(?P<bang>!)?: (?P<subject>.+)$")
for line in sys.stdin.read().splitlines():
    m = pat.match(line.strip())
    if not m:
        continue
    t = m.group("type")
    subject = m.group("subject")
    if t not in mapping or "changelog" in subject.lower():
        continue
    scope = m.group("scope")
    entry = ("- **%s:** %s" % (scope, subject)) if scope else ("- %s" % subject)
    sections[mapping[t]].append(entry)
out = []
for name in ["Added", "Changed", "Deprecated", "Removed", "Fixed", "Security"]:
    if sections[name]:
        out.append("### %s\n\n%s\n" % (name, "\n".join(sections[name])))
sys.stdout.write("\n".join(out))
' > "$TMP_NEW"

# Collect existing released sections (everything from the first "## [X.Y.Z" heading onward).
RELEASED=""
if [ -f "$CHANGELOG" ]; then
  RELEASED="$(awk '/^## \[[0-9]/{found=1} found{print}' "$CHANGELOG")"
fi

{
  echo "# Changelog"
  echo
  echo "All notable changes to this project are documented in this file."
  echo
  echo "The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),"
  echo "and this project adheres to [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)."
  echo
  echo "## [Unreleased]"
  echo
  if [ -s "$TMP_NEW" ]; then
    cat "$TMP_NEW"
  fi
  if [ -n "$RELEASED" ]; then
    echo
    echo "$RELEASED"
  fi
} > "$TMP_OUT"

mv "$TMP_OUT" "$CHANGELOG"
echo "✔ Updated $CHANGELOG"
