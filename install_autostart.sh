#!/bin/bash
# install_autostart.sh — registers BatteryAlarm as a per-user LaunchAgent
# so it starts automatically at login.
#
# Usage:
#   ./install_autostart.sh            # install (assumes app is in /Applications)
#   ./install_autostart.sh uninstall  # remove

set -euo pipefail

LABEL="com.example.batteryalarm"
PLIST_SRC="com.example.batteryalarm.plist"
PLIST_DEST="$HOME/Library/LaunchAgents/${LABEL}.plist"
APP_PATH="/Applications/BatteryAlarm.app"

if [ "${1:-}" == "uninstall" ]; then
    echo "==> Unloading and removing LaunchAgent"
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
    rm -f "$PLIST_DEST"
    echo "==> Done. BatteryAlarm will no longer start at login."
    exit 0
fi

if [ ! -d "$APP_PATH" ]; then
    echo "Error: $APP_PATH not found."
    echo "Move BatteryAlarm.app into /Applications first, or edit APP_PATH in this script"
    echo "and in com.example.batteryalarm.plist to match its actual location."
    exit 1
fi

echo "==> Removing quarantine flag (so it doesn't get Gatekeeper-blocked at login)"
xattr -dr com.apple.quarantine "$APP_PATH" 2>/dev/null || true

echo "==> Installing LaunchAgent"
mkdir -p "$HOME/Library/LaunchAgents"
cp "$PLIST_SRC" "$PLIST_DEST"

echo "==> Loading LaunchAgent"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST_DEST"

echo "==> Done. BatteryAlarm will now start automatically at login,"
echo "    and it has just been launched now too."
echo ""
echo "To remove it later: ./install_autostart.sh uninstall"
