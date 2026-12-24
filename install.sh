#!/usr/bin/env bash
# One-shot installer for the macOS RDP server (dependencies, build, NLA, LaunchAgent, optional PF).
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "[install] ERROR: this installer must be run on macOS." >&2
  exit 1
fi

if ! command -v brew >/dev/null 2>&1; then
  echo "[install] ERROR: Homebrew is required. Install from https://brew.sh first." >&2
  exit 1
fi

echo "[install] Step 1/5: installing dependencies and cloning FreeRDP..."
./scripts/setup_mac.sh

echo "[install] Step 2/5: patching and building freerdp-shadow-cli..."
./scripts/build.sh

echo "[install] Step 3/5: initializing config/local.conf..."
LOCAL_CONF="$ROOT_DIR/config/local.conf"
if [ ! -f "$LOCAL_CONF" ]; then
  cp "$ROOT_DIR/config/rdp.conf.example" "$LOCAL_CONF"
  sed -i '' -e 's|^AUTH_MODE=.*|AUTH_MODE=nla|' -e 's|^MULTIMON=.*|MULTIMON=auto|' "$LOCAL_CONF"
  echo "[install] created $LOCAL_CONF (AUTH_MODE=nla, CODEC_MODE=rfx, FPS=30, MULTIMON=auto)"
else
  echo "[install] keeping existing $LOCAL_CONF"
fi

echo "[install] Step 4/5: configuring NLA (ID/PW) authentication..."
SAM_FILE="$ROOT_DIR/config/SAM"
if [ ! -f "$SAM_FILE" ]; then
  ./scripts/setup_nla.sh
else
  read -rp "[install] config/SAM already exists. Update NLA credentials? [y/N]: " UPDATE_NLA
  case "$UPDATE_NLA" in
    y|Y) ./scripts/setup_nla.sh ;;
    *)   echo "[install] keeping existing $SAM_FILE" ;;
  esac
fi

echo "[install] Step 5/5: configuring background LaunchAgent and optional PF firewall..."
read -rp "[install] Install always-on LaunchAgent (auto-start at login)? [Y/n]: " INSTALL_LA
case "$INSTALL_LA" in
  n|N) echo "[install] skipped LaunchAgent. You can run ./rdpctl.sh run manually." ;;
  *)   ./scripts/install_launchagent.sh ;;
esac

read -rp "[install] Install PF brute-force rate-limit LaunchDaemon (requires sudo)? [y/N]: " INSTALL_PF
case "$INSTALL_PF" in
  y|Y) sudo "$ROOT_DIR/scripts/install_pf_daemon.sh" ;;
  *)   echo "[install] skipped PF LaunchDaemon. (Optional later: sudo ./scripts/install_pf_daemon.sh)" ;;
esac

LOCAL_IP="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || hostname)"
PORT_VAL="$(grep '^PORT=' "$LOCAL_CONF" | tail -n 1 | cut -d= -f2 || echo 3389)"
BIN_PATH="$ROOT_DIR/build/freerdp-custom/server/shadow/cli/freerdp-shadow-cli"

echo
echo "=== Installation Complete ==="
echo "Connect from Windows mstsc to: ${LOCAL_IP}:${PORT_VAL:-3389}"
echo "IMPORTANT: Grant Screen Recording & Accessibility permissions in System Settings > Privacy & Security to:"
echo "  $BIN_PATH"
echo "Check status anytime with: ./rdpctl.sh status"
