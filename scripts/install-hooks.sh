#!/usr/bin/env bash
# Installs a commit-msg hook enforcing Conventional Commits and banning raw file paths in subjects.
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"
HOOK_PATH="$(git rev-parse --git-path hooks/commit-msg)"
mkdir -p "$(dirname "$HOOK_PATH")"

cat > "$HOOK_PATH" <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail

first_line="$(head -n 1 "$1" | tr -d '\r')"

if [[ "$first_line" =~ ^(Merge|Revert)[[:space:]] ]]; then
  exit 0
fi

type_re='^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([a-zA-Z0-9_/-]+\))?(!)?: .+'
if ! [[ "$first_line" =~ $type_re ]]; then
  echo "✖ Commit subject must follow Conventional Commits:" >&2
  echo "    <type>(<scope>): <subject>   e.g. feat(tabs): add shrinking tab bar" >&2
  echo "  Types: feat fix docs style refactor perf test build ci chore revert" >&2
  exit 1
fi

subject="${first_line#*: }"
ext_re='\.(swift|go|rs|py|ts|tsx|js|jsx|mjs|cjs|sh|json|md|xcodeproj|xcproj|plist|yaml|yml|toml)([^a-zA-Z0-9]|$)'
path_re='(^|[[:space:]])[a-zA-Z0-9._-]+/[a-zA-Z0-9._/-]+'
if [[ "$subject" =~ $ext_re ]] || [[ "$subject" =~ $path_re ]]; then
  echo "✖ Commit subject must not contain raw file names or paths." >&2
  echo "  Describe the domain concept or component instead (e.g. 'add tab bar', not 'add TabBarView.swift')." >&2
  exit 1
fi
HOOK

chmod +x "$HOOK_PATH"
echo "✔ Installed commit-msg hook at $(git rev-parse --git-path hooks/commit-msg)"
