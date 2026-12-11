# Roadmap

Status words are literal: **implemented** means code exists, **tested** means
automated checks cover it, **verified** means it was run in this repository's
environment. There is no "verified" compositor yet because this build
environment has no Wayland session.

## Milestone 0 — foundation (this release)

- [x] Build system, Zig 0.14 pin, module layout — verified
- [x] Configuration engine with validation, atomic writes, backups — tested
- [x] Layouts: tile, monocle, dwindle, grid, deck, fair, scroller — tested
- [x] Workspaces/tags — tested
- [x] Keybinding parsing and duplicate detection — tested
- [x] Window rules — tested
- [x] Themes and Rofi/GTK generation — tested
- [x] Settings service and UI — HTTP verified, browser render not verified
- [x] IPC socket and `kairo ctl` — verified live
- [x] Installer and uninstaller — syntax checked only (no Arch host)
- [x] Documentation set

## Milestone 1 — compositor

The blocking piece for a usable session. Target: wlroots 0.19, Zig, single
event loop, damage-tracked rendering.

> Current state: `src/compositor/main.zig` boots on the wlroots headless backend
> **and on real DRM/KMS**, and tiles real xdg-shell clients with keyboard and
> pointer input (`scripts/smoke-test.sh`, 63/63; `scripts/drm-test.sh`, 21/21).
> Layer-shell with exclusive zones, a separate-process bar (`kairo-bar`),
> floating windows, fullscreen and pointer move/resize grabs are implemented
> and headless-tested; on DRM the output mode is now selected and committed.
> Damage-gated rendering is in (see the checklist item below), so an idle
> session no longer recomposites every frame. Remaining before it can host a
> session: server-side decorations, a working bar/lock/clipboard set on a
> real VT, and a session entry in the installer.

- [x] Backend selection (wlroots autocreate; headless for tests)
- [x] Headless integration test (`scripts/smoke-test.sh`)
- [x] xdg-shell toplevels
- [x] Keyboard: xkbcommon, bindings from `src/wm/keys.zig`
- [x] Pointer: hit testing, hover, click-to-focus
- [x] Workspaces and layouts wired to `src/wm/` logic
- [x] Control socket on the Wayland event loop
- [ ] Output management, multi-monitor, hotplug
- [x] xdg-shell popups (menus, tooltips) — anchored with
      `wlr_xdg_popup_unconstrain_from_box`, rendered above toplevels, click-outside
      dismissal, nested submenus; headless-tested
- [x] layer-shell for bar/notifications (anchored surfaces, exclusive zones —
      headless-tested; only top/bottom single-output placement)
- [x] Floating layer and fullscreen
- [x] Resize/move grabs with the pointer (floating views; real modifier+button
      path implemented, headless checks drive it via the control socket)
- [ ] Window decorations (server-side titlebars)
- [x] Screenshot via screencopy (`kairo screenshot` writes a real PNG of the
      output; headless-tested, and the smoke test counts client-coloured pixels
      in the capture, so it fails if texture compositing breaks). The capture
      decodes whatever packed format the compositor advertises
      (ARGB/XRGB/ABGR/XBGR) instead of assuming XRGB8888; unknown formats are
      an error, not a rotated image
- [x] Client surface textures composited (windows, popups and layer surfaces
      are projected with `wlr_matrix_project_box` against the output transform;
      the previous hand-built projection+translate+scale drew nothing visible,
      which the pixel-level check now guards against)
- [ ] Lock via ext-session-lock
- [ ] Clipboard via wlr-data-control
- [x] Idle 0% CPU via damage-gated rendering — composites only when a surface
      commits new pixels, layout/grabs change geometry, or wlroots asks via
      `needs_frame` (screencopy); clients still get `frame_done` ticks when
      idle so toolkits don't stall. Headless-verified (frame counter over
      IPC, in-place redraw reaches the screen); not yet re-verified on DRM
- [x] Verified on DRM/KMS hardware — Intel HD 5500 (Broadwell), eDP-1
      1366x768@60Hz, from tty3 with `seatd`: mode set, real client tiled,
      real pointer hit-test, screencopy capture (`scripts/drm-test.sh`, 21/21).
      Only this one GPU/panel combination has run

Explicitly out of scope until after that: animations, blur, XWayland.

## Milestone 2 — shell components

- [x] Bar as a layer-shell client (`kairo-bar`: workspaces, focused title,
      clock, battery, network, audio via wpctl; tray not yet; only ever run
      against the headless backend)
- [ ] Notification daemon over D-Bus (`org.freedesktop.Notifications`)
- [ ] Wallpaper management
- [ ] Screenshot UI (full, region, window)
- [ ] Session lock UI
- [ ] First-run welcome window

## Milestone 3 — packaging and release

- [ ] PKGBUILD and AUR package
- [ ] Signed release tarballs
- [ ] CI: build, `zig fmt --check`, tests, headless compositor smoke test
- [ ] Upgrade/migration notes per schema version

## Known gaps in this release

1. No compositor, therefore no login session yet. `kairo session` will report
   the missing binary rather than pretend to start.
2. Settings UI was checked over HTTP and by JavaScript syntax check, not in a
   real browser in this environment.
3. The installer has not run on Arch here; only `bash -n` was possible.
