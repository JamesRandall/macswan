#!/bin/sh
# Builds build/MacSwan.app.
#
#   scripts/build-app.sh                  ad-hoc signed, this Mac's architecture
#   DEV=1 scripts/build-app.sh            for working on it: builds in seconds, runs a little slower
#   UNIVERSAL=1 SIGN_IDENTITY="Developer ID Application: ..." scripts/build-app.sh
#
# With a signing identity, everything's signed for notarisation: hardened
# runtime and secure timestamps, inside out (scripts/release.sh does this).
# The app carries macswan-mcp and macswan-cli, so an installed copy works
# with `claude mcp add macswan -- /Applications/MacSwan.app/Contents/MacOS/macswan-mcp --attach`.
set -e
cd "$(dirname "$0")/.."

CONFIG=release
if [ -n "$DEV" ]; then
    CONFIG=debug
    export PROFILE=quick
fi
scripts/build-core.sh
if [ -n "$UNIVERSAL" ]; then
    ARCHS="--arch arm64 --arch x86_64"
fi
swift build -j ${JOBS:-3} -c $CONFIG $ARCHS
BIN=$(swift build -c $CONFIG $ARCHS --show-bin-path)

APP=build/MacSwan.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/MacSwan" "$BIN/macswan-mcp" build/bin/macswan-cli "$APP/Contents/MacOS/"
cp Apps/MacSwan/Info.plist "$APP/Contents/Info.plist"
# The icon's layers are drawn by Tools/icon/draw.swift. (Absolute paths:
# actool hands the work to a helper that resolves others from elsewhere.)
xcrun actool "$PWD/Apps/MacSwan/Resources/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon AppIcon \
    --output-partial-info-plist "$PWD/build/AppIcon-partial.plist" > /dev/null
rm -f build/AppIcon-partial.plist
cp WHATSNEW.md "$APP/Contents/Resources/WhatsNew.md"
ditto resources/programs "$APP/Contents/Resources/programs"
ditto Licences "$APP/Contents/Resources/Licences"
cp LICENSE "$APP/Contents/Resources/Licences/MacSwan.txt"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

set_plist() { [ -z "$2" ] || plutil -replace "$1" -string "$2" "$APP/Contents/Info.plist"; }
set_plist SUPublicEDKey "$SPARKLE_PUBLIC_KEY"
set_plist SUFeedURL "$SPARKLE_FEED_URL"
set_plist CFBundleShortVersionString "$VERSION"
set_plist CFBundleVersion "$BUILD_NUMBER"

IDENTITY="${SIGN_IDENTITY:--}"
if [ "$IDENTITY" = "-" ]; then
    # Ad hoc: no hardened runtime, whose library validation would reject
    # the (also ad hoc, so "different team") Sparkle framework.
    OPTIONS="--timestamp=none"
else
    OPTIONS="--options runtime --timestamp"
fi
sign() { codesign --force $OPTIONS --sign "$IDENTITY" "$@" 2>&1 | grep -v "replacing existing signature" || true; }
# Sparkle's helpers first, then the framework, the tools and the app.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign "$APP/Contents/MacOS/macswan-mcp"
sign "$APP/Contents/MacOS/macswan-cli"
sign "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"
