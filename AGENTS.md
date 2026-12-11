# Kairo — working notes

> **Start with [`AGENT.md`](AGENT.md)** — the continuation brief: verified state, ground rules, build/test commands, known limits, and next steps. This file keeps the layout notes and command reference; where they conflict, `AGENT.md` wins.


## What this is
A lightweight Wayland desktop environment for Arch Linux. Core language: Zig 0.14.x.
Upstream repo: `code-smith404/kairo` (main was an empty README; `rust-rewrite` held an
early Rust prototype whose layout/tag/input semantics informed `src/wm/`).

## Layout
- `src/core/` — config, theme generation, IPC protocol, paths, logging, utilities.
- `src/wm/` — pure desktop logic (layout, tags, keybindings, rules). Unit-tested.
- `src/bar/` — `kairo-bar`, a separate-process layer-shell status bar with a
  built-in 5x7 bitmap font (no fontconfig/cairo); built with `-Dbar-bin`.
- `src/settings/` — local settings server + UI in `data/ui/`.
- `src/compositor/` — wlroots compositor. Builds only with `-Dcompositor-bin`
  (not in the default build) and needs generated protocol headers
  (`scripts/gen-protocols.sh`) plus wlroots 0.15+ headers. `scripts/smoke-test.sh`
  is the headless verification (63 checks: globals, layer shell, bar, IPC, tiling, pointer hit
  testing, click-to-focus, reordering, monocle, workspaces, clean shutdown). The test
  clients live in /tmp; `scripts/smoke-test.sh` builds them. Anonymous C unions are reached through
  `shim.c`, not translate-c.
- `data/` — default config, themes, UI, rofi theme, session file, systemd units.
- `scripts/` — installer, toolchain fetch, preview helper, headless smoke test,
  real-hardware DRM test.
- `.github/workflows/` — `ci.yml` (hosted, headless) and `hardware.yml`
  (manual, self-hosted). See `docs/CI.md`; hosted runners have no GPU.

## Commands
- `zig build` — builds the `kairo` CLI (no system deps).
- `zig build test` — unit tests.
- `zig build -Dcompositor-bin` — compositor; needs wlroots 0.15 headers and generated
  protocol headers (`scripts/gen-protocols.sh`). Currently built against wlroots
  0.15 in this container; verified headless by `scripts/smoke-test.sh`.
- `zig build -Dbar-bin` — kairo-bar; needs wayland-client and the generated
  client protocol headers from `scripts/gen-protocols.sh`.
- `zig build -Dscreenshot-bin` — screenshot support for the `kairo` CLI.
- `bash scripts/drm-test.sh` — real DRM/KMS test; only on a machine with /dev/dri.
- `bash scripts/preview.sh` — build and serve settings UI on `$PORT`.
- `zig fmt src build.zig` before committing.

## Environment resets
This workspace is wiped between sessions. Expect to reinstall, every time:
- Zig (`bash scripts/get-zig.sh`), the wlroots/wayland dev packages,
  `/tmp/kairo-protocols`, and `git config user.name/user.email`.
- `~/.ssh` (push access). Regenerate a key and have the owner re-add it.
Nothing in the project tree can survive this except tracked files; do not "fix"
it by committing toolchains or keys.

## Rules
- The compositor CAN run here, but only on the headless backend. DRM/KMS was
  verified once on the owner's laptop (Intel HD 5500, eDP-1 1366x768) via
  `scripts/drm-test.sh` from tty3 — see AGENT.md. Never claim hardware testing
  that did not happen, and never claim a feature works from compilation alone.
- `zig fmt` before committing; CI enforces `zig fmt --check`.
- Settings/config/theme/CLI code must keep `zig build test` green.
- Never overwrite user config without a timestamped backup; use `core/config.zig` save path.
