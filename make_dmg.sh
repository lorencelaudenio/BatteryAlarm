#!/bin/bash
# make_dmg.sh — packages build/BatteryAlarm.app into a signed .dmg installer
# with a classic Finder "drag app onto Applications" window layout.
#
# Usually invoked via `./build.sh --dmg`, but can be run standalone
# after ./build.sh as long as build/BatteryAlarm.app already exists.
#
# Must run on macOS (uses hdiutil, osascript/Finder, codesign).

set -euo pipefail

APP_NAME="BatteryAlarm"
BUILD_DIR="build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DMG_TMP="$BUILD_DIR/${APP_NAME}-rw.dmg"
DMG_NAME="$BUILD_DIR/${APP_NAME}.dmg"
VOL_NAME="$APP_NAME"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

if [ ! -d "$APP_BUNDLE" ]; then
    echo "Error: $APP_BUNDLE not found. Run ./build.sh first."
    exit 1
fi

echo "==> Preparing DMG staging folder"
STAGING_DIR=$(mktemp -d)
cp -R "$APP_BUNDLE" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

if [ -f "Install BatteryAlarm.command" ]; then
    cp "Install BatteryAlarm.command" "$STAGING_DIR/"
    chmod +x "$STAGING_DIR/Install BatteryAlarm.command"
fi

rm -f "$DMG_TMP" "$DMG_NAME"

echo "==> Creating writable staging DMG"
# Size generously; UDZO compression at the end trims it back down.
hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGING_DIR" \
    -fs HFS+ -format UDRW -size 100m "$DMG_TMP"

rm -rf "$STAGING_DIR"

echo "==> Mounting and arranging Finder window"
MOUNT_DIR="/Volumes/$VOL_NAME"
# Clean up a stale mount from a previous failed run, if any.
if [ -d "$MOUNT_DIR" ]; then
    hdiutil detach "$MOUNT_DIR" -quiet -force 2>/dev/null || true
fi
hdiutil attach "$DMG_TMP" -mountpoint "$MOUNT_DIR" -nobrowse -noautoopen

osascript <<OSA
tell application "Finder"
    tell disk "$VOL_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 720, 460}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 96
        set position of item "$APP_NAME.app" of container window to {130, 160}
        set position of item "Applications" of container window to {390, 160}
        if exists item "Install $APP_NAME.command" of container window then
            set position of item "Install $APP_NAME.command" of container window to {260, 300}
        end if
        close
        open
        update without registering applications
        delay 2
    end tell
end tell
OSA

chmod -Rf go-w "$MOUNT_DIR" 2>/dev/null || true
sync
sync

echo "==> Unmounting"
hdiutil detach "$MOUNT_DIR" -quiet

echo "==> Compressing final DMG"
hdiutil convert "$DMG_TMP" -format UDZO -o "$DMG_NAME"
rm -f "$DMG_TMP"

echo "==> Code signing DMG (identity: $SIGN_IDENTITY)"
codesign --force --sign "$SIGN_IDENTITY" "$DMG_NAME"

echo "==> DMG created at $DMG_NAME"
echo ""
echo "To notarize for distribution on Macs other than the one that built it:"
echo "  xcrun notarytool submit \"$DMG_NAME\" --keychain-profile \"YOUR_PROFILE\" --wait"
echo "  xcrun stapler staple \"$DMG_NAME\""
