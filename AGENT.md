# AGENT.md — continue Kairo from here

> **Read this file first.** It is the continuation brief for any AI agent
> (or human) picking up Kairo from the GitHub repo alone. `AGENTS.md` points
> here; `HANDOFF.md` and `LOCAL_CONTINUE.md` are older, partial handoffs —
> this file supersedes them where they conflict.

## What Kairo is

Kairo is a lightweight Wayland desktop environment for Arch Linux, written
in Zig (pinned 0.14.1). Repo: `github.com/code-smith404/Kairo` (capital K;
the lowercase URL redirects). Branch `main`. One small set of programs, no
frameworks: a CLI/config core, a localhost settings service + plain
HTML/CSS/JS UI, and a wlroots compositor. It targets older hardware, so the
core does no background polling.

## Ground rules (do not break these)

- **Never claim a feature works unless it was actually implemented and
  tested.** If you cannot test something here, say so plainly and say how
  the user can try it. Compilation alone is not verification.
- Preserve existing work. Don't create a second repo, don't rewrite
  history, don't delete user files.
- Back up user config with timestamps before overwriting (the config layer
  in `src/core/config.zig` already does this — use its save path, don't
  bypass it).
- Small commits with real messages. Push to `main` when a change is
  verified.
- Run `zig fmt` before committing; CI enforces `zig fmt --check src build.zig`.
- Keep build output and toolchains out of the tree.

## Verified state (as of commit `1fe0075` + this file)

Nothing below is aspirational — each item was run:

- **Core library, wm logic, CLI, settings service + UI**: working,
  unit-tested (`zig build test` green).
- **GitHub Actions `ci.yml` is green** on hosted runners (first green
  `d62b180`). The job is pinned to `ubuntu-22.04` because its
  `libwlroots-dev` is 0.15.x, matching the compositor API. See `docs/CI.md`.
- **Compositor** (`src/compositor/main.zig`, wlroots 0.15 API): boots
  headless and on DRM/KMS, xdg-shell toplevels, keyboard, pointer hit-testing /
  click-to-focus, workspaces, floating/fullscreen, move/resize grabs,
  window reordering via `ctl move next|prev`, layer-shell exclusive
  zones, separate-process `kairo-bar`, `wlr-screencopy` screenshot/PNG,
  and xdg-shell popups (`onNewPopup`/`onPopupCommit`/`onPopupDestroy`,
  anchored with `wlr_xdg_popup_unconstrain_from_box`, rendered above
  toplevels below layer surfaces, click-outside dismissal, nested
  submenus).
- **Renderer fix**: client surfaces are projected with
  `wlr_matrix_project_box` against `output.*.transform_matrix`. The old
  hand-built projection+translate+scale drew nothing visible; screenshot
  pixel sampling proved the fix, and the smoke suite counts client pixels
  so it cannot silently regress.
- **Compositor now verified on real DRM/KMS hardware** — run from a spare VT
  (tty3) with `seatd`, as root, on the owner's Arch laptop: Intel HD 5500
  (Broadwell) iGPU, eDP-1 at 1366x768@60Hz. `scripts/drm-test.sh` is **21/21**:
  it sets the output mode (a real bug found here — `onNewOutput` never selected
  a mode on DRM, so the output stayed 0x0 and tiling fell back to 640x480),
  maps a real client tiled to mode-minus-gaps, hit-tests real pointer input,
  captures the panel via screencopy and checks the colours.
- **Screencopy format on the real panel is `xbgr8888`.** The pre-fix
  `kairo screenshot` rotated every pixel there (client `#3a6ea5` → `#a56e3a`,
  background `#0e1116` → `#16110e`); the format-aware code reproduces exact
  colours. This closes the old "channel-rotated colours" open question.
- **Damage-gated rendering** (headless-verified, not yet on DRM): composites
  only on dirty frames; idle sends `frame_done` only. Honours wlroots'
  `needs_frame` so idle screenshots still work. `kairo ctl state` reports
  `frames N, dirty B`; `kairo ctl render` forces a repaint. Idle CPU
  headless fell from ~24 to ~1 jiffy/5s.
- **Smoke suite: 63/63** (`bash scripts/smoke-test.sh`), including popup
  checks, screenshot client-pixel/flat-colour checks, exact-colour checks
  that fail if a capture's channels are rotated, and idle/in-place-redraw
  checks (a client repainting without resizing must still reach the screen).
- **Logo**: purple glass prism, canonical at `assets/kairo-logo.svg`
  (also copied to `data/ui/logo.svg` + `data/ui/favicon.svg`; used in the
  settings rail, About page, README, `Icon=kairo` in
  `data/session/kairo.desktop`, and installed as hicolor `kairo.svg`).
  The original photo the user supplied was never available as a file in
  the workspace, so it was vector-redrawn; the user can supply the
  original file later to swap it in.

## Hard limits / known unknowns (state these honestly)

- **DRM/KMS has been verified on exactly one machine**: the owner's Arch laptop
  (Intel HD 5500, 1366x768 eDP-1) from tty3 with `seatd`, driven by
  `scripts/drm-test.sh` (21/21). Other GPUs, multi-monitor, lid/hotplug and
  suspend/resume are untested. Hosted GitHub runners still have no GPU, so
  `.github/workflows/hardware.yml` remains manual-only; a self-hosted runner
  labelled `kairo-gpu` would automate this (see `docs/CI.md`).
- **Channel-rotated colours: explained and fixed.** `kairo screenshot` assumed
  XRGB8888 for every screencopy frame. On the real panel wlroots advertises
  XBGR8888 (GLES2 without `EXT_read_format_bgra`), so the old code swapped R and
  B — reproduced on hardware with the pre-fix binary and fixed in the current
  one. The headless backend always advertises XRGB8888, so only the DRM test can
  catch a regression there.
- The Arch installer (`scripts/install.sh`) has been syntax-checked, not
  executed end-to-end on Arch.
- Job logs on GitHub Actions return 403 unauthenticated; diagnosis relies
  on check-run annotations/step summaries.

## Build & test

```bash
bash scripts/get-zig.sh            # pinned Zig 0.14.1 (if zig missing)
bash scripts/gen-protocols.sh /tmp/kairo-protocols
export ZIG_LOCAL_CACHE_DIR=/tmp/kairo-zig-cache
zig build -Dcompositor-bin -Dbar-bin -Dscreenshot-bin --prefix /tmp/kairo-build
zig build test
bash scripts/smoke-test.sh         # expect: 63 passed, 0 failed
zig fmt --check src build.zig
bash scripts/drm-test.sh           # real GPU only; fails loudly without /dev/dri
```

Arch packages needed locally: `wlroots wayland wayland-protocols
libxkbcommon pixman seatd base-devel pkg-config`.

## Environment resets (cloud workspace only)

Between sessions the cloud workspace is wiped: Zig, wlroots/wayland dev
packages, `/tmp/kairo-protocols`, `~/.ssh` keys, git identity, and the
`origin` remote all vanish. Recreate with `scripts/get-zig.sh` + apt
`libwlroots-dev libwayland-dev wayland-protocols libxkbcommon-dev
libpixman-1-dev libseat-dev libdrm-dev libcairo2-dev`, then
`git remote add origin git@github.com:code-smith404/Kairo.git` and set
git identity. On the user's own PC none of this applies. Tests pre-create
`/tmp/kairo-runtime-<uid>` (mode 700) because `XDG_RUNTIME_DIR` may be
unwritable; the compositor falls back to that path too.

## Gotchas worth knowing before you touch the compositor

- CI is pinned to `ubuntu-22.04` / wlroots 0.15 — newer wlroots will
  break the API. If you upgrade wlroots, update `ci.yml` in the same commit.
- Smoke/drm tests list globals via the bundled
  `src/compositor/globals-client.c`, not `wayland-info` (absent on CI).
- `src/compositor/test-client.c` guards `configure_bounds` /
  `wm_capabilities` with `XDG_TOPLEVEL_*_SINCE_VERSION` macros because
  wayland-protocols differs (1.25 vs 1.31).
- `scripts/gen-protocols.sh` fetches wlr-protocols XML from
  gitlab.freedesktop.org into `~/.cache/kairo/wlr-protocols` when
  unpackaged (Debian/Ubuntu have no such package); pin with
  `KAIRO_WLR_PROTOCOLS_REF`.
- Push-triggered jobs must never target the self-hosted `kairo-gpu`
  runner or they queue forever; `hardware.yml` stays manual-only.

## Next steps, in order

1. Build the remaining session pieces so Kairo can host a real login:
   working `kairo-bar` against a DRM session,
   session lock, clipboard, notifications, server-side decorations,
   multi-monitor + hotplug, wallpaper.
2. Register the self-hosted `kairo-gpu` runner on the Arch PC so the now-passing
   DRM suite runs in CI (see `docs/CI.md`); keep `hardware.yml` manual-only.
3. Run the Arch installer end to end on the real machine, then add the session
   entry.
4. PKGBUILD/AUR package and signed release (`ROADMAP.md` Milestone 3).

## File map

| Path | What |
| --- | --- |
| `src/core/` | config, themes, IPC, paths, logging (unit-tested) |
| `src/wm/` | pure desktop logic: layouts, tags, keybindings, rules (unit-tested) |
| `src/compositor/main.zig` | the compositor (popups, renderer) |
| `src/compositor/test-client.c` | test client, incl. `popup` mode |
| `src/compositor/globals-client.c` | registry-listing client for tests |
| `src/bar/` | `kairo-bar` layer-shell status bar (built-in 5×7 bitmap font) |
| `src/settings/` + `data/ui/` | settings service + UI (logo in the rail/About) |
| `assets/kairo-logo.svg` | canonical logo |
| `scripts/smoke-test.sh` | 63-check headless suite |
| `scripts/drm-test.sh` | real-hardware test, 21 checks (`WLR_BACKENDS=drm`) |
| `scripts/gen-protocols.sh` / `scripts/get-zig.sh` | protocol gen / pinned Zig fetch |
| `.github/workflows/ci.yml` | hosted CI (green, headless only) |
| `.github/workflows/hardware.yml` | manual self-hosted DRM workflow |
| `ROADMAP.md` / `CHANGELOG.md` / `docs/CI.md` / `docs/BUILD.md` | plans, history, CI + runner docs |
