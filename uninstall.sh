#!/bin/bash
set -euo pipefail

PLIST="$HOME/Library/LaunchAgents/com.rayan.cambar.plist"
launchctl bootout "gui/$(id -u)/com.rayan.cambar" 2>/dev/null || true
rm -f "$PLIST"

if pkill -x CamBar 2>/dev/null; then
    while pgrep -x CamBar >/dev/null; do sleep 0.1; done
fi

rm -rf "/Applications/CamBar.app" "$HOME/Applications/CamBar.app"
defaults delete com.rayan.cambar 2>/dev/null || true

echo "CamBar has been uninstalled (including Launch at Login)."
echo "Your saved Polaroid cards were kept in ~/Pictures/CamBar."
echo "To remove saved cards too, run: rm -rf ~/Pictures/CamBar"
