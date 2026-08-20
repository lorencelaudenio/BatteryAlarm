#!/bin/bash
# build.sh — compiles, bundles, and code-signs BatteryAlarm.app
#
# Usage:
#   ./build.sh            # build + sign only
#   ./build.sh --dmg       # build + sign + create a .dmg installer
#
# Requires: Xcode Command Line Tools (swiftc, lipo, codesign, hdiutil).
# Run `xcode-select --install` first if these aren't available.
#
# To sign with a real Developer ID (for distribution outside your own Mac),
# export SIGN_IDENTITY before running, e.g.:
#   export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID1234)"
#   ./build.sh --dmg
#
# Left unset, it defaults to ad-hoc signing ("-"), which is fine for
# running the app locally on the Mac that built it, but Gatekeeper will
# block it on any other Mac unless it's notarized with a real identity.

set -euo pipefail

APP_NAME="BatteryAlarm"
BUILD_DIR="build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "==> Cleaning build directory"
rm -rf "$BUILD_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

echo "==> Compiling for x86_64 (Intel)"
swiftc -O -target x86_64-apple-macosx12.0 \
    Sources/*.swift \
    -o "$BUILD_DIR/${APP_NAME}-x86_64" \
    -framework Cocoa -framework IOKit -framework AVFoundation -framework UserNotifications

echo "==> Compiling for arm64 (Apple Silicon)"
swiftc -O -target arm64-apple-macosx12.0 \
    Sources/*.swift \
    -o "$BUILD_DIR/${APP_NAME}-arm64" \
    -framework Cocoa -framework IOKit -framework AVFoundation -framework UserNotifications

echo "==> Creating universal binary"
lipo -create -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME" \
    "$BUILD_DIR/${APP_NAME}-x86_64" \
    "$BUILD_DIR/${APP_NAME}-arm64"

chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Copying Info.plist"
cp Resources/Info.plist "$APP_BUNDLE/Contents/Info.plist"

ICON_ICNS="Resources/battery.icns"
if [ ! -f "$ICON_ICNS" ] && [ -d "Resources/AppIcon.iconset" ]; then
    echo "==> Generating battery.icns from Resources/AppIcon.iconset"
    ./make_icns.sh
fi

if [ -f "$ICON_ICNS" ]; then
    echo "==> Copying app icon"
    cp "$ICON_ICNS" "$APP_BUNDLE/Contents/Resources/battery.icns"
else
    echo "Warning: $ICON_ICNS not found — app will use the default icon."
fi

echo "==> Code signing app (identity: $SIGN_IDENTITY)"
codesign --force --deep --options runtime --timestamp \
    --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

echo "==> Verifying signature"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
spctl --assess --type execute --verbose "$APP_BUNDLE" || \
    echo "Note: spctl will report a rejection until the app is notarized (expected for ad-hoc/local signing)."

echo "==> Build complete: $APP_BUNDLE"

if [ "${1:-}" == "--dmg" ]; then
    ./make_dmg.sh
fi
