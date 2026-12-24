#!/usr/bin/env bash
# Unload and remove the PF rate-limit LaunchDaemon and flush its anchor rules.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "[uninstall_pf_daemon] ERROR: run with sudo: sudo $0" >&2
  exit 1
fi

PLIST_DST="/Library/LaunchDaemons/com.windows-to-mac-rdp.pf.plist"

launchctl bootout system "$PLIST_DST" 2>/dev/null || true
rm -f "$PLIST_DST"
/sbin/pfctl -a com.apple/rdp_ratelimit -F all 2>/dev/null || true

echo "[uninstall_pf_daemon] removed: $PLIST_DST"
