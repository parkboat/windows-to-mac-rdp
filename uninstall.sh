#!/usr/bin/env bash
# Uninstaller for the macOS RDP server (LaunchAgent, optional PF daemon, build artifacts).
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

PURGE=0
if [ "${1:-}" = "--purge" ]; then
  PURGE=1
fi

echo "[uninstall] stopping service and removing LaunchAgent..."
./scripts/uninstall_launchagent.sh || true
./scripts/service.sh stop || true

if [ -f "/Library/LaunchDaemons/com.windows-to-mac-rdp.pf.plist" ]; then
  if [ "$PURGE" -eq 1 ]; then
    sudo "$ROOT_DIR/scripts/uninstall_pf_daemon.sh" || true
  else
    read -rp "[uninstall] Remove PF firewall LaunchDaemon (requires sudo)? [Y/n]: " RM_PF
    case "$RM_PF" in
      n|N) echo "[uninstall] kept PF LaunchDaemon" ;;
      *)   sudo "$ROOT_DIR/scripts/uninstall_pf_daemon.sh" || true ;;
    esac
  fi
fi

if [ "$PURGE" -eq 1 ]; then
  rm -rf "$ROOT_DIR/build" "$ROOT_DIR/third_party/freerdp"
  rm -rf "$ROOT_DIR/config/local.conf" "$ROOT_DIR/config/SAM" "$ROOT_DIR/logs" "$ROOT_DIR/pid"
  echo "[uninstall] purged build, third_party/freerdp, config/local.conf, config/SAM, logs, pid."
else
  read -rp "[uninstall] Remove build/ and third_party/freerdp/? [y/N]: " RM_BUILD
  case "$RM_BUILD" in
    y|Y)
      rm -rf "$ROOT_DIR/build" "$ROOT_DIR/third_party/freerdp"
      echo "[uninstall] removed build/ and third_party/freerdp/"
      ;;
    *)
      echo "[uninstall] kept build/ and third_party/freerdp/"
      ;;
  esac
fi

echo "[uninstall] done."
