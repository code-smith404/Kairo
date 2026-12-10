#!/usr/bin/env bash
# Serve the Kairo settings UI from the source tree (development only).
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep Zig's multi-hundred-megabyte cache out of the project tree.
export ZIG_LOCAL_CACHE_DIR="${ZIG_LOCAL_CACHE_DIR:-/tmp/kairo-zig-cache}"
export ZIG_GLOBAL_CACHE_DIR="${ZIG_GLOBAL_CACHE_DIR:-$HOME/.cache/zig}"
BUILD_PREFIX="${KAIRO_BUILD_PREFIX:-/tmp/kairo-build}"

zig build --prefix "$BUILD_PREFIX"

export KAIRO_DATA_DIR="$PWD/data"
export KAIRO_UI_DIR="$PWD/data/ui"
if [ -n "${FREECODE_PREVIEW_HOST:-}" ]; then
  export KAIRO_ALLOWED_HOSTS="$FREECODE_PREVIEW_HOST"
fi

exec "$BUILD_PREFIX/bin/kairo" settings --port "${PORT:-3000}"
