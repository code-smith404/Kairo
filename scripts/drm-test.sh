#!/usr/bin/env bash
# Real-hardware smoke test for kairo-compositor.
#
# Unlike scripts/smoke-test.sh (which forces the headless backend), this starts
# the compositor on the DRM/KMS backend with a real output mode and real
# libinput devices, then drives it through the control socket.
#
# This is the only test that proves the compositor works on a GPU. It must run
# on a machine with /dev/dri, from a spare VT (not inside an X or Wayland
# session, which holds DRM master). A session manager is required: either
# `seatd` (start it first) or a logind TTY login. Running it as root with
# seatd is the path that has been verified:
#
#   sudo systemctl start seatd
#   sudo chvt 3
#   sudo -E env PATH=... ./scripts/drm-test.sh
#   sudo chvt 2
#
# Covers: output mode, globals, control socket, tiling against the real mode,
# real pointer hit-testing, screencopy capture (including the pixel format the
# driver advertises, e.g. xbgr8888 on Intel GLES2) and clean shutdown.
#
# Requires: wlroots/wayland/xkbcommon/pixman headers, wayland-scanner, and
# permission to open the DRM card (seatd, video group, or root).
set -uo pipefail
cd "$(dirname "$0")/.."

BUILD="${KAIRO_BUILD_PREFIX:-/tmp/kairo-build}"
PROTO="${KAIRO_PROTOCOL_DIR:-/tmp/kairo-protocols}"
OUT="${KAIRO_DRM_LOG_DIR:-/tmp/kairo-drm-test}"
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

mkdir -p "$OUT"

check() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    printf '  \033[32mok\033[0m   %-44s %s\n' "$label" "$actual"
    PASS=$((PASS + 1))
  else
    printf '  \033[31mFAIL\033[0m %-44s expected %s, got %s\n' "$label" "$expected" "$actual"
    FAIL=$((FAIL + 1))
  fi
}

step() { printf '\n\033[1m%s\033[0m\n' "$*"; }

step "Hardware prerequisites"
if [ ! -d /dev/dri ]; then
  echo "  no /dev/dri: this machine has no DRM device (a container or a VM without GPU)"
  echo "  real-hardware testing cannot run here" | tee "$OUT/result.txt"
  exit 1
fi
CARDS=$(ls /dev/dri/card* 2>/dev/null | wc -l)
check "DRM device nodes" "yes" "$([ "$CARDS" -gt 0 ] && echo yes || echo no)"
if [ "$CARDS" -eq 0 ]; then
  echo "  /dev/dri exists but has no card* nodes" | tee "$OUT/result.txt"
  exit 1
fi
ls -l /dev/dri > "$OUT/devices.txt" 2>&1

step "Building"
bash scripts/gen-protocols.sh "$PROTO" >/dev/null 2>&1 || true
if ! zig build -Dcompositor-bin -Dscreenshot-bin --prefix "$BUILD" > "$OUT/build.log" 2>&1; then
  echo "  build failed (see $OUT/build.log)"
  tail -20 "$OUT/build.log"
  exit 1
fi
check "compositor binary" "yes" "$([ -x "$BUILD/bin/kairo-compositor" ] && echo yes || echo no)"

# The test client is the same one the headless smoke test uses.
wayland-scanner client-header \
  /usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml \
  "$PROTO/xdg-shell-client-protocol.h" 2>/dev/null
wayland-scanner private-code \
  /usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml \
  "$PROTO/xdg-shell-protocol.c" 2>/dev/null
if ! zig cc -o "$WORK/client" src/compositor/test-client.c "$PROTO/xdg-shell-protocol.c" \
    -I"$PROTO" $(pkg-config --cflags --libs wayland-client) 2>"$OUT/client-build.log"; then
  echo "  test client build failed (see $OUT/client-build.log)"
  exit 1
fi
if ! zig cc -o "$WORK/globals" src/compositor/globals-client.c \
    $(pkg-config --cflags --libs wayland-client) 2>"$OUT/globals-build.log"; then
  echo "  globals client build failed (see $OUT/globals-build.log)"
  exit 1
fi

mkdir -p "$RUNTIME" && chmod 700 "$RUNTIME"
export XDG_RUNTIME_DIR="$RUNTIME"
export KAIRO_SOCKET="$SOCK"
unset WAYLAND_DISPLAY

step "Booting on DRM/KMS"
# WLR_BACKENDS=drm: fail loudly if the DRM backend cannot start rather than
# silently falling back to headless, which would make this test meaningless.
WLR_BACKENDS=drm "$BUILD/bin/kairo-compositor" --exit-after 25000 \
  > "$OUT/compositor.log" 2>&1 &
COMP_PID=$!

for _ in $(seq 1 100); do
  [ -S "$SOCK" ] && break
  kill -0 "$COMP_PID" 2>/dev/null || break
  sleep 0.1
done

if [ ! -S "$SOCK" ]; then
  echo "  compositor did not start on DRM. Log:"
  sed -n '1,40p' "$OUT/compositor.log" | sed 's/^/    /'
  echo "  a running X/Wayland session, missing seatd/logind, or no DRM master"
  echo "  are the usual causes. See docs/CI.md."
  exit 1
fi

MODE=$(grep -o 'output [0-9]*x[0-9]*' "$OUT/compositor.log" | head -1 | sed 's/output //')
check "real output mode reported" "yes" "$([ -n "$MODE" ] && echo yes || echo no)"
if [ -n "$MODE" ]; then
  echo "  mode: $MODE"
  WIDTH="${MODE%x*}"
  HEIGHT="${MODE#*x}"
fi

DISPLAY_NAME=$(grep -o 'wayland-[0-9]*' "$OUT/compositor.log" | head -1)
export WAYLAND_DISPLAY="${DISPLAY_NAME:-wayland-0}"
check "wayland display created" "yes" "$([ -n "$DISPLAY_NAME" ] && echo yes || echo no)"

step "Globals on the real backend"
# Uses the suite's own registry client, so this does not depend on wayland-utils.
GLOBALS=$(timeout 10 "$WORK/globals" 2>/dev/null)
for iface in wl_compositor wl_shm xdg_wm_base wl_seat wl_output; do
  check "advertises $iface" "yes" "$(echo "$GLOBALS" | awk '{print $1}' | grep -qx "$iface" && echo yes || echo no)"
done
echo "$GLOBALS" > "$OUT/globals.txt" 2>&1

step "Control socket"
check "ping" "pong" "$("$BUILD/bin/kairo" ctl ping --socket "$SOCK" 2>&1)"

step "A real window tiles"
"$WORK/client" hardware 10 > "$OUT/client.log" 2>&1 &
sleep 1.5
CONFIGURED=$(grep -o 'toplevel configure [0-9]*x[0-9]*' "$OUT/client.log" | tail -1 | sed 's/.* //')
check "window received a tile size" "yes" "$([ -n "$CONFIGURED" ] && echo yes || echo no)"
echo "  configured: ${CONFIGURED:-none}"
check "view count" "views 1" "$("$BUILD/bin/kairo" ctl state --socket "$SOCK" 2>&1 | grep -o 'views [0-9]*')"

if [ -n "${WIDTH:-}" ] && [ -n "$CONFIGURED" ]; then
  # With 8px gaps, a single tiled window is the output minus 16 in each axis.
  EXPECTED="$((WIDTH - 16))x$((HEIGHT - 16))"
  check "tile matches the real mode minus gaps" "$EXPECTED" "$CONFIGURED"
fi

step "Pointer hit test on real input"
"$BUILD/bin/kairo" ctl pointer 40,40 --socket "$SOCK" >/dev/null 2>&1
check "hovering the window" "hovered hardware" "$("$BUILD/bin/kairo" ctl pointer-state --socket "$SOCK" 2>&1)"

step "Screenshot on the real output"
SHOT_LOG=$("$BUILD/bin/kairo" screenshot "$OUT/shot.png" 2>&1)
check "screenshot exits cleanly" "saved" "$(echo "$SHOT_LOG" | grep -q '^saved ' && echo saved || echo failed)"
echo "  $SHOT_LOG"
SHOT_FMT=${SHOT_LOG##*, }
SHOT_FMT=${SHOT_FMT%)}
case "$SHOT_FMT" in
  argb8888|xrgb8888|abgr8888|xbgr8888) SHOT_FMT_OK=yes ;;
  *) SHOT_FMT_OK=no ;;
esac
check "screenshot reports a supported pixel format" "yes" "$SHOT_FMT_OK"

# This is the only place the real GLES2 read-back format is exercised: on
# drivers without EXT_read_format_bgra the compositor advertises XBGR8888 and
# a capture that assumes XRGB8888 comes out with R and B swapped.
SHOT_INFO=$(python3 - "$OUT/shot.png" <<'EOF' 2>/dev/null || echo unreadable
import struct, sys, zlib, collections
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
colors = collections.Counter()
win_px = 0
for y in range(h):
    row = raw[y*(1+stride)+1:(y+1)*(1+stride)]
    for x in range(0, stride, 3):
        px = row[x:x+3]
        colors[px] += 1
        if px == b"\x3a\x6e\xa5":
            win_px += 1
rot = colors.get(b"\xa5\x6e\x3a", 0)
bg_rot = colors.get(b"\x16\x11\x0e", 0)
print(f"{w}x{h} win={win_px} rot={rot} bgrot={bg_rot}")
EOF
)
echo "  $SHOT_INFO"
check "PNG matches the real mode" "${WIDTH:-?}x${HEIGHT:-?}" "$(echo "$SHOT_INFO" | grep -o '^[0-9x]*')"
WIN_PX=$(echo "$SHOT_INFO" | grep -oE '(^| )win=[0-9]+' | cut -d= -f2)
ROT=$(echo "$SHOT_INFO" | grep -oE '(^| )rot=[0-9]+' | cut -d= -f2)
BGROT=$(echo "$SHOT_INFO" | grep -oE '(^| )bgrot=[0-9]+' | cut -d= -f2)
check "capture contains the client" "yes" "$([ "${WIN_PX:-0}" -gt 100000 ] && echo yes || echo no)"
check "client colour is not channel-rotated" "yes" "$([ "${ROT:-1}" -eq 0 ] && echo yes || echo no)"
check "background is not channel-rotated" "yes" "$([ "${BGROT:-1}" -eq 0 ] && echo yes || echo no)"

step "Shutdown"
"$BUILD/bin/kairo" ctl quit --socket "$SOCK" >/dev/null 2>&1
for _ in $(seq 1 50); do
  kill -0 "$COMP_PID" 2>/dev/null || break
  sleep 0.1
done
check "exited cleanly" "yes" "$(kill -0 "$COMP_PID" 2>/dev/null && echo no || echo yes)"
COMP_PID=""

printf '\n\033[1m%d passed, %d failed\033[0m\n' "$PASS" "$FAIL" | tee -a "$OUT/result.txt"
[ "$FAIL" -eq 0 ]
