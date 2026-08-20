#!/bin/bash
# Install BatteryAlarm.command
#
# Double-click this file (or run it in Terminal) to install BatteryAlarm.
# It copies the app into /Applications, removes the Gatekeeper quarantine
# flag that gets attached when a file is downloaded from the internet,
# and launches it.
#
# Why this is needed: this app is signed ad-hoc (not with a paid Apple
# Developer ID), so macOS would otherwise show "Apple could not verify
# this app is free of malware" and refuse to open it with a normal
# double-click. This script does the one-time step to allow it.

set -e

# Resolve the folder this script is running from (the mounted DMG)
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="BatteryAlarm.app"
SRC="$DIR/$APP_NAME"
DEST="/Applications/$APP_NAME"

echo "Installing BatteryAlarm..."
echo ""

if [ ! -d "$SRC" ]; then
    echo "Error: could not find $APP_NAME next to this script."
    exit 1
fi

echo "==> Copying to /Applications"
rm -rf "$DEST"
cp -R "$SRC" "$DEST"

echo "==> Removing quarantine flag"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

echo "==> Launching BatteryAlarm"
open "$DEST"

echo ""
echo "Done! BatteryAlarm is installed and running — look for the battery"
echo "icon in your menu bar. You can close this window."
echo ""
read -n 1 -s -r -p "Press any key to close..."
