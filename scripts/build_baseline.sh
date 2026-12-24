#!/usr/bin/env bash
# Configure and build baseline freerdp-shadow-cli on Mac mini, apply ad-hoc codesign,
# and generate a self-signed TLS certificate if absent.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

if [ ! -d "third_party/freerdp" ]; then
  echo "[build_baseline] ERROR: third_party/freerdp not found. Run ./scripts/setup_mac.sh first."
  exit 1
fi

OPENSSL_ROOT_DIR="$(brew --prefix openssl@3)"
export PKG_CONFIG_PATH="$OPENSSL_ROOT_DIR/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

BUILD_DIR="$ROOT_DIR/build/freerdp-baseline"
NCPU="$(sysctl -n hw.ncpu)"

cmake -S third_party/freerdp -B "$BUILD_DIR" \
  -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DOPENSSL_ROOT_DIR="$OPENSSL_ROOT_DIR" \
  -DWITH_CLIENT=OFF \
  -DWITH_SERVER=ON \
  -DWITH_SHADOW=ON \
  -DWITH_SHADOW_MAC=ON \
  -DWITH_SHADOW_X11=OFF \
  -DWITH_PLATFORM_SERVER=OFF \
  -DWITH_PROXY=OFF \
  -DCHANNEL_URBDRC=OFF \
  -DWITH_X11=OFF \
  -DWITH_WAYLAND=OFF \
  -DWITH_CUPS=OFF \
  -DWITH_PCSC=OFF \
  -DWITH_KRB5=OFF \
  -DWITH_AAD=OFF \
  -DWITH_FFMPEG=OFF \
  -DWITH_SWSCALE=OFF \
  -DWITH_LIBSYSTEMD=OFF \
  -DWITH_MANPAGES=OFF \
  -DWITH_SAMPLE=OFF \
  -DBUILD_TESTING=OFF

cmake --build "$BUILD_DIR" --target freerdp-shadow-cli -j "$NCPU"

BIN="$(find "$BUILD_DIR" -type f -name 'freerdp-shadow-cli' | head -n 1 || true)"
if [ -z "$BIN" ] || [ ! -f "$BIN" ]; then
  echo "[build_baseline] ERROR: freerdp-shadow-cli binary not found in $BUILD_DIR"
  exit 1
fi

codesign --force --sign - --identifier com.windows-to-mac-rdp.shadow "$BIN"

mkdir -p certs
if [ ! -f "certs/server.crt" ] || [ ! -f "certs/server.key" ]; then
  echo "[build_baseline] generating self-signed TLS certificate in certs/"
  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout certs/server.key \
    -out certs/server.crt \
    -days 3650 \
    -subj "/CN=mac-mini-rdp"
  chmod 600 certs/server.key
fi

echo "[build_baseline] built binary: $BIN"
"$BIN" /version
