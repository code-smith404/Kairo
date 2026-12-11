# Kairo

<p align="center"><img src="assets/kairo-logo.svg" alt="Kairo logo — a luminous purple glass prism on black" width="180"></p>

A lightweight Wayland desktop environment for Arch Linux, written in Zig.

Kairo is being built as one small set of programs instead of a stack of
frameworks: a Zig command-line tool, a settings service, and a wlroots compositor
that already tiles windows headlessly. It targets older hardware, so the core
does no polling in the background and the settings UI is plain HTML, CSS and
JavaScript served from localhost — no Electron, no bundled browser.

## What works today

| Area | Status | Verified by |
| --- | --- | --- |
| Configuration engine (typed defaults, validation, atomic writes, timestamped backups, unknown-key preservation) | Working | 16 unit tests |
| Tiling layouts: tile, monocle, dwindle, grid, deck, fair, scroller | Working | unit tests for geometry and overlap |
| Workspaces/tags, sequential navigation, move-window-to-workspace | Working | unit tests |
| Keybinding parser (Super/Ctrl/Alt/Shift, keysym or `code:N`, duplicate detection, action aliases) | Working | unit tests |
| Window rules (glob app_id/title) | Working | unit tests |
| Themes: 3 built-in + JSON themes, Rofi and GTK palette generation | Working | unit tests + CLI run |
| Settings service and UI (13 screens' worth of controls, live preview, raw JSON editor) | Working | HTTP checks; see "Not verified" |
| CLI: `doctor`, `config`, `theme`, `ctl`, `ipc-serve`, `session --dry-run` | Working | CLI smoke runs |
| IPC control socket (line-delimited JSON) | Working | live request/response run |
| Installer / uninstaller for Arch | Written | shell syntax check only |
| Compositor core: wlroots backend, outputs, xdg-shell toplevels, keyboard and pointer input, click-to-focus, tiling, workspaces, window reordering, control socket | Working on headless and DRM/KMS | `scripts/smoke-test.sh` (63/63), `scripts/drm-test.sh` (21/21) |
| Bar (`kairo-bar`): layer-shell client, workspaces, title, clock, battery/network/audio, built-in bitmap font | Working headless | `scripts/smoke-test.sh` bar checks |
| Screenshot (`kairo screenshot`, wlr-screencopy, PNG) | Working, format-aware | smoke + DRM suite pixel checks |
| Notification daemon, locker, XWayland | **Not implemented** — `kairo lock` exits with an explanation | — |

Nothing above claims more than it has been run through. The compositor has now
run on real DRM/KMS hardware on one machine (Intel HD 5500 iGPU, 1366x768 eDP
panel): it set the mode, tiled a real client, hit-tested real pointer input and
captured the panel through screencopy, 21/21 checks (`scripts/drm-test.sh`).
It still has no damage tracking, notifications, locker or multi-monitor
support, so it is not a complete desktop yet. It is an opt-in build
(`-Dcompositor-bin`) so the default build stays free of system library
dependencies. See [ROADMAP.md](ROADMAP.md).

## Requirements

- Arch Linux (installer) or any Linux with Zig 0.14 for development
- Zig 0.14.x (the installer fetches one if your `zig` is a different series)
- Rofi (launcher), optional: foot, grim, slurp, swaybg, wl-clipboard

## Build

```sh
zig build              # builds zig-out/bin/kairo
zig build test         # unit tests
zig build run -- info  # run from the source tree
zig build -Dcompositor-bin  # additionally build kairo-compositor (needs wlroots)
```

The compositor is opt-in so the default build has no system library dependencies.
It also needs generated Wayland protocol headers:

```sh
bash scripts/gen-protocols.sh /tmp/kairo-protocols
zig build -Dcompositor-bin
bash scripts/smoke-test.sh    # boots it headless and checks tiling (17 checks)
```

See [docs/BUILD.md](docs/BUILD.md) for details.

The settings UI is read from `data/` when `KAIRO_DATA_DIR` points there, so no
install is needed for development:

```sh
export KAIRO_DATA_DIR="$PWD/data"
./zig-out/bin/kairo settings --port 3000
```

## Install

```sh
git clone https://github.com/code-smith404/kairo
cd kairo
./scripts/install.sh --dry-run   # see what will happen
./scripts/install.sh
```

The installer detects and installs packages, builds with `ReleaseSafe`, backs up
any existing `~/.config/kairo`, installs the session file to
`/usr/local/share/wayland-sessions/kairo.desktop`, and never overwrites a
configuration without a timestamped copy. See [INSTALL.md](INSTALL.md).

## First commands

```sh
kairo doctor          # environment and installation check
kairo info            # paths in use
kairo config validate # check ~/.config/kairo/config.json
kairo theme list
kairo theme apply kairo-ember
kairo settings --open
```

### Controlling a running compositor

```sh
kairo ctl ping
kairo ctl state                  # workspace, layout, window count, focus
kairo ctl workspace 3
kairo ctl layout monocle
kairo ctl pointer 640,360        # move the cursor (hover/focus follows)
kairo ctl pointer-state          # which window is under the cursor
kairo ctl click                  # left click at the cursor
kairo ctl move next              # reorder the focused window in the tiling
kairo ctl quit
```

## Layout

```
src/core/       config, themes, paths, IPC, utilities
src/wm/         layout, tags, keybindings, rules  (pure, unit-tested)
src/settings/   settings HTTP service
src/main.zig    CLI
data/           default themes, settings UI, session file
scripts/        install.sh, preview.sh
docs/           architecture, configuration, troubleshooting
```

## Documentation

- [INSTALL.md](INSTALL.md) — install, upgrade, roll back, uninstall
- [docs/BUILD.md](docs/BUILD.md) — building, including the opt-in compositor
- [docs/CI.md](docs/CI.md) — what CI covers, and what needs real hardware
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — module boundaries and data flow
- [docs/CONFIGURATION.md](docs/CONFIGURATION.md) — every configuration key
- [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)
- [ROADMAP.md](ROADMAP.md) — what is next, including the compositor
- [CHANGELOG.md](CHANGELOG.md)
- [CONTRIBUTING.md](CONTRIBUTING.md)

MIT licensed.
