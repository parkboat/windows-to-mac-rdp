#!/usr/bin/env bash
# Manage the custom freerdp-shadow-cli service (run, start, stop, restart, status).
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

BIN="$ROOT_DIR/build/freerdp-custom/server/shadow/cli/freerdp-shadow-cli"
PID_FILE="$ROOT_DIR/pid/rdp-shadow.pid"
LOG_FILE="$ROOT_DIR/logs/rdp-shadow.log"

load_config() {
  local env_profile="${PROFILE:-}"
  local conf_file="$ROOT_DIR/config/local.conf"
  if [ ! -f "$conf_file" ]; then
    conf_file="$ROOT_DIR/config/rdp.conf.example"
  fi

  if [ ! -f "$conf_file" ]; then
    echo "[service] ERROR: configuration file not found: $conf_file" >&2
    exit 1
  fi

  # shellcheck disable=SC1090
  source "$conf_file"

  if [ -n "$env_profile" ]; then
    PROFILE="$env_profile"
  fi

  PORT="${PORT:-3389}"
  PROFILE="${PROFILE:-lan}"

  case "$PROFILE" in
    lan)
      FPS="${FPS:-30}"
      CODEC_MODE="${CODEC_MODE:-rfx}"
      CODEC_ARGS="${CODEC_ARGS:-h264:rate-control:cqp,h264:qp:14}"
      AVC444="${AVC444:-1}"
      ;;
    wan)
      FPS="${FPS:-30}"
      CODEC_MODE="${CODEC_MODE:-h264}"
      CODEC_ARGS="${CODEC_ARGS:-h264:rate-control:vbr,h264:bitrate:8000}"
      AVC444="${AVC444:-0}"
      ;;
    *)
      echo "[service] ERROR: invalid PROFILE='$PROFILE' (expected 'lan' or 'wan')" >&2
      exit 1
      ;;
  esac

  GFX_FRAMES_IN_FLIGHT="${GFX_FRAMES_IN_FLIGHT:-2}"
  case "$CODEC_MODE" in
    h264|rfx|planar) ;;
    *)
      echo "[service] ERROR: invalid CODEC_MODE='$CODEC_MODE' (expected 'h264', 'rfx', or 'planar')" >&2
      exit 1
      ;;
  esac
  SWAP_ALT_CMD="${SWAP_ALT_CMD:-1}"
  SWAP_CTRL_CMD="${SWAP_CTRL_CMD:-0}"
  KOREAN_RALT="${KOREAN_RALT:-1}"
  AUTH_MODE="${AUTH_MODE:-none}"
  SAM_FILE="${SAM_FILE:-config/SAM}"
  MULTIMON="${MULTIMON:-off}"
  case "$MULTIMON" in
    off|auto) ;;
    *)
      echo "[service] ERROR: invalid MULTIMON='$MULTIMON' (expected 'off' or 'auto')" >&2
      exit 1
      ;;
  esac
  VDISPLAY_PERSIST="${VDISPLAY_PERSIST:-1}"
  case "$VDISPLAY_PERSIST" in
    0|1) ;;
    *)
      echo "[service] ERROR: invalid VDISPLAY_PERSIST='$VDISPLAY_PERSIST' (expected '0' or '1')" >&2
      exit 1
      ;;
  esac

  export FREERDP_SHADOW_GFX_FRAMES_IN_FLIGHT="$GFX_FRAMES_IN_FLIGHT"
  export RDP_SWAP_ALT_CMD="$SWAP_ALT_CMD"
  export RDP_SWAP_CTRL_CMD="$SWAP_CTRL_CMD"
  export RDP_KOREAN_RALT="$KOREAN_RALT"
  export RDP_MULTIMON="$MULTIMON"
  export RDP_VDISPLAY_PERSIST="$VDISPLAY_PERSIST"
}

build_args() {
  SHADOW_ARGS=(
    "/port:$PORT"
    "/max-frame-rate:$FPS"
    "/log-filters:com.freerdp.server.shadow.mac:INFO"
  )

  case "$CODEC_MODE" in
    h264)
      SHADOW_ARGS+=("/codec:$CODEC_ARGS")
      if [ "$AVC444" = "0" ]; then
        SHADOW_ARGS+=("-gfx-avc444")
      fi
      ;;
    rfx)
      SHADOW_ARGS+=("-gfx-avc420" "-gfx-avc444")
      ;;
    planar)
      SHADOW_ARGS+=("-gfx-avc420" "-gfx-avc444" "-rfx" "-gfx-progressive" "+gfx-planar")
      ;;
  esac

  case "$AUTH_MODE" in
    nla)
      local sam_path="$SAM_FILE"
      if [[ "$sam_path" != /* ]]; then
        sam_path="$ROOT_DIR/$sam_path"
      fi
      if [ ! -f "$sam_path" ]; then
        echo "[service] ERROR: AUTH_MODE=nla requires SAM file at $sam_path (run ./scripts/setup_nla.sh)" >&2
        exit 1
      fi
      SHADOW_ARGS+=("/sam-file:$sam_path")
      ;;
    none)
      SHADOW_ARGS+=("-auth" "-sec-nla")
      ;;
    *)
      echo "[service] ERROR: invalid AUTH_MODE='$AUTH_MODE' (expected 'none' or 'nla')" >&2
      exit 1
      ;;
  esac
}

ensure_binary() {
  if [ ! -x "$BIN" ]; then
    echo "[service] ERROR: binary not found or not executable: $BIN" >&2
    echo "[service] Run ./scripts/build.sh first." >&2
    exit 1
  fi
}

is_running() {
  if [ -f "$PID_FILE" ]; then
    local pid
    pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      return 0
    fi
  fi
  return 1
}

LAUNCHD_LABEL="com.windows-to-mac-rdp.shadow"
MAX_LOG_BYTES=10485760

is_launchagent_loaded() {
  launchctl print "gui/$(id -u)/$LAUNCHD_LABEL" >/dev/null 2>&1
}

rotate_logs() {
  local f size
  for f in "$ROOT_DIR/logs/launchd.stdout.log" "$ROOT_DIR/logs/launchd.stderr.log" "$LOG_FILE"; do
    if [ -f "$f" ]; then
      size="$(wc -c < "$f" 2>/dev/null || echo 0)"
      if [ "${size:-0}" -ge "$MAX_LOG_BYTES" ]; then
        cp -f "$f" "${f}.1"
        : > "$f"
      fi
    fi
  done
}

cleanup_clip_tmp() {
  rm -rf "/tmp/rdp-clip-$(id -u)" 2>/dev/null || true
}

cmd_run() {
  load_config
  ensure_binary
  build_args
  mkdir -p "$ROOT_DIR/logs" "$ROOT_DIR/pid"
  rotate_logs
  cleanup_clip_tmp
  exec "$BIN" "${SHADOW_ARGS[@]}"
}

cmd_start() {
  if is_running; then
    echo "[service] already running (pid $(cat "$PID_FILE"))"
    return 0
  fi

  load_config
  ensure_binary
  build_args
  mkdir -p "$ROOT_DIR/logs" "$ROOT_DIR/pid"
  rotate_logs
  cleanup_clip_tmp

  nohup "$BIN" "${SHADOW_ARGS[@]}" >> "$LOG_FILE" 2>&1 &
  local pid=$!
  echo "$pid" > "$PID_FILE"
  sleep 1

  if kill -0 "$pid" 2>/dev/null; then
    echo "[service] started (pid $pid, port $PORT, auth $AUTH_MODE)"
  else
    rm -f "$PID_FILE"
    echo "[service] ERROR: process exited immediately; check $LOG_FILE" >&2
    exit 1
  fi
}

cmd_stop() {
  if is_launchagent_loaded; then
    echo "[service] managed by LaunchAgent ($LAUNCHD_LABEL); run ./scripts/uninstall_launchagent.sh to stop"
    return 0
  fi

  if ! is_running; then
    rm -f "$PID_FILE"
    echo "[service] not running"
    return 0
  fi

  local pid
  pid="$(cat "$PID_FILE")"
  echo "[service] stopping pid $pid"
  kill "$pid"

  local i=0
  while kill -0 "$pid" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -ge 10 ]; then
      echo "[service] forcing kill on pid $pid"
      kill -9 "$pid" 2>/dev/null || true
      break
    fi
    sleep 1
  done

  rm -f "$PID_FILE"
  echo "[service] stopped"
}

cmd_restart() {
  if is_launchagent_loaded; then
    load_config
    ensure_binary
    mkdir -p "$ROOT_DIR/logs" "$ROOT_DIR/pid"
    rotate_logs
    cleanup_clip_tmp
    echo "[service] restarting LaunchAgent $LAUNCHD_LABEL"
    caffeinate -u -t 2 >/dev/null 2>&1 || true
    launchctl kickstart -k "gui/$(id -u)/$LAUNCHD_LABEL"
    sleep 2
    if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
      echo "[service] LaunchAgent restarted and listening on port $PORT"
      return 0
    else
      echo "[service] ERROR: LaunchAgent not listening on port $PORT; check $ROOT_DIR/logs/launchd.stderr.log" >&2
      return 1
    fi
  fi

  cmd_stop
  cmd_start
}

cmd_status() {
  load_config
  if is_launchagent_loaded; then
    if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
      echo "[service] running via LaunchAgent ($LAUNCHD_LABEL) on port $PORT"
      return 0
    else
      echo "[service] LaunchAgent loaded ($LAUNCHD_LABEL) but not listening on port $PORT"
      return 1
    fi
  fi

  if is_running; then
    echo "[service] running (pid $(cat "$PID_FILE"))"
    return 0
  else
    echo "[service] stopped"
    return 1
  fi
}

usage() {
  echo "Usage: $0 {run|start|stop|restart|status}" >&2
  exit 1
}

ACTION="${1:-}"
case "$ACTION" in
  run)     cmd_run ;;
  start)   cmd_start ;;
  stop)    cmd_stop ;;
  restart) cmd_restart ;;
  status)  cmd_status ;;
  *)       usage ;;
esac
