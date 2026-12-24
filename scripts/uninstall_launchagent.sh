#!/usr/bin/env bash
# Unload and remove the macOS LaunchAgent for com.windows-to-mac-rdp.shadow.
set -euo pipefail

PLIST_DST="$HOME/Library/LaunchAgents/com.windows-to-mac-rdp.shadow.plist"
GUI_DOMAIN="gui/$(id -u)"

launchctl bootout "$GUI_DOMAIN" "$PLIST_DST" 2>/dev/null || true
rm -f "$PLIST_DST"

echo "[uninstall_launchagent] removed: $PLIST_DST"
