#!/bin/bash
# make_icns.sh — converts Resources/AppIcon.iconset into Resources/battery.icns
#
# This must run on macOS (it uses `iconutil`, which only ships with macOS).
# build.sh calls this automatically if battery.icns doesn't exist yet, so
# you normally don't need to run it by hand.

set -euo pipefail

ICONSET="Resources/AppIcon.iconset"
ICNS_OUT="Resources/battery.icns"

if [ ! -d "$ICONSET" ]; then
    echo "Error: $ICONSET not found."
    exit 1
fi

echo "==> Converting $ICONSET -> $ICNS_OUT"
iconutil -c icns "$ICONSET" -o "$ICNS_OUT"
echo "==> Done: $ICNS_OUT"
