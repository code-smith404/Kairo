#!/usr/bin/env bash
# Generate Wayland protocol headers required by wlroots headers.
# Some distributions (Debian) do not ship them with libwlroots-dev.
set -euo pipefail
OUT="${1:-/tmp/kairo-protocols}"
mkdir -p "$OUT"
WP="${WAYLAND_PROTOCOLS_DIR:-/usr/share/wayland-protocols}"
WLRP="${WLR_PROTOCOLS_DIR:-/usr/share/wlr-protocols}"

gen() {
  local xml="$1" name="$2"
  if [ -f "$xml" ] && [ ! -f "$OUT/$name" ]; then
    wayland-scanner server-header "$xml" "$OUT/$name"
    echo "generated $name"
  fi
}

# Client-side headers and private code, used by kairo-bar and the smoke-test
# clients.
gen_client() {
  local xml="$1" base="$2"
  if [ -f "$xml" ]; then
    if [ ! -f "$OUT/$base-client-protocol.h" ]; then
      wayland-scanner client-header "$xml" "$OUT/$base-client-protocol.h"
      echo "generated $base-client-protocol.h"
    fi
    if [ ! -f "$OUT/$base-protocol.c" ]; then
      wayland-scanner private-code "$xml" "$OUT/$base-protocol.c"
      echo "generated $base-protocol.c"
    fi
  fi
}

gen "$WP/stable/xdg-shell/xdg-shell.xml" xdg-shell-protocol.h
gen "$WP/unstable/fullscreen-shell/fullscreen-shell-unstable-v1.xml" fullscreen-shell-unstable-v1-protocol.h
gen "$WP/unstable/pointer-constraints/pointer-constraints-unstable-v1.xml" pointer-constraints-unstable-v1-protocol.h
gen "$WP/unstable/tablet/tablet-unstable-v2.xml" tablet-unstable-v2-protocol.h
gen "$WP/unstable/idle-inhibit/idle-inhibit-unstable-v1.xml" idle-inhibit-unstable-v1-protocol.h
gen "$WP/unstable/relative-pointer/relative-pointer-unstable-v1.xml" relative-pointer-unstable-v1-protocol.h
gen "$WP/unstable/xdg-output/xdg-output-unstable-v1.xml" xdg-output-unstable-v1-protocol.h
gen "$WP/stable/presentation-time/presentation-time.xml" presentation-time-protocol.h
gen "$WP/stable/viewporter/viewporter.xml" viewporter-protocol.h
gen "$WLRP/unstable/wlr-layer-shell-unstable-v1.xml" wlr-layer-shell-unstable-v1-protocol.h
gen_client "$WP/stable/xdg-shell/xdg-shell.xml" xdg-shell
gen_client "$WLRP/unstable/wlr-layer-shell-unstable-v1.xml" wlr-layer-shell-unstable-v1
gen_client "$WLRP/unstable/wlr-screencopy-unstable-v1.xml" wlr-screencopy-unstable-v1
gen_client "$WP/staging/ext-session-lock/ext-session-lock-v1.xml" ext-session-lock-v1
echo "headers in $OUT"
