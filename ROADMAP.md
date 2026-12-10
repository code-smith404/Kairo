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
> and tiles real xdg-shell clients with keyboard and pointer input
> (`scripts/smoke-test.sh`, 21/21). Remaining before it can host a session:
> layer-shell (bar), DRM/KMS-tested output, damage tracking, and a session entry
> in the installer.

- [ ] Backend selection (DRM/KMS + libinput, headless for tests)
- [ ] Output management, multi-monitor, hotplug
- [ ] Scene graph: tiled layer, floating layer, seat focus
- [ ] xdg-shell toplevels and popups, layer-shell for bar/notifications
- [ ] Keyboard: xkbcommon, bindings from `src/wm/keys.zig`
- [ ] Pointer: focus-follows-mouse, resize/move grabs
- [ ] Workspaces wired to `src/wm/tags.zig`, layouts wired to `src/wm/layout.zig`
- [ ] Screenshot via screencopy
- [ ] Lock via ext-session-lock
- [ ] Clipboard via wlr-data-control
- [ ] Idle 0% CPU via damage tracking
- [ ] Headless integration test in CI

Explicitly out of scope until after that: animations, blur, XWayland.

## Milestone 2 — shell components

- [ ] Bar as a layer-shell client (workspaces, title, clock, audio, network,
      battery, tray)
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
