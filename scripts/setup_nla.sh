#!/usr/bin/env bash
# Interactive helper to generate config/SAM for NLA authentication using winpr-hash.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

BUILD_DIR="$ROOT_DIR/build/freerdp-custom"
SAM_OUT="$ROOT_DIR/config/SAM"

WINPR_HASH="$BUILD_DIR/winpr/tools/hash/winpr-hash"
if [ ! -x "$WINPR_HASH" ]; then
  WINPR_HASH="$(find "$BUILD_DIR" -type f -name 'winpr-hash' -perm -111 2>/dev/null | head -n 1 || true)"
fi

if [ -z "$WINPR_HASH" ] || [ ! -x "$WINPR_HASH" ]; then
  echo "[setup_nla] ERROR: winpr-hash not found under $BUILD_DIR" >&2
  echo "[setup_nla] Run ./scripts/build.sh first." >&2
  exit 1
fi

read -rp "NLA Username: " USERNAME
if [ -z "$USERNAME" ]; then
  echo "[setup_nla] ERROR: username cannot be empty" >&2
  exit 1
fi

read -rsp "NLA Password: " PASSWORD
echo
read -rsp "Confirm Password: " PASSWORD_CONFIRM
echo

if [ -z "$PASSWORD" ]; then
  echo "[setup_nla] ERROR: password cannot be empty" >&2
  exit 1
fi

if [ "$PASSWORD" != "$PASSWORD_CONFIRM" ]; then
  echo "[setup_nla] ERROR: passwords do not match" >&2
  exit 1
fi

mkdir -p "$(dirname "$SAM_OUT")"

MODE="overwrite"
if [ -f "$SAM_OUT" ]; then
  read -rp "$SAM_OUT already exists. Overwrite or append? [o/A]: " CHOICE
  case "$CHOICE" in
    o|O) MODE="overwrite" ;;
    *)   MODE="append" ;;
  esac
fi

HASH_LINE="$("$WINPR_HASH" -u "$USERNAME" -p "$PASSWORD" -f sam)"
unset PASSWORD PASSWORD_CONFIRM

if [ "$MODE" = "overwrite" ]; then
  printf '%s\n' "$HASH_LINE" > "$SAM_OUT"
else
  printf '%s\n' "$HASH_LINE" >> "$SAM_OUT"
fi

chmod 600 "$SAM_OUT"
echo "[setup_nla] updated $SAM_OUT (mode 600) for user '$USERNAME'"
echo "[setup_nla] Set AUTH_MODE=nla in config/local.conf to enable NLA."
