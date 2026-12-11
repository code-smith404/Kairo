# Changelog

All notable changes to Kairo. Format follows Keep a Changelog; versions use
Semantic Versioning. Nothing is listed as working unless it has been run.

## [Unreleased]

### Fixed

- Compositor: real DRM/KMS outputs were never enabled. `onNewOutput` warned
  "output has no mode" and carried on, so the output stayed 0x0, published no
  `wl_output` global and tiling fell back to a guessed 640x480. It now selects
  the preferred mode, enables the output and commits it. Found by running
  `scripts/drm-test.sh` on an Intel HD 5500 laptop panel, which now passes
  21/21 (mode 1366x768, real client tiled, real pointer hit-test, capture).

- `kairo screenshot` no longer assumes every screencopy frame is XRGB8888. The
  format the compositor advertises is now passed through to the buffer (a
  requirement of `wlr-screencopy`; ARGB8888 used to be rewritten as XRGB8888)
  and decoded per format: ARGB/XRGB store B,G,R, ABGR/XBGR store R,G,B. On the
  real panel the compositor advertises `xbgr8888`, so captures used to come out
  with R and B swapped — the "channel-rotated colours" seen earlier are
  reproduced with the old binary on hardware and gone with this one. Unknown
  formats are refused with an error instead of rendered wrong, the CLI reports
  the format it decoded (`saved … (1366x768, xbgr8888)`), and both test suites
  assert the client/background colours are exact.

### Added

- Damage-gated rendering: the compositor no longer recomposites on every
  output frame. A `render_dirty` flag is set only by things that change
  pixels (surface buffer/damage commits on toplevels, popups and layer
  surfaces; layout, grabs, workspace switches, map/unmap/destroy), and
  wlroots' `needs_frame` is still honoured so an idle screenshot works.
  Unchanged frames send `frame_done` to clients without touching the
  framebuffer. Measured headless: idle CPU fell from ~24 to ~1 jiffy per
  5 s. `kairo ctl state` reports `frames N, dirty B`; `kairo ctl render`
  forces a repaint. Smoke suite now 63 checks, including in-place redraw
  and idle-no-new-frames. Not yet re-verified on DRM hardware.

- New Kairo logo: a luminous purple glass prism (redrawn as scalable vector art
  from the supplied artwork). Used in the settings UI, favicon, About page,
  README, and installed as `kairo.svg` in the hicolor icon theme.

- Layer-shell (`wlr_layer_shell_v1`) in the compositor: anchored surfaces,
  margins, exclusive zones that shrink the tiling area. Headless-tested.
- `kairo-bar` (`zig build -Dbar-bin`): separate-process layer-shell status bar
  with workspaces, focused window title, clock, battery/network/audio readers
  and a built-in 5x7 bitmap font (no fontconfig/cairo). Headless-tested.
- Floating windows and fullscreen, including rule-driven `float`/`fullscreen`
  state at map time, and pointer move/resize grabs on floating views.
- Control-socket commands: `float`, `fullscreen`, `drag`, `resize-drag`, and
  the compositor `state` message now carries the focused window title.
- Smoke test grown from 25 to 42 checks; unit tests cover the bar's font,
  canvas, state parsing, clock formatting and system readers.

## [0.1.0] — 2026-12-10

First foundation release. This is **not** yet a bootable desktop: there is no
compositor.

### Added

- Zig 0.14 build with `kairo` CLI and `kairo` library module.
- Configuration engine: typed defaults, JSON parse/serialise, validation with
  per-key messages, atomic writes, timestamped backups (5 retained), and
  preservation of unknown top-level sections.
- Tiling layouts: tile, monocle, dwindle, grid, deck, fair, scroller. Exact
  partitioning and pairwise non-overlap covered by tests.
- Workspaces: bitmask tags, view, toggle-view, move-window, sequential cycling.
- Keybindings: Super/Ctrl/Alt/Shift aliases, keysym or `code:N`, action table
  with compatibility aliases, duplicate-chord detection.
- Window rules with `*`/`?` globs on `app_id` and `title`; last match wins.
- Themes: `kairo-ink`, `kairo-ember`, `kairo-paper`, plus JSON themes in
  `data/themes`. Generates Rofi `.rasi` and GTK CSS palettes.
- Settings service: loopback HTTP, host allowlist, CSP, JSON API for read,
  save, theme, reset, export and compositor reload.
- Settings UI: appearance with live preview, bar, layout, shortcut recorder,
  notifications, raw JSON editor, about.
- CLI: `session --dry-run`, `doctor [--json]`, `config path|show|defaults|
  validate|edit`, `theme list|apply|export|palette`, `launcher`,
  `settings`, `ctl`, `ipc-serve`, `screenshot`, `lock`, `info`.
- IPC: line-delimited JSON over a Unix socket, `--once` mode for tests.
- Installer: Arch package detection, ReleaseSafe build, config backup, session
  registration, uninstall, `PREFIX` override, `--dry-run`.
- Documentation: README, INSTALL, configuration reference, architecture,
  troubleshooting, roadmap, contributing.

### Verified

- `zig build` and `zig build test` (16 tests) pass.
- `kairo config validate`, `theme list`, `theme apply`, `theme export`,
  `doctor`, and `ctl` against a live `ipc-serve` socket were executed.
- Settings API returned `200` for valid saves, `422` for invalid config,
  `403` for a foreign `Host`, `404` for a missing asset.

### Not verified

- Browser rendering of the settings UI (no browser in the build environment);
  JavaScript syntax and HTTP delivery were checked instead.
- Installer execution on Arch Linux.
- Compositor: headless wlroots compositor — backend, renderer, wl_shm,
  xdg-shell toplevels, keyboard focus and bindings, tiling via `kairo.layout`,
  per-workspace views, and the control socket on the Wayland event loop.
  Opt-in build: `-Dcompositor-bin`. Verified by `scripts/smoke-test.sh` (17/17).
- `shim.c`: C accessors for the Wlroots anonymous unions that translate-c
  flattens, so the Zig side can read `xdg_surface.toplevel` and the device union.
- Pointer input: wlr_cursor with an xcursor theme, per-output cursor scaling,
  surface hit testing, hover enter/motion/axis/frame dispatch, and
  click-to-focus.
- Control socket additions: `pointer x,y`, `pointer-state`, `click`, `move
  next|prev`, and a `state` reply that now reports the focused and hovered
  window.
- Window reordering (`move_next` / `move_prev`) now works instead of being
  ignored; unimplemented binding actions log a warning rather than failing
  silently.
- `kairo theme sync` regenerates the Rofi and GTK palettes from the current
  theme instead of forcing a theme change; the installer uses it so your chosen
  theme survives a reinstall.
- `scripts/get-zig.sh` fetches a pinned Zig 0.14.x toolchain without touching the
  system, and verifies the download signature when `minisign` is available.
- The installer no longer installs a display-manager session entry when no
  compositor was built, since that session cannot start a desktop yet.
- `kairo screenshot` and `kairo lock` now say plainly that the feature is not
  available yet and exit non-zero, instead of sending a request the compositor
  rejects. `kairo session --dry-run` no longer lists components that do not
  exist.
- Fixed headless startup when `wlr_backend_autocreate` wraps the headless
  backend in a multi backend, which had silently skipped device creation.
- Not implemented: bar, notification daemon, layer-shell, XWayland, and a
  DRM/KMS-tested session.
- Fixed: client windows were never actually visible. The renderer built its
  matrix by hand (projection, then translate, then scale), which applied the
  scale in device space and pushed every surface outside the framebuffer;
  screenshots, and therefore any future display of frames, showed only the
  cleared background. Surfaces are now projected with `wlr_matrix_project_box`
  against the output transform. The smoke test samples screenshot pixels, so
  this cannot silently regress.
- xdg-shell popups: menus and tooltips from real clients are anchored to their
  parent, rendered above every toplevel, and dismissed by a click outside, with
  the client receiving `popup_done`. Nested submenus work; headless-tested.
- GitHub Actions: `ci.yml` builds and runs the unit and headless compositor
  tests on ubuntu-22.04 (wlroots 0.15); `hardware.yml` runs the new
  `scripts/drm-test.sh` on a self-hosted runner for real DRM/KMS coverage.
  Hosted runners have no GPU, so they cannot substitute for that.
- `scripts/get-zig.sh` lets CI and Arch installs use the same pinned toolchain.

### Fixed during development

- Settings service rejected the preview proxy's `Host` header; added an
  explicit `KAIRO_ALLOWED_HOSTS` allowlist instead of weakening the check.
- `kairo theme export rofi` demanded a path it documented as optional.
- Runtime-directory `chmod` could panic on an invalid descriptor; replaced with
  a best-effort `fchmodat`.
- Memory leak in `kairo ipc-serve` (unreleased socket path).
