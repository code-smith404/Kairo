# Kairo architecture

Kairo is a Cargo workspace. Pure-logic crates carry no compositor
dependencies and are exhaustively unit-tested; only the final
`kairo-compositor` binary links Smithay and talks to hardware.

## Workspace layout

```
crates/
  kairo-common/      shared types: ids, geometry, colors, layout kinds, directions
  kairo-config/      TOML config, defaults, validation, hot-reload watcher,
                     MangoWM INI migration
  kairo-layout/      layout engine: tile (+center/right/vertical), scroller
                     (h/v), monocle, dwindle, grid (h/v), deck (h/v), fair (h/v)
  kairo-window/      window model: states, floating, groups, swallowing,
                     window rules engine, focus cycling
  kairo-tags/        tag manager: 9 tags, per-output visibility, per-tag layout
                     state, tag overview + jump-label allocation
  kairo-input/       keybind/mouse parsing, config-to-action mapping, defaults
  kairo-anim/        tween engine: easings, springs, injectable clock
  kairo-render/      pure render planning: tiles -> rects/borders/effects and
                     damage tracking (no GPU code, fully tested)
  kairo-ipc/         JSON-over-unix-socket server (tokio) + kairoctl client
  kairo-compositor/  the binary: Smithay state, winit + udev backends,
                     outputs, input, rendering, XWayland, protocols, IPC glue
```

## Dependency rule

```
kairo-compositor -> {everything}
kairo-ipc        -> kairo-common, kairo-config, kairo-input   (tokio lives only here)
kairo-tags       -> kairo-common, kairo-layout
kairo-window     -> kairo-common
kairo-layout     -> kairo-common
kairo-render     -> kairo-common
kairo-input      -> kairo-common
kairo-config     -> kairo-common
kairo-anim       -> (nothing)
kairo-common     -> (nothing)
```

## Runtime data flow

```
input device -> Smithay input events -> kairo-input binding table
  -> Action -> kairo-tags / kairo-window state machines
  -> kairo-layout arrange() -> tiles (WindowId, Rect)
  -> kairo-anim interpolates positions per frame
  -> kairo-render plan (background, window rects, borders, effects)
  -> Smithay renderer elements -> GPU (damage-tracked)

config file (TOML, mtime-polled) -> kairo-config -> live reload of every table
external clients -> unix socket -> kairo-ipc -> Action dispatch (calloop channel)
X11 clients -> Smithay XWayland -> same window model as Wayland clients
```

## Design principles

1. **Smithay as foundation, not framework fight.** Smithay provides protocol
   handling, backends and rendering primitives; Kairo owns all window
   management logic in plain, testable Rust.
2. **Minimal dependencies.** serde + toml (config), regex (rule matching for
   MangoWM migration fidelity), tokio (IPC only), tracing (logging),
   thiserror (errors), smithay (compositor foundation). No clap, no notify,
   no async in the logic crates.
3. **No placeholders.** Every committed feature has an implementation and,
   wherever logic permits, tests. Hardware-dependent behavior is validated by
   CI smoke runs and otherwise documented as a limitation.
4. **Idle = zero CPU.** The render loop is damage- and animation-driven; with
   no damage and no running animation, nothing redraws and no timers fire.
5. **One TOML file.** Keybinds, layouts, rules, scratchpads, effects,
   autostart — one config with sane defaults, hot-reloaded.

## Rendering and effects

- Layouts produce target rectangles; `kairo-anim` interpolates between current
  and target each frame (slide/zoom/fade, per-action durations from config).
- The frame is a `FramePlan` of solid-color rects: window surfaces, borders,
  corner-radius and shadow metadata. The compositor maps plans onto Smithay
  render elements with the GLES2 renderer and `DamageTrackedRenderer`, so only
  changed regions are repainted.
- Blur is experimental and off by default (battery + old-GPU safety); when
  enabled it is applied only where the renderer supports it.

## XWayland

Smithay's XWayland integration hosts X11 surfaces inside the same window
model: layouts, rules, states and animations apply uniformly.

## Protocols

xdg-shell, xdg-decoration, layer-shell (status bars, launchers), fractional
scale, viewport, idle + idle-inhibit + idle-notify, gamma control, foreign
toplevel (application switching and bars), virtual keyboard, input method,
text-input (IME), security context, single-pixel buffer, content type,
screencopy (screenshots).

## Error handling and recovery

- All fallible subsystems return typed errors (`thiserror`), logged with
  `tracing`; the compositor never panics on client misbehavior.
- Config hot-reload applies atomically; on invalid config the running config
  stays active and the validation warnings are reported over IPC and logs.
- A watchdog is unnecessary: the render loop is event-driven (calloop), and a
  frozen client cannot block the compositor.
