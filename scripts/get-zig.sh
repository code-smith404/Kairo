#!/usr/bin/env bash
# Fetch the Zig toolchain Kairo is built and tested with, into a private
# directory, without touching the system.
#
#   ./scripts/get-zig.sh              install pinned Zig, print its path
#   ./scripts/get-zig.sh --check      exit 0 if a usable zig is already present
#
# Arch's `zig` package tracks the newest release, which may be newer than the
# 0.14 series this project compiles against. This keeps the build reproducible.
set -euo pipefail

VERSION="${KAIRO_ZIG_VERSION:-0.14.1}"
DEST="${KAIRO_ZIG_DIR:-$HOME/.local/share/kairo/toolchain}"
BASE="https://ziglang.org/download/${VERSION}"

case "$(uname -m)" in
  x86_64)  TARGET="x86_64-linux" ;;
  aarch64) TARGET="aarch64-linux" ;;
  armv7l)  TARGET="arm-linux" ;;
  *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

TARBALL="zig-${TARGET}-${VERSION}.tar.xz"
ZIG_BIN="$DEST/zig-${TARGET}-${VERSION}/zig"

usable() {
  [ -x "$1" ] && "$1" version 2>/dev/null | grep -q "^0\.14\."
}

if [ "${1:-}" = "--check" ]; then
  if command -v zig >/dev/null && usable "$(command -v zig)"; then
    echo "usable zig: $(command -v zig) ($(zig version))"
    exit 0
  fi
  usable "$ZIG_BIN" && exit 0
  exit 1
fi

if usable "$ZIG_BIN"; then
  echo "$ZIG_BIN"
  exit 0
fi

# Prefer an existing compatible installation over downloading again.
if command -v zig >/dev/null && usable "$(command -v zig)"; then
  echo "already available: $(command -v zig) ($(zig version))" >&2
  command -v zig
  exit 0
fi

echo "Downloading Zig ${VERSION} for ${TARGET}" >&2
mkdir -p "$DEST"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

curl -fsSL "$BASE/$TARBALL" -o "$TMP/$TARBALL"
curl -fsSL "$BASE/$TARBALL.minisig" -o "$TMP/$TARBALL.minisig" || true

if [ -f "$TMP/$TARBALL.minisig" ] && command -v minisign >/dev/null; then
  minisign -Vm "$TMP/$TARBALL" -x "$TMP/$TARBALL.minisig" \
    -P RWSGOq2NVecA2UPNdBUZykf1CCb147p77onTBHqDMUcBPbjhPmAcAK6dq >/dev/null 2>&1 \
    && echo "signature verified" >&2 \
    || { echo "signature check failed; refusing to install" >&2; exit 1; }
else
  echo "note: install 'minisign' to verify the download signature" >&2
fi

tar -C "$TMP" -xf "$TMP/$TARBALL"
mkdir -p "$DEST"
rm -rf "${ZIG_BIN%/zig}"
mv "$TMP/zig-${TARGET}-${VERSION}" "$DEST/"

usable "$ZIG_BIN" || { echo "downloaded zig is not usable" >&2; exit 1; }
echo "$ZIG_BIN"
