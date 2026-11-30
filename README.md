# Kairo

Kairo is a lightweight, powerful Wayland desktop environment written in Rust —
a native re-implementation of the MangoWM feature set on top of the
[Smithay](https://github.com/Smithay/smithay) compositor library.

It is designed for old Intel and AMD hardware: damage-tracked rendering, no
busy loops, a single TOML configuration file, scriptable IPC, and no forced
background services.

## Highlights

- **Tags, not workspaces** — 9 tags, each with its own independent layout state
- **Layouts** — master-stack (tile / center / right / vertical), scroller,
  vertical scroller, monocle, dwindle, grid, vertical grid, deck, fair
- **Rich window states** — floating, fullscreen, fake fullscreen, maximize,
  minimize, global (sticky), overlay, window groups, swallowing
- **Scratchpads** — sway-style toggleable named scratchpads
- **Smooth animations** — slide / zoom / fade for open, close, move and tag
  transitions, configurable per action
- **Window effects** — borders, gaps, corner radius, shadows, opacity
- **Full IPC** — every action scriptable over a Unix socket via `kairoctl`
  (`get` queries and `watch` event streams, mmsg-style)
- **Hot-reload configuration** — TOML config reloads live, no restart
- **XWayland** — X11 applications inside the same window model
- **Rofi integration** — rofi is the default launcher binding

## Status

Under active development on the `rust-rewrite` branch. Feature status is
tracked honestly in [docs/FEATURE-PARITY.md](docs/FEATURE-PARITY.md) — a
feature is only marked verified once it builds, passes tests and clears CI.
Architecture: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Requirements

- Linux with a GPU driver (Intel, AMD, NVIDIA) or software rendering
- `seatd` or `systemd-logind` for session management
- Optional: `rofi` (launcher), any layer-shell status bar (e.g. `waybar`),
  Xorg server utilities for XWayland

## Build and run

```bash
git clone https://github.com/code-smith404/Kairo
cd Kairo
cargo build --release
./target/release/kairo            # start Kairo from a TTY (logind/seatd session)
./target/release/kairo --winit    # run as a nested window (development)
./target/release/kairoctl help    # script a running compositor
```

Arch Linux packages and full installation instructions: see
[INSTALL.md](INSTALL.md) and [packaging/arch](packaging/arch).

## License

MIT — see [LICENSE](LICENSE).
