#!/usr/bin/env bash
# Headless smoke test for kairo-compositor.
#
# Boots the compositor with the headless backend, connects a real xdg-shell
# client, and asserts that windows are tiled and that the control socket
# answers. Requires wlroots headers and wayland-scanner.
#
#   ./scripts/smoke-test.sh
set -uo pipefail
cd "$(dirname "$0")/.."

export ZIG_LOCAL_CACHE_DIR="${ZIG_LOCAL_CACHE_DIR:-/tmp/kairo-zig-cache}"
BUILD="${KAIRO_BUILD_PREFIX:-/tmp/kairo-build}"
PROTO="${KAIRO_PROTOCOL_DIR:-/tmp/kairo-protocols}"
RUNTIME="${KAIRO_TEST_RUNTIME:-/tmp/kairo-runtime-$(id -u)}"
WORK="$(mktemp -d)"
SOCK="$WORK/control.sock"
PASS=0
FAIL=0

cleanup() {
  [ -n "${COMP_PID:-}" ] && kill "$COMP_PID" 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT

check() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    printf '  \033[32mok\033[0m   %-42s %s\n' "$label" "$actual"
    PASS=$((PASS + 1))
  else
    printf '  \033[31mFAIL\033[0m %-42s expected %s, got %s\n' "$label" "$expected" "$actual"
    FAIL=$((FAIL + 1))
  fi
}

step() { printf '\n\033[1m%s\033[0m\n' "$*"; }

step "Preparing"
# gen-protocols.sh produces both the headers the build needs and the client
# headers/sources the test clients link against. It resolves the wlr-protocols
# XML files itself (system package, cache, or upstream), so nothing here may
# assume a distribution path such as /usr/share/wlr-protocols.
if ! bash scripts/gen-protocols.sh "$PROTO"; then
  echo "protocol generation failed (see the message above)"
  exit 1
fi
for f in xdg-shell-client-protocol.h xdg-shell-protocol.c \
         wlr-layer-shell-unstable-v1-client-protocol.h wlr-layer-shell-unstable-v1-protocol.c; do
  [ -f "$PROTO/$f" ] || { echo "missing generated protocol file: $PROTO/$f"; exit 1; }
done
mkdir -p "$RUNTIME" && chmod 700 "$RUNTIME"
zig build -Dcompositor-bin -Dbar-bin -Dscreenshot-bin --prefix "$BUILD" || { echo "build failed"; exit 1; }
zig cc -o "$WORK/client" src/compositor/test-client.c "$PROTO/xdg-shell-protocol.c" \
  -I"$PROTO" $(pkg-config --cflags --libs wayland-client) || { echo "test client build failed"; exit 1; }
zig cc -o "$WORK/layer-client" src/compositor/layer-client.c \
  "$PROTO/wlr-layer-shell-unstable-v1-protocol.c" "$PROTO/xdg-shell-protocol.c" \
  -I"$PROTO" $(pkg-config --cflags --libs wayland-client) || { echo "layer client build failed"; exit 1; }
zig cc -o "$WORK/globals" src/compositor/globals-client.c \
  $(pkg-config --cflags --libs wayland-client) || { echo "globals client build failed"; exit 1; }

export XDG_RUNTIME_DIR="$RUNTIME"
export KAIRO_SOCKET="$SOCK"
unset WAYLAND_DISPLAY

step "Booting compositor (headless)"
"$BUILD/bin/kairo-compositor" --headless --exit-after 90000 >"$WORK/comp.log" 2>&1 &
COMP_PID=$!

for _ in $(seq 1 50); do
  [ -S "$SOCK" ] && break
  sleep 0.1
done
if [ ! -S "$SOCK" ]; then
  echo "compositor did not start:"; cat "$WORK/comp.log"; exit 1
fi

DISPLAY_NAME=$(grep -o 'wayland-[0-9]*' "$WORK/comp.log" | head -1)
export WAYLAND_DISPLAY="${DISPLAY_NAME:-wayland-0}"
check "wayland display created" "yes" "$([ -n "$DISPLAY_NAME" ] && echo yes || echo no)"

step "Protocol advertisement"
# Uses the suite's own registry client rather than `wayland-info`, which lives in
# the optional wayland-utils package and is missing on some CI images.
GLOBALS=$("$WORK/globals" 2>/dev/null)
for iface in wl_compositor wl_shm xdg_wm_base wl_seat wl_output zwlr_layer_shell_v1 zwlr_screencopy_manager_v1; do
  check "advertises $iface" "yes" "$(echo "$GLOBALS" | awk '{print $1}' | grep -qx "$iface" && echo yes || echo no)"
done

step "Control socket"
check "ping" "pong" "$("$BUILD/bin/kairo" ctl ping --socket "$SOCK")"
check "initial workspace" "workspace 1" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | cut -d, -f1)"

step "Single window fills the tiled area"
"$WORK/client" one 4 >"$WORK/c1.log" 2>&1 &
sleep 1.2
FULL=$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c1.log" | tail -1 | sed 's/.* //')
check "one window configured" "1264x704" "$FULL"
check "view count" "views 1" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | cut -d, -f3 | sed 's/^ //')"

step "Two windows split master and stack"
"$WORK/client" two 4 >"$WORK/c2.log" 2>&1 &
sleep 1.2
MASTER=$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c1.log" | tail -1 | sed 's/.* //')
STACK=$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c2.log" | tail -1 | sed 's/.* //')
check "master width" "758x704" "$MASTER"
check "stack width" "498x704" "$STACK"
check "view count" "views 2" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | cut -d, -f3 | sed 's/^ //')"

step "Pointer hit testing"
"$BUILD/bin/kairo" ctl pointer 380,360 --socket "$SOCK" >/dev/null
check "hover over master window" "hovered one" "$("$BUILD/bin/kairo" ctl pointer-state --socket "$SOCK")"
"$BUILD/bin/kairo" ctl pointer 1200,100 --socket "$SOCK" >/dev/null
check "hover over stack window" "hovered two" "$("$BUILD/bin/kairo" ctl pointer-state --socket "$SOCK")"
"$BUILD/bin/kairo" ctl pointer 1275,5 --socket "$SOCK" >/dev/null
check "hover outside windows" "hovered none" "$("$BUILD/bin/kairo" ctl pointer-state --socket "$SOCK")"

step "Click to focus"
"$BUILD/bin/kairo" ctl pointer 380,360 --socket "$SOCK" >/dev/null
"$BUILD/bin/kairo" ctl click --socket "$SOCK" >/dev/null
check "click focuses window" "focused one" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | sed 's/.*focused \([^,]*\).*/focused \1/')"

step "Reordering the focused window"
"$BUILD/bin/kairo" ctl pointer 380,360 --socket "$SOCK" >/dev/null
"$BUILD/bin/kairo" ctl click --socket "$SOCK" >/dev/null
check "focus before reorder" "focused one" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | sed 's/.*focused \([^,]*\).*/focused \1/')"
"$BUILD/bin/kairo" ctl move next --socket "$SOCK" >/dev/null
sleep 0.5
check "moved window becomes stack" "498x704" "$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c1.log" | tail -1 | sed 's/.* //')"
check "other window becomes master" "758x704" "$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c2.log" | tail -1 | sed 's/.* //')"
"$BUILD/bin/kairo" ctl move prev --socket "$SOCK" >/dev/null
sleep 0.5
check "move prev restores master" "758x704" "$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c1.log" | tail -1 | sed 's/.* //')"

step "Layout switching"
"$BUILD/bin/kairo" ctl layout monocle --socket "$SOCK" >/dev/null
sleep 0.6
check "monocle gives full area" "1264x704" "$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c1.log" | tail -1 | sed 's/.* //')"
"$BUILD/bin/kairo" ctl layout tile --socket "$SOCK" >/dev/null
sleep 0.4

step "Floating layer"
"$BUILD/bin/kairo" ctl float --socket "$SOCK" >/dev/null
sleep 0.5
check "floating leaves the tiling" "1264x704" "$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c2.log" | tail -1 | sed 's/.* //')"
"$BUILD/bin/kairo" ctl pointer 700,400 --socket "$SOCK" >/dev/null
check "hover over floating window" "hovered one" "$("$BUILD/bin/kairo" ctl pointer-state --socket "$SOCK")"
"$BUILD/bin/kairo" ctl drag 200,200 --socket "$SOCK" >/dev/null
sleep 0.3
check "drag moves the floating window" "hovered two" "$("$BUILD/bin/kairo" ctl pointer 380,360 --socket "$SOCK" >/dev/null; "$BUILD/bin/kairo" ctl pointer-state --socket "$SOCK")"
check "moved window still under new spot" "hovered one" "$("$BUILD/bin/kairo" ctl pointer 700,400 --socket "$SOCK" >/dev/null; "$BUILD/bin/kairo" ctl pointer-state --socket "$SOCK")"
"$BUILD/bin/kairo" ctl resize-drag -60,-40 --socket "$SOCK" >/dev/null
sleep 0.3
check "resize drag reconfigures size" "698x664" "$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c1.log" | tail -1 | sed 's/.* //')"

step "Fullscreen"
"$BUILD/bin/kairo" ctl fullscreen --socket "$SOCK" >/dev/null
sleep 0.5
check "fullscreen takes the whole output" "1280x720" "$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c1.log" | tail -1 | sed 's/.* //')"
"$BUILD/bin/kairo" ctl fullscreen --socket "$SOCK" >/dev/null
"$BUILD/bin/kairo" ctl float --socket "$SOCK" >/dev/null
sleep 0.5
check "leaving float rejoins the tiling" "758x704" "$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c1.log" | tail -1 | sed 's/.* //')"

step "Workspace switching"
check "switch to workspace 3" "workspace switched" "$("$BUILD/bin/kairo" ctl workspace 3 --socket "$SOCK")"
check "active workspace" "workspace 3" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | cut -d, -f1)"

step "Layer shell"
"$WORK/layer-client" bottom 40 12 >"$WORK/layer-bottom.log" 2>&1 &
sleep 1.2
BAR=$(grep -o 'layer configure [0-9]*x[0-9]*' "$WORK/layer-bottom.log" | tail -1 | sed 's/.* //')
check "bottom bar configured" "1280x40" "$BAR"
check "bottom bar mapped" "yes" "$(grep -q 'layer surface mapped' "$WORK/comp.log" && echo yes || echo no)"

step "Exclusive zone reserves tiling space"
"$WORK/client" three 8 >"$WORK/c3.log" 2>&1 &
sleep 1.2
THREE=$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c3.log" | tail -1 | sed 's/.* //')
check "window above bottom bar" "1264x664" "$THREE"
"$WORK/layer-client" top 26 10 >"$WORK/layer-top.log" 2>&1 &
sleep 1.2
TOP=$(grep -o 'layer configure [0-9]*x[0-9]*' "$WORK/layer-top.log" | tail -1 | sed 's/.* //')
check "top bar configured" "1280x40" "$TOP"
THREE=$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c3.log" | tail -1 | sed 's/.* //')
check "window between two bars" "1264x638" "$THREE"

step "Bar (separate-process layer-shell client)"
KAIRO_SOCKET="$SOCK" "$BUILD/bin/kairo-bar" >"$WORK/bar.log" 2>&1 &
BAR_PID=$!
for _ in $(seq 1 30); do
  grep -q "kairo-bar: mapped" "$WORK/bar.log" 2>/dev/null && break
  sleep 0.1
done
check "bar mapped at output width" "kairo-bar: mapped 1280x30" "$(grep -o 'kairo-bar: mapped [0-9x]*' "$WORK/bar.log" | head -1)"
for _ in $(seq 1 20); do
  grep -q "title=three" "$WORK/bar.log" 2>/dev/null && break
  sleep 0.2
done
check "bar reports workspace and title" "ws=3/9 title=three" "$(grep -o 'ws=[0-9/]* title=[^ ]*' "$WORK/bar.log" | tail -1)"
sleep 1.5
THREE=$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$WORK/c3.log" | tail -1 | sed 's/.* //')
check "window shrinks for the real bar" "1264x634" "$THREE"
kill -9 "$BAR_PID" 2>/dev/null
sleep 0.5
check "compositor survives bar crash" "pong" "$("$BUILD/bin/kairo" ctl ping --socket "$SOCK")"

step "xdg-shell popups (menus)"
"$WORK/client" popup 20 >"$WORK/popup.log" 2>&1 &
for _ in $(seq 1 60); do
  grep -q "popup configured" "$WORK/popup.log" 2>/dev/null && break
  sleep 0.1
done
check "popup configured" "popup configured 180x120" "$(grep -o 'popup configured [0-9x]*' "$WORK/popup.log" | tail -1)"
check "popup anchored inside the window" "popup position 180x120 at 41,41" "$(grep -o 'popup position [0-9x]* at [-0-9,]*' "$WORK/popup.log" | tail -1)"
check "compositor counts the popup" "popups 1" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | grep -o 'popups [0-9]*')"
# A click well away from the menu must close it, and the client must be told.
"$BUILD/bin/kairo" ctl pointer 1200,600 --socket "$SOCK" >/dev/null
"$BUILD/bin/kairo" ctl click --socket "$SOCK" >/dev/null
for _ in $(seq 1 30); do
  grep -q "popup done" "$WORK/popup.log" 2>/dev/null && break
  sleep 0.1
done
check "click outside dismisses the popup" "popups 0" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | grep -o 'popups [0-9]*')"
check "client told the popup closed" "yes" "$(grep -q 'popup done' "$WORK/popup.log" && echo yes || echo no)"

step "Screenshot (wlr-screencopy)"
SHOT_LOG=$("$BUILD/bin/kairo" screenshot "$WORK/shot.png" 2>&1)
check "screenshot exits cleanly" "saved" "$(echo "$SHOT_LOG" | grep -q '^saved ' && echo saved || echo failed)"
SHOT_FMT=${SHOT_LOG##*, }
SHOT_FMT=${SHOT_FMT%)}
case "$SHOT_FMT" in
  argb8888|xrgb8888|abgr8888|xbgr8888) SHOT_FMT_OK=yes ;;
  *) SHOT_FMT_OK=no ;;
esac
check "screenshot reports a supported pixel format" "yes" "$SHOT_FMT_OK"
check "screenshot file exists" "yes" "$([ -s "$WORK/shot.png" ] && echo yes || echo no)"
SHOT_INFO=$(python3 - "$WORK/shot.png" <<'EOF' 2>/dev/null || echo unreadable
import struct, sys, zlib, collections
data = open(sys.argv[1], "rb").read()
assert data[:8] == b"\x89PNG\r\n\x1a\n", "bad signature"
off, idat = 8, b""
while off < len(data):
    (length,), kind = struct.unpack(">I", data[off:off+4]), data[off+4:off+8]
    body = data[off+8:off+8+length]
    if kind == b"IHDR":
        w, h = struct.unpack(">II", body[:8])
    elif kind == b"IDAT":
        idat += body
    off += 12 + length
raw = zlib.decompress(idat)
stride = w * 3
assert len(raw) == h * (1 + stride), "unexpected raw size"
colors = collections.Counter()
win_px = 0
for y in range(h):
    row = raw[y*(1+stride)+1:(y+1)*(1+stride)]
    for x in range(0, stride, 3):
        px = row[x:x+3]
        colors[px] += 1
        if px == b"\x3a\x6e\xa5":
            win_px += 1
rotated = colors.get(b"\xa5\x6e\x3a", 0)   # client colour with R/B swapped
bg = colors.get(b"\x0e\x11\x16", 0)        # default kairo background
bg_rotated = colors.get(b"\x16\x11\x0e", 0)
print(f"{w}x{h} win={win_px} colors={len(colors)} rot={rotated} bg={bg} bgrot={bg_rotated}")
EOF
)
check "PNG dimensions" "1280x720" "$(echo "$SHOT_INFO" | grep -o '^[0-9x]*')"
# A screenshot of a session with windows is not one flat colour; if texture
# compositing regressed to "clear and draw nothing", this would be 1.
check "frame is not a single flat colour" "yes" "$([ "$(echo "$SHOT_INFO" | grep -o 'colors=[0-9]*' | cut -d= -f2)" -gt 1 ] && echo yes || echo no)"
# The test client fills its buffer with 0xff3a6ea5, so this proves client
# surface textures reach the framebuffer and not just the cleared background.
# The tiled window is 1264x634 of a 1280x720 frame, so the count is large.
WIN_PX=$(echo "$SHOT_INFO" | grep -o 'win=[0-9]*' | cut -d= -f2)
check "screenshot contains client pixels" "yes" "$([ "${WIN_PX:-0}" -gt 100000 ] && echo yes || echo no)"
# Channel rotation is the bug that `kairo screenshot` used to have when a
# compositor advertised XBGR8888/ABGR8888: the test client's 0x3a6ea5 then
# decodes as 0xa56e3a. Assert the exact colour, not just "some pixels".
ROT=$(echo "$SHOT_INFO" | grep -oE '(^| )rot=[0-9]+' | cut -d= -f2)
check "client colour is not channel-rotated" "yes" "$([ "${ROT:-1}" -eq 0 ] && echo yes || echo no)"
BG_PX=$(echo "$SHOT_INFO" | grep -oE '(^| )bg=[0-9]+' | cut -d= -f2)
BGROT=$(echo "$SHOT_INFO" | grep -oE '(^| )bgrot=[0-9]+' | cut -d= -f2)
check "background colour is not channel-rotated" "yes" \
  "$([ "${BG_PX:-0}" -gt 1000 ] && [ "${BGROT:-1}" -eq 0 ] && echo yes || echo no)"

step "Idle rendering (damage-gated repaint)"
# Frames must stop when nothing changes. `state` reports how many composites
# have actually happened and whether a repaint is pending, so this is a count
# rather than a guess about CPU usage.
sleep 1
IDLE1=$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | grep -oE 'frames [0-9]+' | cut -d' ' -f2)
sleep 2
IDLE2=$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | grep -oE 'frames [0-9]+' | cut -d' ' -f2)
check "idle session composites no new frames" "yes" "$([ -n "$IDLE1" ] && [ "$IDLE1" = "${IDLE2:-}" ] && echo yes || echo no)"
check "no repaint is pending while idle" "yes" \
  "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | grep -qE '(^| )dirty 0' && echo yes || echo no)"

# A client that redraws in place (same size, new pixels, no resize) must still
# reach the screen: that commit is the only thing that can wake the renderer.
"$WORK/client" redraw 30 >"$WORK/redraw.log" 2>&1 &
for _ in $(seq 1 60); do
  grep -q "redrawn attached" "$WORK/redraw.log" 2>/dev/null && break
  sleep 0.1
done
check "client redrew in place" "yes" "$(grep -q 'redrawn attached' "$WORK/redraw.log" && echo yes || echo no)"
sleep 1
AFTER_REDRAW=$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | grep -oE 'frames [0-9]+' | cut -d' ' -f2)
check "in-place redraw caused a repaint" "yes" \
  "$([ -n "$AFTER_REDRAW" ] && [ -n "$IDLE2" ] && [ "$AFTER_REDRAW" -gt "$IDLE2" ] && echo yes || echo no)"
"$BUILD/bin/kairo" screenshot "$WORK/shot2.png" >/dev/null 2>&1
REDRAW_PX=$(python3 - "$WORK/shot2.png" <<'EOF' 2>/dev/null || echo unreadable
import struct, sys, zlib
data = open(sys.argv[1], "rb").read()
off, idat = 8, b""
while off < len(data):
    (length,), kind = struct.unpack(">I", data[off:off+4]), data[off+4:off+8]
    body = data[off+8:off+8+length]
    if kind == b"IHDR":
        w, h = struct.unpack(">II", body[:8])
    elif kind == b"IDAT":
        idat += body
    off += 12 + length
raw = zlib.decompress(idat)
stride = w * 3
new_px = 0
for y in range(h):
    row = raw[y*(1+stride)+1:(y+1)*(1+stride)]
    for x in range(0, stride, 3):
        if row[x:x+3] == b"\xa5\x3a\x6e":   # the redraw colour, R/B unswapped
            new_px += 1
print(new_px)
EOF
)
check "redrawn pixels are on screen" "yes" "$([ "${REDRAW_PX:-0}" -gt 100000 ] && echo yes || echo no)"
pkill -f "$WORK/client redraw" 2>/dev/null
sleep 1

# And a forced repaint (`ctl render`) must produce exactly one more frame, then
# settle again — proof the wakeup is a single frame, not a spin.
"$BUILD/bin/kairo" ctl render --socket "$SOCK" >/dev/null
sleep 1
RENDER1=$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | grep -oE 'frames [0-9]+' | cut -d' ' -f2)
sleep 2
RENDER2=$("$BUILD/bin/kairo" ctl state --socket "$SOCK" | grep -oE 'frames [0-9]+' | cut -d' ' -f2)
check "forced render composites a frame" "yes" \
  "$([ -n "$RENDER1" ] && [ -n "$AFTER_REDRAW" ] && [ "$RENDER1" -gt "$AFTER_REDRAW" ] && echo yes || echo no)"
check "renderer settles after a forced render" "yes" "$([ -n "$RENDER1" ] && [ "$RENDER1" = "${RENDER2:-}" ] && echo yes || echo no)"

step "Shutdown"
"$BUILD/bin/kairo" ctl quit --socket "$SOCK" >/dev/null 2>&1
for _ in $(seq 1 40); do
  kill -0 "$COMP_PID" 2>/dev/null || break
  sleep 0.1
done
check "process exited" "yes" "$(kill -0 "$COMP_PID" 2>/dev/null && echo no || echo yes)"
COMP_PID=""

printf '\n\033[1m%d passed, %d failed\033[0m\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
