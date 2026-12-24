#!/usr/bin/env bash
# Install and bootstrap the system LaunchDaemon that persists PF rate-limiting across reboots.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "[install_pf_daemon] ERROR: run with sudo: sudo $0" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEMPLATE="$ROOT_DIR/ops/com.windows-to-mac-rdp.pf.plist.template"
PLIST_DST="/Library/LaunchDaemons/com.windows-to-mac-rdp.pf.plist"

if [ ! -f "$TEMPLATE" ]; then
  echo "[install_pf_daemon] ERROR: template not found: $TEMPLATE" >&2
  exit 1
fi

mkdir -p "$ROOT_DIR/logs"

sed "s|__ROOT_DIR__|$ROOT_DIR|g" "$TEMPLATE" > "$PLIST_DST"
chown root:wheel "$PLIST_DST"
chmod 644 "$PLIST_DST"
plutil -lint "$PLIST_DST"

launchctl bootout system "$PLIST_DST" 2>/dev/null || true
launchctl bootstrap system "$PLIST_DST"

sleep 1
echo "[install_pf_daemon] installed and loaded: $PLIST_DST"
/sbin/pfctl -a com.apple/rdp_ratelimit -sr
