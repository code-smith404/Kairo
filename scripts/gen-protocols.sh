#!/usr/bin/env bash
# Generate the Wayland protocol headers and sources Kairo needs.
#
# Two kinds are produced:
#   - server headers, because wlroots' own headers include them and some
#     distributions (Debian) ship libwlroots-dev without them;
#   - client headers plus private code, for kairo-bar, the screenshot support
#     and the smoke-test clients.
#
# wlr-protocols (wlr-layer-shell, wlr-screencopy) is not packaged on Debian or
# Ubuntu, so those XML files are fetched from upstream and cached outside the
# project. Pin KAIRO_WLR_PROTOCOLS_REF to reproduce an old build.
#
#   ./scripts/gen-protocols.sh [OUT_DIR]
set -euo pipefail
OUT="${1:-/tmp/kairo-protocols}"
mkdir -p "$OUT"
WP="${WAYLAND_PROTOCOLS_DIR:-/usr/share/wayland-protocols}"
WLRP="${WLR_PROTOCOLS_DIR:-/usr/share/wlr-protocols}"
CACHE="${KAIRO_PROTOCOL_CACHE:-$HOME/.cache/kairo/wlr-protocols}"
REF="${KAIRO_WLR_PROTOCOLS_REF:-master}"
MISSING=()

# Resolve a wlr XML: system package first, then cache, then upstream.
wlr_xml() {
  local name="$1"
  if [ -f "$WLRP/unstable/$name" ]; then
    printf '%s' "$WLRP/unstable/$name"
    return 0
  fi
  mkdir -p "$CACHE"
  if [ ! -f "$CACHE/$name" ]; then
    local url="https://gitlab.freedesktop.org/wlroots/wlr-protocols/-/raw/$REF/unstable/$name"
    if curl -fsSL --max-time 30 "$url" -o "$CACHE/$name.part" 2>/dev/null; then
      mv "$CACHE/$name.part" "$CACHE/$name"
    else
      rm -f "$CACHE/$name.part"
      return 1
    fi
  fi
  printf '%s' "$CACHE/$name"
}

gen() {
  local xml="$1" name="$2"
  if [ -f "$xml" ] && [ ! -f "$OUT/$name" ]; then
    wayland-scanner server-header "$xml" "$OUT/$name"
    echo "generated $name"
  fi
}

gen_client() {
  local xml="$1" base="$2"
  [ -f "$xml" ] || return 0
  if [ ! -f "$OUT/$base-client-protocol.h" ]; then
    wayland-scanner client-header "$xml" "$OUT/$base-client-protocol.h"
    echo "generated $base-client-protocol.h"
  fi
  if [ ! -f "$OUT/$base-protocol.c" ]; then
    wayland-scanner private-code "$xml" "$OUT/$base-protocol.c"
    echo "generated $base-protocol.c"
  fi
}

# wayland-protocols files.
for pair in \
  "stable/xdg-shell/xdg-shell.xml xdg-shell" \
  "unstable/fullscreen-shell/fullscreen-shell-unstable-v1.xml fullscreen-shell-unstable-v1" \
  "unstable/pointer-constraints/pointer-constraints-unstable-v1.xml pointer-constraints-unstable-v1" \
  "unstable/tablet/tablet-unstable-v2.xml tablet-unstable-v2" \
  "unstable/idle-inhibit/idle-inhibit-unstable-v1.xml idle-inhibit-unstable-v1" \
  "unstable/relative-pointer/relative-pointer-unstable-v1.xml relative-pointer-unstable-v1" \
  "unstable/xdg-output/xdg-output-unstable-v1.xml xdg-output-unstable-v1" \
  "stable/presentation-time/presentation-time.xml presentation-time" \
  "stable/viewporter/viewporter.xml viewporter" \
  "staging/ext-session-lock/ext-session-lock-v1.xml ext-session-lock-v1"
do
  set -- $pair
  gen "$WP/$1" "$2-protocol.h"
  gen_client "$WP/$1" "$2"
done

# wlr-protocols: needed by the compositor (layer-shell), the bar and screenshots.
for name in wlr-layer-shell-unstable-v1 wlr-screencopy-unstable-v1; do
  if xml="$(wlr_xml "$name.xml")" && [ -n "$xml" ]; then
    gen "$xml" "$name-protocol.h"
    gen_client "$xml" "$name"
  else
    MISSING+=("$name.xml")
  fi
done

if [ "${#MISSING[@]}" -gt 0 ]; then
  cat >&2 <<EOF

error: could not find ${MISSING[*]}.

kairo-compositor (layer-shell) and kairo-bar need them. Options:
  - Arch:        sudo pacman -S wlr-protocols
  - Any distro:  git clone https://gitlab.freedesktop.org/wlroots/wlr-protocols \\
                   ~/.cache/kairo/wlr-protocols-src
                 then re-run with WLR_PROTOCOLS_DIR=~/.cache/kairo/wlr-protocols-src
  - Or allow the download from gitlab.freedesktop.org (it failed here).
EOF
  exit 1
fi

echo "headers in $OUT"
