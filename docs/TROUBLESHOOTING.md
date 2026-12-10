# Troubleshooting

## `kairo: command not found`

`/usr/local/bin` may not be on your `PATH`, or the install was user-local with
`PREFIX=$HOME/.local`. Check `kairo info` from the install prefix and add it to
your shell profile.

## Settings page is blank or shows "Cannot reach the Kairo settings service"

- The service prints the URL it is serving on. Open exactly that URL.
- The service binds localhost only. If you go through a reverse proxy, set
  `KAIRO_ALLOWED_HOSTS` to the proxy hostname, otherwise the request is rejected
  with `403 forbidden host` by design.
- Reload the page after restarting `kairo settings`.

## `config validate` lists problems

Each line names the key. Fix or delete the key, or restore a backup:

```sh
ls ~/.config/kairo/backups/
cp ~/.config/kairo/backups/config-<stamp>.json ~/.config/kairo/config.json
```

The loader falls back to defaults when `config.json` is missing, but a
malformed JSON file is an error rather than being silently discarded.

## Shortcut does nothing

- Validation rejects duplicate chords; run `kairo config validate`.
- Keys use XKB names (`Return`, not `Enter`; `minus`, not `-`).
- Run `kairo ctl reload` to ask a running compositor to re-read the file.

## Theme changes do not appear in Rofi

`kairo theme apply <name>` writes `~/.config/kairo/theme/rofi.rasi`. Launch with
`kairo launcher`, which passes `-theme` explicitly, or add
`-theme "~/.config/kairo/theme/rofi.rasi"` to your own Rofi invocation.

## GTK applications ignore the palette

Applications need `GTK_THEME` or an `@import` of
`~/.config/kairo/theme/gtk.css` in `~/.config/gtk-3.0/gtk.css`. Kairo writes the
palette but does not take over other applications' config files.

## `doctor` warns that `kairo-compositor` is missing

The compositor is opt-in: `zig build -Dcompositor-bin`. It needs wlroots headers
and generated Wayland protocol headers (`scripts/gen-protocols.sh`). Everything
else works without it; see `ROADMAP.md`.

## Compositor build fails with `xdg-shell-protocol.h` not found

Some distributions do not ship the generated wlroots protocol headers. Run
`bash scripts/gen-protocols.sh /tmp/kairo-protocols` (or pass `-Dprotocol-headers=DIR`)
before building.

## `wl_shm` or the Wayland socket is missing at runtime

libwayland needs a writable `XDG_RUNTIME_DIR`. In containers it is often set but
not writable; the compositor falls back to `/tmp/kairo-runtime-<uid>`.

## High memory or disk use after building

Zig caches builds in `.zig-cache`. Point it elsewhere:

```sh
export ZIG_LOCAL_CACHE_DIR=/tmp/kairo-zig-cache
```

`scripts/preview.sh` already does this.

## Reporting a bug

Include the output of:

```sh
kairo info
kairo doctor --json
kairo config validate
```
