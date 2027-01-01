#!/bin/zsh
set -euo pipefail

DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$DIR"

PACKAGE_SUCCEEDED=0
cleanup() {
    rm -rf .release-build/dmg_root
    if [ "$PACKAGE_SUCCEEDED" -ne 1 ]; then
        rm -rf .release-build Conch.dmg
    fi
}
trap cleanup EXIT

echo "🔨 Building Conch (Release, Universal arm64 + x86_64)..."
rm -rf .release-build
xcodebuild -project Conch.xcodeproj \
    -scheme Conch \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath .release-build \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO \
    clean build > /dev/null

APP_SRC=".release-build/Build/Products/Release/Conch.app"
APP_STAGE=".release-build/Conch.app"
rm -rf "$APP_STAGE"
cp -R "$APP_SRC" "$APP_STAGE"

verify_universal_binary() {
    local binary_path="$1"
    local label="$2"
    local archs
    archs=$(lipo -archs "$binary_path" 2>/dev/null || true)
    if [[ " $archs " != *" arm64 "* ]] || [[ " $archs " != *" x86_64 "* ]]; then
        echo "Error: $label is not a universal binary (found architectures: '${archs:-none}', expected: arm64 x86_64)." >&2
        exit 1
    fi
    echo "   Verified universal binary ($label): $archs"
}

echo "🔍 Verifying universal Mach-O architectures..."
verify_universal_binary "$APP_STAGE/Contents/MacOS/Conch" "Conch"
SPARKLE_BIN="$APP_STAGE/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle"
if [ -f "$SPARKLE_BIN" ]; then
    verify_universal_binary "$SPARKLE_BIN" "Sparkle.framework"
fi

# Detect Developer ID Application signing identity, fallback to ad-hoc (-)
SIGN_ID=$(security find-identity -p codesigning -v | grep "Developer ID Application:" | head -n 1 | awk -F '"' '{print $2}' || true)

if [ -n "$SIGN_ID" ]; then
    echo "🔏 Signing with Developer ID: $SIGN_ID"
    TIMESTAMP_ARGS=("--timestamp=none")
    if [ -n "${NOTARY_PROFILE:-}" ] || [ "${1:-}" = "--timestamp" ]; then
        TIMESTAMP_ARGS=("--timestamp")
    fi
    SPARKLE_DIR="$APP_STAGE/Contents/Frameworks/Sparkle.framework/Versions/B"
    if [ -d "$SPARKLE_DIR" ]; then
        echo "   Signing Sparkle framework components..."
        codesign -s "$SIGN_ID" --force --options runtime --preserve-metadata=entitlements "${TIMESTAMP_ARGS[@]}" "$SPARKLE_DIR/XPCServices/Downloader.xpc"
        codesign -s "$SIGN_ID" --force --options runtime --preserve-metadata=entitlements "${TIMESTAMP_ARGS[@]}" "$SPARKLE_DIR/XPCServices/Installer.xpc"
        codesign -s "$SIGN_ID" --force --options runtime "${TIMESTAMP_ARGS[@]}" "$SPARKLE_DIR/Updater.app"
        codesign -s "$SIGN_ID" --force --options runtime "${TIMESTAMP_ARGS[@]}" "$SPARKLE_DIR/Autoupdate"
        codesign -s "$SIGN_ID" --force --options runtime "${TIMESTAMP_ARGS[@]}" "$APP_STAGE/Contents/Frameworks/Sparkle.framework"
    fi
    echo "   Signing Conch.app..."
    codesign -s "$SIGN_ID" --force --options runtime "${TIMESTAMP_ARGS[@]}" "$APP_STAGE"
    if codesign -d --entitlements - "$APP_STAGE" 2>/dev/null | grep -q "get-task-allow"; then
        echo "Error: Conch.app still contains com.apple.security.get-task-allow." >&2
        exit 1
    fi
    echo "   Verifying Conch.app signature..."
    codesign --verify --deep --strict --verbose=2 "$APP_STAGE"
else
    if [ -n "${NOTARY_PROFILE:-}" ] || [ "${1:-}" = "--timestamp" ]; then
        echo "Error: Developer ID Application signing identity is required when --timestamp or NOTARY_PROFILE is set." >&2
        exit 1
    fi
    echo "⚠️  Developer ID not found. Signing ad-hoc..."
    codesign -s - --force --deep "$APP_STAGE"
fi

echo "📦 Packaging Conch.dmg..."
DMG_ROOT=".release-build/dmg_root"
rm -rf "$DMG_ROOT"
mkdir -p "$DMG_ROOT"
cp -R "$APP_STAGE" "$DMG_ROOT/"
ln -s /Applications "$DMG_ROOT/Applications"

rm -f Conch.dmg
diskutil image create from --volumeName "Conch" --format UDZO "$DMG_ROOT" Conch.dmg > /dev/null
rm -rf "$DMG_ROOT"

if [ -n "$SIGN_ID" ]; then
    echo "🔏 Signing Conch.dmg..."
    codesign -s "$SIGN_ID" --force "${TIMESTAMP_ARGS[@]}" Conch.dmg
fi

# Optional Notarization step if NOTARY_PROFILE is configured
if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "🚀 Submitting to Apple Notary Service ($NOTARY_PROFILE)..."
    NOTARY_LOG=".release-build/notary.log"
    xcrun notarytool submit Conch.dmg --keychain-profile "$NOTARY_PROFILE" --wait | tee "$NOTARY_LOG"
    NOTARY_STATUS=$(awk '/^[[:space:]]*status:/ {s=$2} END {print s}' "$NOTARY_LOG")
    NOTARY_ID=$(awk '/^[[:space:]]*id:/ {print $2; exit}' "$NOTARY_LOG")
    if [ "$NOTARY_STATUS" != "Accepted" ]; then
        echo "Error: Notarization failed (status: ${NOTARY_STATUS:-unknown})." >&2
        if [ -n "${NOTARY_ID:-}" ]; then
            xcrun notarytool log "$NOTARY_ID" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        fi
        exit 1
    fi
    echo "📎 Stapling notarization ticket..."
    xcrun stapler staple Conch.dmg
    xcrun stapler validate Conch.dmg
    spctl --assess --type open --context context:primary-signature -vv Conch.dmg
fi

PACKAGE_SUCCEEDED=1
DMG_SHA256=$(shasum -a 256 Conch.dmg | awk '{print $1}')
echo "✅ DMG generated: Conch.dmg ($(du -h Conch.dmg | awk '{print $1}'))"
echo "   SHA256: $DMG_SHA256"
