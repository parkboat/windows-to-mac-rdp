#!/usr/bin/env bash
# Reset third_party/freerdp, apply patches in sorted order, incrementally build
# freerdp-shadow-cli with Ninja, and apply ad-hoc codesign.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export OPENSSL_ROOT_DIR="$(brew --prefix openssl@3)"
export PKG_CONFIG_PATH="$OPENSSL_ROOT_DIR/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

FREERDP_DIR="$ROOT_DIR/third_party/freerdp"
BUILD_DIR="$ROOT_DIR/build/freerdp-custom"
PATCH_DIR="$ROOT_DIR/patches"

if [ ! -d "$FREERDP_DIR/.git" ]; then
  echo "[build] ERROR: third_party/freerdp not found. Run ./scripts/setup_mac.sh first." >&2
  exit 1
fi

echo "[build] resetting third_party/freerdp working tree"
git -C "$FREERDP_DIR" checkout -- .
git -C "$FREERDP_DIR" clean -fd server/shadow/Mac/
if [ -d "$ROOT_DIR/src/multimon" ]; then
  cp "$ROOT_DIR/include/rdp_multimon.h" "$FREERDP_DIR/server/shadow/Mac/rdp_multimon.h"
  cp "$ROOT_DIR/src/multimon/"*.h "$ROOT_DIR/src/multimon/"*.c "$ROOT_DIR/src/multimon/"*.m "$FREERDP_DIR/server/shadow/Mac/"
fi

if [ -d "$PATCH_DIR" ]; then
  shopt -s nullglob
  PATCHES=("$PATCH_DIR"/*.patch)
  shopt -u nullglob

  if [ "${#PATCHES[@]}" -gt 0 ]; then
    IFS=$'\n' SORTED_PATCHES=($(printf '%s\n' "${PATCHES[@]}" | LC_ALL=C sort))
    unset IFS
    for patch in "${SORTED_PATCHES[@]}"; do
      echo "[build] applying patch: $(basename "$patch")"
      git -C "$FREERDP_DIR" apply "$patch"
    done
  else
    echo "[build] no patches found in $PATCH_DIR"
  fi
fi

NCPU="$(sysctl -n hw.ncpu)"

echo "[build] configuring CMake in $BUILD_DIR"
cmake -S "$FREERDP_DIR" -B "$BUILD_DIR" \
  -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DOPENSSL_ROOT_DIR="$OPENSSL_ROOT_DIR" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DWITH_SIMD=ON \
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
  -DWITH_VERBOSE_WINPR_ASSERT=OFF \
  -DBUILD_TESTING=OFF

echo "[build] building freerdp-shadow-cli and winpr-hash (-j $NCPU)"
cmake --build "$BUILD_DIR" --target freerdp-shadow-cli winpr-hash -j "$NCPU"

BIN="$BUILD_DIR/server/shadow/cli/freerdp-shadow-cli"
if [ ! -f "$BIN" ]; then
  BIN="$(find "$BUILD_DIR" -type f -name 'freerdp-shadow-cli' | head -n 1 || true)"
fi

if [ -z "$BIN" ] || [ ! -f "$BIN" ]; then
  echo "[build] ERROR: freerdp-shadow-cli binary not found in $BUILD_DIR" >&2
  exit 1
fi

echo "[build] signing $BIN"
codesign --force --sign - --identifier com.windows-to-mac-rdp.shadow "$BIN"

APP_DIR="$ROOT_DIR/build/RDPShadow.app"
APP_CONTENTS="$APP_DIR/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_LIB="$APP_CONTENTS/lib"

echo "[build] packaging $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_MACOS" "$APP_LIB"

cat > "$APP_CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>RDPShadow</string>
  <key>CFBundleDisplayName</key>
  <string>RDPShadow</string>
  <key>CFBundleIdentifier</key>
  <string>com.windows-to-mac-rdp.shadow</string>
  <key>CFBundleVersion</key>
  <string>1.0</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleExecutable</key>
  <string>freerdp-shadow-cli</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST

cp -f "$BIN" "$APP_MACOS/freerdp-shadow-cli"
chmod 755 "$APP_MACOS/freerdp-shadow-cli"

while IFS= read -r -d '' dylib; do
  cp -a "$dylib" "$APP_LIB/"
done < <(find "$BUILD_DIR" -maxdepth 4 -name '*.dylib' -print0)

codesign --force --deep --sign - --identifier com.windows-to-mac-rdp.shadow "$APP_DIR"
echo "[build] done: $APP_DIR"

echo "[build] done: $BIN"
