#!/usr/bin/env bash
# Install and bootstrap the macOS LaunchAgent for com.windows-to-mac-rdp.shadow.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEMPLATE="$ROOT_DIR/ops/com.windows-to-mac-rdp.shadow.plist.template"
PLIST_DIR="$HOME/Library/LaunchAgents"
PLIST_DST="$PLIST_DIR/com.windows-to-mac-rdp.shadow.plist"
GUI_DOMAIN="gui/$(id -u)"

if [ ! -f "$TEMPLATE" ]; then
  echo "[install_launchagent] ERROR: template not found: $TEMPLATE" >&2
  exit 1
fi

mkdir -p "$PLIST_DIR" "$ROOT_DIR/logs" "$ROOT_DIR/pid"

sed "s|__ROOT_DIR__|$ROOT_DIR|g" "$TEMPLATE" > "$PLIST_DST"
plutil -lint "$PLIST_DST"

launchctl bootout "$GUI_DOMAIN" "$PLIST_DST" 2>/dev/null || true
launchctl bootstrap "$GUI_DOMAIN" "$PLIST_DST"
launchctl enable "$GUI_DOMAIN/com.windows-to-mac-rdp.shadow" 2>/dev/null || true

echo "[install_launchagent] installed and bootstrapped: $PLIST_DST"
launchctl print "$GUI_DOMAIN/com.windows-to-mac-rdp.shadow" 2>/dev/null | head -n 25 || true
echo "[install_launchagent] NOTE: Allow build/freerdp-custom/server/shadow/cli/freerdp-shadow-cli in System Settings > Privacy & Security > Screen Recording & Accessibility if prompted."
