# Contributing

## Ground rules

- Never claim a feature works without running it. Say which command you ran.
- Keep pure logic (`src/wm/`) free of I/O so it stays unit-testable.
- Preserve user data. New writes go through `config.saveFile` (atomic + backup),
  never straight to a user's file.
- Small commits with a scoped message, for example
  `feat(settings): reject foreign Host headers`.

## Setup

```sh
sudo pacman -S zig rofi        # or: pacman -S zig on any Arch install
zig build
zig build test
zig fmt src build.zig
```

Development settings UI:

```sh
bash scripts/preview.sh        # serves on $PORT, default 3000
```

## Adding a configuration key

1. Add the field with a default in `src/core/config.zig`.
2. Add a validation rule with a message naming the key path.
3. Add a test in `src/tests.zig` covering the valid and invalid case.
4. Add a control in `data/ui/index.html` with `data-bind="section.key"`.
5. Document it in `docs/CONFIGURATION.md`.

Unknown keys in the file are preserved by `mergeJson`, so old configs keep
working when you add fields.

## Adding a layout

1. Implement the geometry branch in `src/wm/layout.zig`.
2. Add the name to `Kind.parse`, `Kind.name`, and the `.next()` cycle.
3. Add it to `layout_names` in `src/wm/defaults.zig` and the UI `<select>`.
4. Extend the geometry test so the new kind is checked for containment,
   non-overlap and exact window count.

## Adding a theme

Drop `data/themes/<slug>.json` with the fields in `src/core/theme.zig`. No code
change is needed; `kairo theme list` and the settings UI pick it up.

## Compositor work

Read `ROADMAP.md` first. The compositor must be built with
`zig build -Dcompositor` on a machine with wlroots 0.19 headers, and any change
needs a headless smoke run before it is described as working.

## Pull requests

- One concern per PR.
- Include the exact commands you ran and their result.
- Update `CHANGELOG.md` under an Unreleased heading.
- Do not reformat unrelated files.
