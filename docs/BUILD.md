# Building Kairo

Everything here has been run in development. Commands assume you are in the
repository root.

## Requirements

- Zig 0.14.x
- A C toolchain (`zig cc` is enough for the test client)
- Optional, for the compositor: `wlroots` development headers, `wayland-server`,
  `xkbcommon`, `pixman`, `wayland-scanner`, and the `wayland-protocols` XML files

On Arch: `pacman -S zig wayland wayland-protocols wlroots xkbcommon pixman`.
On Debian/Ubuntu: `apt install zig wayland-protocols libwlroots-dev libwayland-dev
libxkbcommon-dev libpixman-1-dev pkg-config`.

## CLI and settings service

```sh
zig build              # zig-out/bin/kairo
zig build test         # 16 unit tests
zig build run -- info
```

Develop the settings UI without installing:

```sh
export KAIRO_DATA_DIR="$PWD/data"
./zig-out/bin/kairo settings --port 3000
```

## Compositor

The compositor is opt-in (`-Dcompositor-bin`) so the default build does not
depend on system graphics libraries.

```sh
bash scripts/gen-protocols.sh /tmp/kairo-protocols
zig build -Dcompositor-bin
```

If your distribution ships the generated headers, pass your own directory with
`-Dprotocol-headers=/path/to/headers`.

### Headless verification

```sh
bash scripts/smoke-test.sh
```

The script boots the compositor with the headless backend, connects a real
xdg-shell client (`src/compositor/test-client.c`), and checks 56 things:
advertised globals, the control socket, single-window tiling, two-window
master/stack split, pointer hit testing inside and outside windows,
click-to-focus, window reordering, monocle, workspace switching, layer-shell
exclusive zones, the bar as a separate process, xdg-shell popups, screencopy
(including checks that captured pixels contain real window colours), and clean
shutdown.

### Running on real hardware

The compositor now runs on real DRM/KMS hardware. It was verified on an Intel
HD 5500 (Broadwell) laptop panel at 1366x768@60Hz, started from a spare VT
(tty3, as root with `seatd`) because a running Wayland/X session holds DRM
master:

```sh
sudo systemctl start seatd
sudo chvt 3
sudo -E env PATH=... scripts/drm-test.sh
sudo chvt 2
```

`scripts/drm-test.sh` sets the output mode, tiles a real client, hit-tests real
pointer input and captures the panel (21/21 checks). It also proves the
screencopy pixel format: the panel's GLES2 read-back advertises `xbgr8888`, so
a capture that assumes XRGB8888 comes out with R and B swapped.

It is still not a complete session: no damage tracking, notifications, locker,
multi-monitor or server-side decorations. Do not add it to a login session
expecting a usable desktop yet. See `ROADMAP.md`.

## Keeping build caches out of the tree

```sh
export ZIG_LOCAL_CACHE_DIR=/tmp/kairo-zig-cache
zig build --prefix /tmp/kairo-build
```
