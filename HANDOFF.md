# Handoff prompt

Copy everything below the line into a new session with another AI.

---

You are continuing work on **Kairo**, a lightweight Wayland desktop environment
for Arch Linux written in Zig. The repository is `github.com/code-smith404/Kairo`
(branch `main`, capital K in the URL). Read `AGENTS.md`, `ROADMAP.md` and
`docs/ARCHITECTURE.md` first — they carry decisions that are easy to undo by
accident.

## Ground rules that matter

- **Never claim a feature works unless you have run it.** This project's whole
  credibility rests on that. If you cannot test something here, say so and say
  how the user can try it.
- Do not create a second repository or rewrite history.
- Back up user configuration before overwriting it (the config layer already does
  this; do not bypass it).
- Small commits with real messages. Push only when asked.
- Do not put build output in the tree: use
  `ZIG_LOCAL_CACHE_DIR=/tmp/kairo-zig-cache` and `--prefix /tmp/kairo-build`.

## Current state (accurate as of this handoff)

What exists and is tested:

- `src/core/` — configuration (typed defaults, JSON merge preserving unknown
  sections, validation, atomic write, 5 timestamped backups), themes (3 built-in
  + JSON, Rofi `.rasi` and GTK CSS generation), paths, IPC, utilities.
- `src/wm/` — seven tiling layouts (tile, monocle, dwindle, grid, deck, fair,
  scroller), workspace tags, keybinding parser, window rules, 45 default binds.
- `src/settings/` + `data/ui/` — loopback HTTP settings service with a Host
  allowlist, and a plain HTML/CSS/JS UI (appearance with live preview, bar,
  layout, shortcut recorder, notifications, raw JSON editor, about).
- `src/main.zig` — CLI: `session`, `doctor`, `config`, `theme`, `settings`,
  `launcher`, `ctl`, `ipc-serve`, `info`.
- `src/compositor/` — a real wlroots compositor: backend, renderer, `wl_shm`,
  xdg-shell toplevels, keyboard focus and bindings, pointer with hit testing and
  click-to-focus, tiling, per-workspace views, control socket on the Wayland
  event loop. `shim.c` exists because translate-c flattens wlroots' anonymous C
  unions — keep using it rather than fighting translate-c.
- Tests: 16 unit tests (`zig build test`) and 25 headless compositor checks
  (`bash scripts/smoke-test.sh`).

Known limits, stated plainly:

- The compositor has **only ever run headless** on wlroots 0.15. It has never
  run on DRM/KMS hardware. It is an opt-in build (`-Dcompositor-bin`).
- No bar, notification daemon, locker, screenshot tool, floating windows,
  fullscreen, window decorations, popups, or XWayland.
- `kairo screenshot` and `kairo lock` exit with an explanation by design.
- The Arch installer has never been executed on Arch (syntax-checked only).

## Environment notes

- Zig 0.14.x is required. `scripts/get-zig.sh` fetches a pinned toolchain; the
  system `zig` on Arch may be a newer series and will not build this.
- The compositor needs generated Wayland protocol headers:
  `bash scripts/gen-protocols.sh /tmp/kairo-protocols`.
- `XDG_RUNTIME_DIR` may be set but unwritable in containers; the compositor
  falls back to `/tmp/kairo-runtime-<uid>`.
- Building needs wlroots, wayland-server, xkbcommon and pixman headers.

## Verify before you change anything

```sh
export ZIG_LOCAL_CACHE_DIR=/tmp/kairo-zig-cache
zig build --prefix /tmp/kairo-build
zig build test --cache-dir /tmp/kairo-zig-cache
bash scripts/smoke-test.sh        # expect "25 passed, 0 failed"
```

If those fail before you touch anything, fix that first and say so.

## The next milestone

Work in this order, because each step unblocks the one after:

1. **layer-shell** — `wlr_layer_shell_v1`, anchored surfaces on top/bottom,
   exclusive zones. This is what the bar needs.
2. **The bar** — a layer-shell client showing workspaces, window title, clock,
   and battery/audio/network state from small readers. Keep it a separate
   process so a crash does not take down the session.
3. **Floating layer, fullscreen, and pointer resize/move grabs** — the
   `toggle_float`, `fullscreen` and `resize` binding actions currently only log
   that they are unimplemented; make them real.
4. **Notification daemon** over D-Bus (`org.freedesktop.Notifications`).
5. **Screencopy, then the lock protocol**, then wire `kairo screenshot` and
   `kairo lock` to them instead of the "not available" path.
6. **A DRM/KMS run on real hardware**, and only then the session entry in the
   installer (currently skipped on purpose when no compositor is built).

Extend `scripts/smoke-test.sh` with a check for each behaviour you add — a
feature without a check in that script does not count as done here.

## Working style the user expects

Short, concrete updates. Say what you are about to do, do it, then report what
the result actually showed. Do not re-read files you already know, do not
re-plan work that is already planned, and finish the current step before
starting the next. When something is untested, say "untested" rather than
softening it.
