# Continuous integration

Kairo has two testing environments, and it is important not to confuse them.

## 1. GitHub-hosted runners — build and headless tests

`.github/workflows/ci.yml` runs on `ubuntu-22.04` for every push to `main`, every
pull request, and on demand.

It installs the Wayland/wlroots development packages, fetches a pinned Zig 0.14.x
toolchain with `scripts/get-zig.sh`, generates the protocol files, builds all
three binaries (`kairo`, `kairo-compositor`, `kairo-bar`), runs the unit tests,
and runs the 53-check compositor smoke suite. It also enforces `zig fmt` and
checks that the settings UI JavaScript parses.

### What this does and does not prove

A hosted runner is a virtual machine. It has:

- no GPU and no `/dev/dri`
- no KMS, no libinput devices, no seat
- software rendering only (`pixman`)

So the compositor runs on the **headless** backend there. That is enough to
prove the parts that are easy to get wrong: protocol advertisement, tiling
geometry, pointer hit testing, focus, workspace switching, layer-shell exclusive
zones, the bar as a separate process, screencopy, and the control socket. It is **not** evidence that the compositor works on real hardware, and
no claim should be made that it is.

### One thing the older image implies

Ubuntu 22.04 ships `wayland-protocols` 1.25, which predates the
`configure_bounds` and `wm_capabilities` events on `xdg_toplevel` (added in
1.31). The generated header therefore has no such listener members, so
`src/compositor/test-client.c` sets them only when the macro
`XDG_TOPLEVEL_*_SINCE_VERSION` exists. Both paths have been compiled: one
against 1.25 and one against 1.31. Without the guard the smoke test failed on
the runner with "field designator 'wm_capabilities' does not refer to any
field".

### Why `ubuntu-22.04` and not `ubuntu-latest`

The compositor code is written against the wlroots 0.15 API. Ubuntu 22.04 ships
`libwlroots-dev` 0.15.x; 24.04 ships a newer series with a different API. Pinning
the image keeps CI aligned with the version the code targets. When the compositor
moves to a newer wlroots, change the image and the code together.

## 2. A self-hosted runner — real hardware

`.github/workflows/hardware.yml` runs `scripts/drm-test.sh` on a machine you own.
It is **manual-only** (`workflow_dispatch`), because a push-triggered job would
sit queued forever until a self-hosted runner exists.

`scripts/drm-test.sh` starts the compositor with `WLR_BACKENDS=drm` — it fails
loudly rather than falling back to headless — then checks the real output mode,
the advertised globals, a real window being tiled to the actual mode minus gaps,
a pointer hit test, and a clean shutdown.

### Registering a runner on your Arch machine

1. On GitHub: **Settings → Actions → Runners → New self-hosted runner → Linux**.
   Copy the download commands and the token it shows.
2. Run them on the Arch box. Register with the labels the workflow expects:

   ```sh
   ./config.sh --url https://github.com/code-smith404/Kairo \
     --token <TOKEN_FROM_GITHUB> \
     --labels kairo-gpu \
     --name arch-desktop
   sudo ./svc.sh install && sudo ./svc.sh start
   ```

   The workflow selects `[self-hosted, linux, x64, kairo-gpu]`, so the
   `kairo-gpu` label is required.

3. Install the build dependencies on that machine:

   ```sh
   sudo pacman -S --needed base-devel pkg-config curl xz wayland \
     wayland-protocols wlroots libxkbcommon pixman seatd
   ```

### Making DRM access work

The compositor needs DRM master, which means it must not run inside an existing
X or Wayland session. Two workable arrangements:

- **A spare VT.** The runner service runs on tty1; the compositor opens tty2.
  Requires the user to be in the `video` group and a free VT.
- **A dedicated machine.** Simplest and most reliable: a spare box that boots to
  a text console, with the runner as a system service.

If the compositor cannot open the DRM device you will see `permission denied` or
`Could not create DRM backend` in the artifact logs. Check `groups`, that
`/dev/dri/card0` is accessible, and that no display manager holds the device.

Logs from each hardware run are uploaded as the `drm-logs` artifact.

## Running the same checks locally

These are the exact commands CI runs, and they work off a clean checkout:

```sh
export ZIG_LOCAL_CACHE_DIR=/tmp/kairo-zig-cache
zig build --prefix /tmp/kairo-build     # needs scripts/get-zig.sh first on Arch
zig build test
bash scripts/gen-protocols.sh /tmp/kairo-protocols
bash scripts/smoke-test.sh              # expect "56 passed, 0 failed"
bash scripts/drm-test.sh                # only on a machine with /dev/dri
```

## Verification status of this setup

- The `ci.yml` step sequence has been run end to end from a cold cache in a
  Debian 12 container with wlroots 0.15.1, which matches `ubuntu-22.04`:
  protocol generation, the full three-binary build, unit tests and the 53-check
  smoke suite all pass.
- `scripts/drm-test.sh` has been run with the DRM gate bypassed and the backend
  forced to headless, which exercised every assertion below that gate (14 checks
  passed). The DRM-specific parts — opening `/dev/dri`, real output modes, real
  input devices — have **not** been executed anywhere, because no machine with a
  GPU has been available to this project yet.
- `scripts/gen-protocols.sh` fetches the wlr-protocols XML files (layer-shell,
  screencopy) from gitlab.freedesktop.org when the distribution does not package
  them, caching them outside the project. This is required on Debian/Ubuntu,
  where `wlr-protocols` does not exist as a package.
- `ci.yml` has completed a successful run on GitHub (commit `d62b180`): every
  step green, including the 53-check smoke suite on the hosted runner.
