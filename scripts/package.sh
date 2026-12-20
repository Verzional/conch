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

echo "🔨 Building Conch (Release)..."
rm -rf .release-build
xcodebuild -project Conch.xcodeproj \
    -scheme Conch \
    -configuration Release \
    -destination 'platform=macOS' \
    -derivedDataPath .release-build \
    CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO \
    clean build > /dev/null

APP_SRC=".release-build/Build/Products/Release/Conch.app"
APP_STAGE=".release-build/Conch.app"
rm -rf "$APP_STAGE"
cp -R "$APP_SRC" "$APP_STAGE"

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
    codesign -s "$SIGN_ID" --force --options runtime --preserve-metadata=entitlements "${TIMESTAMP_ARGS[@]}" "$APP_STAGE"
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
hdiutil create -volname "Conch" -srcfolder "$DMG_ROOT" -ov -format UDZO Conch.dmg > /dev/null
rm -rf "$DMG_ROOT"

if [ -n "$SIGN_ID" ]; then
    echo "🔏 Signing Conch.dmg..."
    codesign -s "$SIGN_ID" --force "${TIMESTAMP_ARGS[@]}" Conch.dmg
fi

# Optional Notarization step if NOTARY_PROFILE is configured
if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "🚀 Submitting to Apple Notary Service ($NOTARY_PROFILE)..."
    xcrun notarytool submit Conch.dmg --keychain-profile "$NOTARY_PROFILE" --wait
    echo "📎 Stapling notarization ticket..."
    xcrun stapler staple Conch.dmg
    echo "🔍 Validating notarization ticket & Gatekeeper assessment..."
    xcrun stapler validate Conch.dmg
    spctl --assess --type open --context context:primary-signature -vv Conch.dmg
fi

PACKAGE_SUCCEEDED=1
DMG_SHA256=$(shasum -a 256 Conch.dmg | awk '{print $1}')
echo "✅ DMG generated: Conch.dmg ($(du -h Conch.dmg | awk '{print $1}'))"
echo "   SHA256: $DMG_SHA256"
