# Continue this Kairo chat on your PC

Paste everything below the line into the first message of a new Freecode chat
opened on the local Kairo folder (installed from https://freecode.sh/download).
That gives the local session the full context of this cloud conversation.

---

## Who I am and what we're building

I'm building **Kairo**, a lightweight Wayland desktop environment for Arch
Linux in Zig, in the repo `github.com/code-smith404/Kairo`. I want real,
tested functionality — never claim a feature works unless it was actually
implemented and tested. Small commits with real messages, pushed to GitHub.

## Current state (all committed and pushed, `main` = `00e3933`)

- CLI/config/layouts/themes/settings service + UI: working, unit-tested.
- Compositor (wlroots 0.15): boots headless, tiles xdg-shell clients,
  keyboard/pointer, click-to-focus, workspaces, floating/fullscreen,
  move/resize grabs, layer-shell exclusive zones, `kairo-bar`, xdg popups.
- Renderer bug fixed: surfaces are projected with `wlr_matrix_project_box`
  against the output transform (the old hand-built matrix drew nothing).
- `kairo screenshot` writes a real PNG via wlr-screencopy; the smoke test
  counts client-coloured pixels in captures.
- Smoke suite: **63/63** (`bash scripts/smoke-test.sh`). Unit tests pass.
- **DRM/KMS verified**: `scripts/drm-test.sh` is 21/21 on this laptop (Intel HD
  5500, eDP-1 1366x768), run from tty3 as root with `seatd`. The compositor now
  sets the output mode (it previously stayed 0x0).
  `zig fmt --check src build.zig` is clean.
- GitHub Actions `ci.yml` is **green** on hosted runners (headless only —
  hosted runners have no GPU). First green run: commit `d62b180`.
- `hardware.yml` + `scripts/drm-test.sh` do the real DRM/KMS test, but need a
  self-hosted runner labelled `kairo-gpu`. **This is the main thing only
  possible on my PC** — see `docs/CI.md` for runner registration.
- Logo: purple glass prism (`assets/kairo-logo.svg`), used in the settings
  UI, favicon, About page, README, and installed as the hicolor app icon.
- Channel-rotated colours: fixed and reproduced on hardware. The panel
  advertises `xbgr8888`; the old capture assumed XRGB8888 and swapped R/B. The
  capture path is now format-aware and both suites assert exact colours.
- Installer has never been executed on Arch; only syntax-checked.

## Environment notes

- This cloud workspace resets between sessions: Zig, wlroots/wayland dev
  packages, `/tmp/kairo-protocols`, `~/.ssh`, git identity, and the `origin`
  remote all vanish and must be recreated (see AGENTS.md, "Environment
  resets"). On my PC none of that applies — it's a normal clone.
- GitHub login on this cloud box uses a deploy key; on my PC I'll use my own
  GitHub credentials instead.
- Tests pre-create `/tmp/kairo-runtime-<uid>` (mode 700) because
  `XDG_RUNTIME_DIR` may not be writable.

## Build / test on my PC

```bash
bash scripts/get-zig.sh            # pinned Zig 0.14.1
sudo pacman -S wlroots wayland wayland-protocols libxkbcommon pixman seatd base-devel pkg-config
bash scripts/gen-protocols.sh /tmp/kairo-protocols
export ZIG_LOCAL_CACHE_DIR=/tmp/kairo-zig-cache
zig build -Dcompositor-bin -Dbar-bin -Dscreenshot-bin
zig build test
bash scripts/smoke-test.sh         # expect 63 passed, 0 failed
sudo systemctl start seatd && sudo chvt 3
sudo -E env PATH=... bash scripts/drm-test.sh   # expect 21 passed, 0 failed
sudo chvt 2
```

## Next steps, in order

1. Register the self-hosted runner (`kairo-gpu` label) so the now-passing DRM
   suite runs in CI. See `docs/CI.md`.
2. ~~Channel-rotated colours~~ — fixed: the panel advertises `xbgr8888` and
   `kairo screenshot` now decodes every packed format.
3. Remaining roadmap (ROADMAP.md): damage tracking / idle 0% CPU, session
   lock (ext-session-lock), clipboard (wlr-data-control), multi-monitor,
   notification daemon over D-Bus, PKGBUILD/AUR.
4. Run the Arch installer end to end on the real machine.

## Rules to keep

- Never claim hardware testing that didn't happen; headless ≠ DRM/KMS.
- Back up user config with timestamps before overwriting.
- `zig fmt` before committing; CI enforces it.
- Preserve existing work; don't rewrite history or create a second repo.
