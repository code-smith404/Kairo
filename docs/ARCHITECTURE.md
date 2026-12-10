# Architecture

## Shape

Kairo is a set of small programs sharing one library. Nothing in the shell
depends on a browser engine or a desktop toolkit.

```
                 ~/.config/kairo/config.json
                            │
             ┌──────────────┼───────────────┐
             │              │               │
        kairo CLI     settings service   kairo-compositor
             │              │               │
             └──── unix socket (JSON) ───────┘
                            │
                   bar / notify / lock (next)
```

## Modules

- `src/core/config.zig` — typed `Config`, JSON parse/serialise, validation,
  atomic save, backups, unknown-key preservation.
- `src/core/theme.zig` — palettes plus Rofi and GTK generators.
- `src/core/paths.zig` — XDG resolution, private runtime directory.
- `src/core/ipc.zig` — framed JSON requests, request/response client, listener.
- `src/wm/layout.zig` — pure geometry. Every tiling layout partitions the inner
  area exactly; scroller deliberately extends past the right edge.
- `src/wm/tags.zig` — bitmask workspaces with sequential navigation.
- `src/wm/keys.zig` — modifier/keysym parsing, action table, duplicate search.
- `src/wm/rules.zig` — glob matching for app_id/title, last rule wins.
- `src/settings/server.zig` — loopback HTTP service, host allowlist, JSON API.
- `src/main.zig` — CLI dispatch and diagnostics.

## Design rules

1. **Pure logic is separated from I/O.** Layout and tag maths take plain values
   and are unit-tested without a display server.
2. **The user's file is the source of truth.** Defaults are compile-time; the
   document on disk is merged over them. Sections this build does not know are
   carried through unchanged.
3. **Writes are atomic and reversible.** Temp file → fsync → rename, with a
   timestamped backup first.
4. **Failure is reported, not hidden.** Validation returns every problem with
   the key path so the UI and CLI can show them all at once.
5. **No background polling** until a component needs it; the settings service is
   request-driven.

## Settings service security

It binds `127.0.0.1` only, rejects unexpected `Host` headers (DNS rebinding),
requires `Content-Type: application/json` for writes, sends a strict CSP and
`no-store`, and never writes outside the Kairo config directory.

## Threading

The service handles one request per connection synchronously, which is
sufficient for a single-user settings UI and keeps the code allocation-simple.
The compositor is a single-threaded Wayland event loop: wlroots backend and
renderer, xdg-shell toplevels, keyboard focus, tiling through `kairo.layout`, and
the control socket registered as a `wl_event_loop` fd so IPC is served without a
second thread.

## Testing

```sh
zig build test
```

Covers layout geometry (containment and pairwise overlap for 0–9 windows across
layouts), tag state transitions, keybinding synonyms and duplicate detection,
glob rules, config round-trip, validation messages, backup/atomic-save/
unknown-key preservation, theme generation, colour contrast, and IPC framing.
