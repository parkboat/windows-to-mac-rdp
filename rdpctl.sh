#!/usr/bin/env bash
# User-friendly CLI wrapper for managing the macOS RDP server.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

CONF_FILE="$ROOT_DIR/config/local.conf"
EXAMPLE_CONF="$ROOT_DIR/config/rdp.conf.example"

ensure_local_conf() {
  if [ ! -f "$CONF_FILE" ]; then
    cp "$EXAMPLE_CONF" "$CONF_FILE"
    echo "[rdpctl] created $CONF_FILE from example"
  fi
}

set_kv() {
  local key="$1"
  local val="$2"
  ensure_local_conf
  if grep -q "^${key}=" "$CONF_FILE" 2>/dev/null; then
    sed -i '' "s|^${key}=.*|${key}=${val}|" "$CONF_FILE"
  elif grep -q "^# *${key}=" "$CONF_FILE" 2>/dev/null; then
    sed -i '' "s|^# *${key}=.*|${key}=${val}|" "$CONF_FILE"
  else
    printf '\n%s=%s\n' "$key" "$val" >> "$CONF_FILE"
  fi
}

usage() {
  cat <<'EOF'
Usage: ./rdpctl.sh <command> [args]

Commands:
  status                    Show service status, active codec/FPS, CPU/RAM, and connected clients
  start | stop | restart    Control background/LaunchAgent service
  run                       Run in foreground (Ctrl+C to stop)
  codec <rfx|h264|planar>   Switch video codec mode and restart
  fps <15..60>              Set max capture/stream FPS (15-60) and restart
  profile <lan|wan>         Switch network profile and restart
  multimon <auto|off|status> Enable/disable multi-monitor virtual displays or show status
  passwd                    Create or update NLA username/password (config/SAM)
  logs [N]                  Show last N lines of server logs (default: 50)
  help                      Show this help message
EOF
}

cmd_status() {
  ./scripts/service.sh status || true

  local active_conf="$CONF_FILE"
  if [ ! -f "$active_conf" ]; then
    active_conf="$EXAMPLE_CONF"
  fi

  local port="3389" profile="lan" codec_mode="rfx" fps="30" auth_mode="none" multimon="off"
  if [ -f "$active_conf" ]; then
    # shellcheck disable=SC1090
    source "$active_conf"
    port="${PORT:-3389}"
    profile="${PROFILE:-lan}"
    codec_mode="${CODEC_MODE:-rfx}"
    fps="${FPS:-30}"
    auth_mode="${AUTH_MODE:-none}"
    multimon="${MULTIMON:-off}"
  fi

  echo "Config: PROFILE=$profile CODEC_MODE=$codec_mode FPS=$fps AUTH_MODE=$auth_mode MULTIMON=$multimon PORT=$port"

  local pid
  pid="$(pgrep -x freerdp-shadow-cli | head -n 1 || true)"
  if [ -n "$pid" ]; then
    ps -o pid,pcpu,pmem,rss,time -p "$pid" | sed 's/^/  /'
    local conn_count
    conn_count="$((lsof -nP -iTCP:"$port" -sTCP:ESTABLISHED 2>/dev/null || true) | awk 'NR>1' | wc -l | tr -d ' ')"
    echo "Active RDP connections on port $port: $conn_count"
  fi
}

cmd_multimon() {
  local mm_mode="${1:-}"
  case "$mm_mode" in
    auto|off)
      set_kv "MULTIMON" "$mm_mode"
      echo "[rdpctl] MULTIMON=$mm_mode -> restarting service"
      ./scripts/service.sh restart
      ;;
    status)
      local active_conf="$CONF_FILE"
      if [ ! -f "$active_conf" ]; then
        active_conf="$EXAMPLE_CONF"
      fi
      local multimon="off" vdisplay_persist="1"
      if [ -f "$active_conf" ]; then
        # shellcheck disable=SC1090
        source "$active_conf"
        multimon="${MULTIMON:-off}"
        vdisplay_persist="${VDISPLAY_PERSIST:-1}"
      fi
      echo "MULTIMON=$multimon VDISPLAY_PERSIST=$vdisplay_persist"
      ;;
    *)
      echo "[rdpctl] ERROR: usage: ./rdpctl.sh multimon <auto|off|status>" >&2
      exit 1
      ;;
  esac
}

cmd="${1:-help}"
shift || true

case "$cmd" in
  status)
    cmd_status
    ;;
  start|stop|restart|run)
    ./scripts/service.sh "$cmd"
    ;;
  codec)
    mode="${1:-}"
    case "$mode" in
      rfx|h264|planar)
        set_kv "CODEC_MODE" "$mode"
        echo "[rdpctl] CODEC_MODE=$mode -> restarting service"
        ./scripts/service.sh restart
        ;;
      *)
        echo "[rdpctl] ERROR: usage: ./rdpctl.sh codec <rfx|h264|planar>" >&2
        exit 1
        ;;
    esac
    ;;
  fps)
    fps_val="${1:-}"
    if ! [[ "$fps_val" =~ ^[0-9]+$ ]] || [ "$fps_val" -lt 15 ] || [ "$fps_val" -gt 60 ]; then
      echo "[rdpctl] ERROR: usage: ./rdpctl.sh fps <15..60>" >&2
      exit 1
    fi
    set_kv "FPS" "$fps_val"
    echo "[rdpctl] FPS=$fps_val -> restarting service"
    ./scripts/service.sh restart
    ;;
  profile)
    prof="${1:-}"
    case "$prof" in
      lan|wan)
        set_kv "PROFILE" "$prof"
        echo "[rdpctl] PROFILE=$prof -> restarting service"
        ./scripts/service.sh restart
        ;;
      *)
        echo "[rdpctl] ERROR: usage: ./rdpctl.sh profile <lan|wan>" >&2
        exit 1
        ;;
    esac
    ;;
  multimon)
    cmd_multimon "${1:-}"
    ;;
  passwd)
    ./scripts/setup_nla.sh
    set_kv "AUTH_MODE" "nla"
    ;;
  logs)
    lines="${1:-50}"
    if ! [[ "$lines" =~ ^[0-9]+$ ]]; then
      echo "[rdpctl] ERROR: line count must be an integer" >&2
      exit 1
    fi
    if [ -f "$ROOT_DIR/logs/launchd.stderr.log" ] || [ -f "$ROOT_DIR/logs/launchd.stdout.log" ]; then
      echo "=== logs/launchd.stderr.log (last $lines) ==="
      tail -n "$lines" "$ROOT_DIR/logs/launchd.stderr.log" 2>/dev/null || true
      echo "=== logs/launchd.stdout.log (last $lines) ==="
      tail -n "$lines" "$ROOT_DIR/logs/launchd.stdout.log" 2>/dev/null || true
    elif [ -f "$ROOT_DIR/logs/rdp-shadow.log" ]; then
      echo "=== logs/rdp-shadow.log (last $lines) ==="
      tail -n "$lines" "$ROOT_DIR/logs/rdp-shadow.log"
    else
      echo "[rdpctl] no log files found under $ROOT_DIR/logs/"
    fi
    ;;
  help|-h|--help)
    usage
    ;;
  *)
    echo "[rdpctl] ERROR: unknown command '$cmd'" >&2
    usage >&2
    exit 1
    ;;
esac
