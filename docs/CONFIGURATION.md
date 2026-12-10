# Configuration reference

Path: `${XDG_CONFIG_HOME:-~/.config}/kairo/config.json`
Format: JSON. Unknown top-level sections are preserved on save, so a newer
Kairo can add sections without an older one erasing them.

Validate at any time:

```sh
kairo config validate   # prints each problem, exits non-zero
kairo config defaults   # print the full default document
```

Every save is atomic (temporary file + rename) and the previous file is copied
to `backups/config-<milliseconds>.json`. The five newest backups are kept.

## Top level

| Key | Type | Default | Notes |
| --- | --- | --- | --- |
| `version` | integer | `1` | Must match the schema this build supports. |
| `general` | object | see below | |
| `appearance` | object | | |
| `bar` | object | | |
| `layout` | object | | |
| `workspaces` | object | | |
| `keys` | array | built-in shortcuts | Replaces the default set wholesale. |
| `rules` | array | `[]` | |
| `notifications` | object | | |

## general

| Key | Type | Default |
| --- | --- | --- |
| `terminal` | string | `"foot"` |
| `launcher` | string | `"rofi -show drun"` |
| `file_manager` | string | `"thunar"` |
| `startup` | array of strings | `[]` |
| `focus_follows_mouse` | boolean | `false` |
| `repeat_delay_ms` | integer | `40` |
| `repeat_rate` | integer | `25` |

## appearance

| Key | Type | Default | Range |
| --- | --- | --- | --- |
| `theme` | slug | `"kairo-ink"` | `a-z0-9-_` |
| `accent` | hex | `"#7aa2f7"` | `#rgb` or `#rrggbb` |
| `background` | hex | `"#0e1116"` | |
| `foreground` | hex | `"#e6e8ef"` | |
| `font` | string | `"Inter 10"` | |
| `gaps` | integer | `8` | 0–64 |
| `border_width` | integer | `2` | 0–16 |
| `corner_radius` | integer | `8` | 0–32 |
| `animations` | boolean | `false` | |
| `animation_ms` | integer | `140` | ≤ 2000 |

## bar

| Key | Type | Default |
| --- | --- | --- |
| `enabled` | boolean | `true` |
| `position` | `top` \| `bottom` | `"top"` |
| `height` | integer 16–80 | `30` |
| `background`, `foreground` | hex | `"#12151c"`, `"#e6e8ef"` |
| `modules_left` | array | `["workspaces","title"]` |
| `modules_center` | array | `["clock"]` |
| `modules_right` | array | `["audio","network","battery","tray"]` |
| `clock_format` | strftime string | `"%H:%M"` |
| `battery_warn` | integer | `15` |
| `show_percentage` | boolean | `false` |

Known modules: `workspaces`, `title`, `clock`, `audio`, `network`, `battery`,
`tray`, `cpu`, `memory`, `launcher`.

## layout

| Key | Type | Default |
| --- | --- | --- |
| `default` | `tile`\|`monocle`\|`dwindle`\|`grid`\|`deck`\|`fair`\|`scroller` | `"tile"` |
| `main_factor` | float 0.05–0.95 | `0.6` |
| `master_count` | integer ≤ 16 | `1` |
| `main_position` | `left`\|`right`\|`top`\|`bottom` | `"left"` |
| `gaps_inner` | integer 0–64 | `8` |
| `gaps_outer` | integer 0–64 | `8` |
| `smart_gaps` | boolean | `true` |

## workspaces

| Key | Type | Default |
| --- | --- | --- |
| `count` | integer 1–32 | `9` |
| `names` | array of strings | `["1" … "9"]` |
| `remember_focus` | boolean | `true` |

## keys

Each entry: `{ "mods": "super+shift", "key": "e", "action": "quit", "arg": null }`.

Modifiers: `super` (alias `mod4`, `logo`, `win`), `ctrl`, `alt` (`mod1`),
`shift`, or empty/`none`. Separator may be `+` or `,`.

Keys: an XKB keysym name (`Return`, `space`, `Left`, `XF86AudioMute`) or a raw
code such as `code:24`.

Actions: `spawn`, `close`, `quit`, `reload`, `workspace`, `movetoworkspace`,
`nextworkspace`, `prevworkspace`, `togglelayout`, `layout`, `focusnext`,
`focusprev`, `movenext`, `moveprev`, `fullscreen`, `togglefloat`, `togglebar`,
`togglegaps`, `resize`, `screenshot`, `lock`, `launcher`, `volumeup`,
`volumedown`, `mute`, `brightnessup`, `brightnessdown`.

`spawn`, `workspace`, `movetoworkspace`, `layout` and `resize` require `arg`.
Duplicate chords are rejected by validation.

## rules

```json
{ "app_id": "pavucontrol", "title": null, "float": true, "workspace": 4, "fullscreen": false }
```

`app_id` and `title` accept `*` and `?` globs. The last matching rule wins.

## notifications

| Key | Type | Default |
| --- | --- | --- |
| `enabled` | boolean | `true` |
| `timeout_ms` | integer 500–60000 | `6000` |
| `max_visible` | integer 1–10 | `3` |
| `position` | `top-right`\|`top-left`\|`top-center`\|`bottom-right`\|`bottom-left` | `"top-right"` |
| `do_not_disturb` | boolean | `false` |

## Themes

Built-in: `kairo-ink`, `kairo-ember`, `kairo-paper`. A file at
`$KAIRO_DATA_DIR/themes/<name>.json` overrides or adds one. Applying a theme
writes `~/.config/kairo/theme/rofi.rasi` and `gtk.css`; it does not edit any
other program's files.
