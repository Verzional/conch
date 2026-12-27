#!/bin/zsh
# ==============================================================================
# Conch Unified Release Orchestrator
# ==============================================================================
# Usage:
#   ./scripts/release.sh <version> [notes] [--build <N>] [--keep-changelog] [--yes] [--dry-run] [--skip-tests]
#
# Example:
#   ./scripts/release.sh 1.1.0 "- Maintenance and stability improvements" --yes
#   ./scripts/release.sh 1.0.0 --build 1 --keep-changelog --dry-run
# ==============================================================================

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

cleanup() {
    rm -rf .release-build Conch.dmg
}
trap cleanup EXIT

TARGET_VERSION=""
CUSTOM_NOTES=""
DRY_RUN=false
AUTO_CONFIRM=false
SKIP_TESTS=false
BUILD_OVERRIDE=""
KEEP_CHANGELOG=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --yes|-y) AUTO_CONFIRM=true; shift ;;
        --skip-tests) SKIP_TESTS=true; shift ;;
        --keep-changelog) KEEP_CHANGELOG=true; shift ;;
        --build)
            if [[ $# -lt 2 || ! "$2" =~ ^[1-9][0-9]*$ ]]; then
                echo "Error: --build requires a positive integer." >&2
                exit 1
            fi
            BUILD_OVERRIDE="$2"
            shift 2
            ;;
        --build=*)
            BUILD_OVERRIDE="${1#--build=}"
            if [[ ! "$BUILD_OVERRIDE" =~ ^[1-9][0-9]*$ ]]; then
                echo "Error: --build requires a positive integer." >&2
                exit 1
            fi
            shift
            ;;
        *)
            if [ -z "$TARGET_VERSION" ]; then
                TARGET_VERSION="${1#v}"
            elif [ -z "$CUSTOM_NOTES" ]; then
                CUSTOM_NOTES="$1"
            fi
            shift
            ;;
    esac
done

if [ -z "$TARGET_VERSION" ]; then
    echo "Usage: ./scripts/release.sh <version> [notes] [--build <N>] [--keep-changelog] [--yes] [--dry-run] [--skip-tests]"
    exit 1
fi

if [[ ! "$TARGET_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
    echo "Error: Invalid version '${TARGET_VERSION}'. Expected semver (e.g. 1.2.3 or 1.2.3-rc.1)." >&2
    exit 1
fi

TAG_NAME="v${TARGET_VERSION}"
for cmd in git xcodebuild codesign hdiutil gh python3 swift; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required tool: $cmd"; exit 1; }
done

if git rev-parse "$TAG_NAME" >/dev/null 2>&1; then
    echo "Tag ${TAG_NAME} already exists locally."
    exit 1
fi

CURRENT_BUILD=$(python3 -c '
import re, pathlib
text = pathlib.Path("Conch.xcodeproj/project.xcproj").read_text()
m = re.search(r"\"CURRENT_PROJECT_VERSION\":\s*\"(\d+)\"", text)
print(m.group(1) if m else "1")
')
if [ -n "$BUILD_OVERRIDE" ]; then
    NEW_BUILD="$BUILD_OVERRIDE"
else
    NEW_BUILD=$((CURRENT_BUILD + 1))
fi

echo "==> Releasing Conch ${TAG_NAME} (build ${NEW_BUILD})"
if [ "$DRY_RUN" = true ]; then
    echo "Dry run complete. No files modified."
    exit 0
fi

# Pre-flight safety guards (offline-safe dry run already exited above)
CURRENT_BRANCH=$(git branch --show-current)
if [ "$CURRENT_BRANCH" != "main" ]; then
    echo "Error: Releases must be run from 'main' (currently on '${CURRENT_BRANCH:-detached HEAD}')." >&2
    exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
    echo "Error: Working tree is dirty. Commit or stash changes before releasing." >&2
    exit 1
fi
if ! gh auth status >/dev/null 2>&1; then
    echo "Error: GitHub CLI is not authenticated. Run 'gh auth login' first." >&2
    exit 1
fi
if git ls-remote --exit-code --tags origin "refs/tags/${TAG_NAME}" >/dev/null 2>&1; then
    echo "Error: Tag ${TAG_NAME} already exists on origin." >&2
    exit 1
fi
git fetch origin main
if ! git merge-base --is-ancestor origin/main HEAD; then
    echo "Error: Local 'main' is behind 'origin/main'. Pull or rebase before releasing." >&2
    exit 1
fi
PREV_TAG=$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)
if [ -z "$PREV_TAG" ] && [ "$KEEP_CHANGELOG" = false ]; then
    echo "Error: No prior 'v*' tag exists (initial release). Pass --keep-changelog to preserve the curated [Unreleased] section in CHANGELOG.md." >&2
    exit 1
fi

if [ "$AUTO_CONFIRM" = false ]; then
    read -q "REPLY?Proceed with releasing ${TAG_NAME} (build ${NEW_BUILD})? [y/N] "
    echo ""
    [[ "$REPLY" =~ ^[Yy]$ ]] || exit 0
fi

if [ "$SKIP_TESTS" = false ]; then
    ./scripts/verify.sh --full
fi

python3 - "$TARGET_VERSION" "$NEW_BUILD" <<'PY'
import re, sys, pathlib
ver, build = sys.argv[1], sys.argv[2]
p = pathlib.Path("Conch.xcodeproj/project.xcproj")
text = p.read_text()
text = re.sub(r'"MARKETING_VERSION":\s*"[^"]+"', f'"MARKETING_VERSION": "{ver}"', text)
text = re.sub(r'"CURRENT_PROJECT_VERSION":\s*"[^"]+"', f'"CURRENT_PROJECT_VERSION": "{build}"', text)
p.write_text(text)
PY

NOTARY_PROFILE="${NOTARY_PROFILE:-conch-notary}" ./scripts/package.sh --timestamp
DMG_SHA256=$(shasum -a 256 Conch.dmg | awk '{print $1}')
DMG_LEN=$(stat -f%z Conch.dmg)
PUB_DATE=$(LC_ALL=C date "+%a, %d %b %Y %H:%M:%S %z")

# Sign DMG with Sparkle EdDSA (required so Sparkle 2 never receives an unsigned appcast entry)
find_sign_update() {
    if [ -d ".release-build" ]; then
        find ".release-build" -path "*/Sparkle/bin/sign_update" -type f -perm +111 2>/dev/null | head -n 1 || true
    fi
}

SIGN_UPDATE=$(find_sign_update)
if [ -z "$SIGN_UPDATE" ]; then
    echo "Error: Could not find Sparkle's sign_update tool inside .release-build." >&2
    exit 1
fi
ED_SIG=$("$SIGN_UPDATE" -p Conch.dmg 2>/dev/null || true)
if [ -z "$ED_SIG" ]; then
    echo "Error: sign_update produced an empty EdDSA signature for Conch.dmg." >&2
    exit 1
fi
SUPUBLIC_ED_KEY=$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" Info.plist 2>/dev/null || true)
if [ -z "$SUPUBLIC_ED_KEY" ]; then
    echo "Error: Info.plist is missing SUPublicEDKey." >&2
    exit 1
fi
if ! "$SIGN_UPDATE" --verify Conch.dmg "$ED_SIG" >/dev/null 2>&1; then
    echo "Error: sign_update failed to verify EdDSA signature for Conch.dmg." >&2
    exit 1
fi
swift - "$SUPUBLIC_ED_KEY" "$ED_SIG" "Conch.dmg" <<'SWIFT'
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4,
      let pubData = Data(base64Encoded: args[1]),
      let sigData = Data(base64Encoded: args[2]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData),
      let fileData = try? Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe),
      key.isValidSignature(sigData, for: fileData)
else {
    fputs("Error: EdDSA signature does not match Info.plist SUPublicEDKey.\n", stderr)
    exit(1)
}
SWIFT
ED_SIG_ATTR=" sparkle:edSignature=\"${ED_SIG}\""

python3 - "$TARGET_VERSION" "$NEW_BUILD" "$PUB_DATE" "$DMG_LEN" "$ED_SIG_ATTR" <<'PY'
import sys, pathlib
ver, build, pub_date, length, ed_sig = sys.argv[1:6]
p = pathlib.Path("appcast.xml")
text = p.read_text()
item = f"""    <item>
      <title>Conch {ver}</title>
      <pubDate>{pub_date}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{ver}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/Verzional/conch/releases/download/v{ver}/Conch.dmg" length="{length}" type="application/octet-stream"{ed_sig} />
    </item>
"""
marker = "    <language>en</language>\n"
assert marker in text
if f"<sparkle:shortVersionString>{ver}</sparkle:shortVersionString>" in text:
    sys.exit(f"Error: appcast.xml already contains shortVersionString {ver}")
if f"<sparkle:version>{build}</sparkle:version>" in text:
    sys.exit(f"Error: appcast.xml already contains sparkle:version {build}")
p.write_text(text.replace(marker, marker + item, 1))
PY

if [ "$KEEP_CHANGELOG" = false ]; then
    ./scripts/changelog.sh
fi
TODAY=$(date "+%Y-%m-%d")
python3 - "$TARGET_VERSION" "$TODAY" <<'PY'
import sys, pathlib
ver, today = sys.argv[1], sys.argv[2]
p = pathlib.Path("CHANGELOG.md")
text = p.read_text()
if f"## [{ver}]" not in text:
    p.write_text(text.replace("## [Unreleased]\n", f"## [Unreleased]\n\n## [{ver}] - {today}\n", 1))
PY

git add Conch.xcodeproj/project.xcproj appcast.xml CHANGELOG.md
git commit -m "chore(release): prepare Conch ${TAG_NAME}"
git tag -a "$TAG_NAME" -m "Conch ${TAG_NAME}"
git push origin "$TAG_NAME"

if [ -n "$CUSTOM_NOTES" ]; then
    CHANGES_BODY="$CUSTOM_NOTES"
elif [ -n "$PREV_TAG" ]; then
    CHANGES_BODY=$(git log "${PREV_TAG}..HEAD" --no-merges --pretty=format:"- %s" | grep -v "^- chore(release):" | grep -v "^- docs(changelog):" || echo "- Maintenance and stability improvements")
else
    CHANGES_BODY=$(python3 - "$TARGET_VERSION" <<'PY'
import re, sys, pathlib
ver = re.escape(sys.argv[1])
p = pathlib.Path("CHANGELOG.md")
if p.exists():
    text = p.read_text()
    m = re.search(rf"^## \[{ver}\][^\n]*\n(.*?)(?=^## \[|\Z)", text, flags=re.M | re.S)
    if m:
        body = m.group(1).strip()
        if body:
            print(body)
PY
)
    if [ -z "$CHANGES_BODY" ]; then
        CHANGES_BODY="- Initial release"
    fi
fi

RELEASE_NOTES=$(cat << EOF
### What's Changed
${CHANGES_BODY}

### Install
\`\`\`sh
brew install --cask verzional/tap/conch
\`\`\`
Or download \`Conch.dmg\` below and drag \`Conch.app\` into \`/Applications\`.
EOF
)

gh release create "$TAG_NAME" Conch.dmg \
    --title "$TAG_NAME" \
    --notes "$RELEASE_NOTES" \
    --draft

git push origin main

gh release edit "$TAG_NAME" --draft=false

TAP_REPO="Verzional/homebrew-tap"
CASK_PATH="Casks/conch.rb"
EXISTING_SHA=$(gh api "repos/${TAP_REPO}/contents/${CASK_PATH}" --jq '.sha' 2>/dev/null || true)
CASK_CONTENT=$(cat << EOF
cask "conch" do
  version "${TARGET_VERSION}"
  sha256 "${DMG_SHA256}"

  url "https://github.com/Verzional/conch/releases/download/v#{version}/Conch.dmg"
  name "Conch"
  desc "Native macOS terminal with persistent project workspaces, powered by Ghostty"
  homepage "https://github.com/Verzional/conch"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sequoia
  depends_on arch: :arm64

  app "Conch.app"

  zap trash: [
    "~/.config/conch",
    "~/Library/Application Support/Conch",
    "~/Library/Caches/com.Verzional.Conch",
    "~/Library/Preferences/com.Verzional.Conch.plist",
  ]
end
EOF
)
CASK_B64=$(printf '%s\n' "$CASK_CONTENT" | base64)
if [ -n "$EXISTING_SHA" ]; then
    gh api --method PUT "repos/${TAP_REPO}/contents/${CASK_PATH}" \
        --field message="chore(cask): bump conch to ${TARGET_VERSION}" \
        --field content="$CASK_B64" \
        --field sha="$EXISTING_SHA" > /dev/null
else
    gh api --method PUT "repos/${TAP_REPO}/contents/${CASK_PATH}" \
        --field message="feat(cask): add conch ${TARGET_VERSION}" \
        --field content="$CASK_B64" > /dev/null
fi

echo "✅ Released Conch ${TAG_NAME} (DMG + Sparkle appcast + Homebrew Cask)"
