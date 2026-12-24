#!/usr/bin/env bash
# Install build dependencies on Mac mini and clone FreeRDP 3.x baseline source.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

# The patches are made for this FreeRDP commit. Change it together with patches/.
FREERDP_URL="https://github.com/FreeRDP/FreeRDP.git"
FREERDP_COMMIT="8f9b706b36396b012128da5f82bdd4ef53b8a658"
FREERDP_DIR="third_party/freerdp"

PACKAGES=(cmake ninja pkg-config openssl@3 cjson)

for pkg in "${PACKAGES[@]}"; do
  if brew list "$pkg" >/dev/null 2>&1; then
    echo "[setup_mac] already installed: $pkg"
  else
    echo "[setup_mac] installing: $pkg"
    brew install "$pkg"
  fi
done

mkdir -p third_party certs logs pid

if [ ! -d "$FREERDP_DIR/.git" ]; then
  echo "[setup_mac] fetching FreeRDP ${FREERDP_COMMIT:0:7} into $FREERDP_DIR"
  # Fetch into a temporary folder first: an interrupted download must not look installed.
  FREERDP_TMP="$(mktemp -d "third_party/.freerdp.XXXXXX")"
  trap 'rm -rf "$FREERDP_TMP"' EXIT
  git -C "$FREERDP_TMP" init -q
  git -C "$FREERDP_TMP" remote add origin "$FREERDP_URL"
  git -C "$FREERDP_TMP" fetch -q --depth 1 origin "$FREERDP_COMMIT"
  git -C "$FREERDP_TMP" -c advice.detachedHead=false checkout -q FETCH_HEAD
  if [ -e "$FREERDP_DIR" ]; then
    echo "[setup_mac] ERROR: $FREERDP_DIR exists but is not a git checkout. Move it away first." >&2
    exit 1
  fi
  mv "$FREERDP_TMP" "$FREERDP_DIR"
  trap - EXIT
else
  FREERDP_HEAD="$(git -C "$FREERDP_DIR" rev-parse HEAD)"
  if [ "$FREERDP_HEAD" = "$FREERDP_COMMIT" ]; then
    echo "[setup_mac] $FREERDP_DIR already exists (${FREERDP_COMMIT:0:7})"
  else
    echo "[setup_mac] WARNING: $FREERDP_DIR is at ${FREERDP_HEAD:0:7}, the patches are made for ${FREERDP_COMMIT:0:7}" >&2
  fi
fi

echo "=== Mac mini Environment ==="
sw_vers
echo "CPU: $(sysctl -n machdep.cpu.brand_string)"
echo "Display: $(screenresolution get 2>&1 | tail -n 1 || true)"
echo "cmake: $(cmake --version | head -n 1)"
echo "ninja: $(ninja --version)"
echo "pkg-config: $(pkg-config --version)"
echo "openssl: $(openssl version)"
