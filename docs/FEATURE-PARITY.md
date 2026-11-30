# MangoWM feature parity — live checklist

Status legend: **planned** -> **implemented** (code exists) -> **tested**
(unit/integration tests exist) -> **verified** (green CI: build, clippy,
tests, headless smoke run). This file is updated with every milestone commit
and never claims more than CI has proven.

| # | Feature (MangoWM) | Kairo crate(s) | Status |
| --- | --- | --- | --- |
| 1 | Tile / master-stack layout | kairo-layout | planned |
| 2 | center_tile / right_tile / vertical_tile | kairo-layout | planned |
| 3 | Scroller + vertical scroller | kairo-layout | planned |
| 4 | Monocle | kairo-layout | planned |
| 5 | Dwindle | kairo-layout | planned |
| 6 | Grid + vertical grid | kairo-layout | planned |
| 7 | Deck + vertical deck | kairo-layout | planned |
| 8 | Fair + vertical fair | kairo-layout | planned |
| 9 | Independent per-tag layouts | kairo-tags | planned |
| 10 | 9 tags, multi-monitor visibility | kairo-tags | planned |
| 11 | Floating windows | kairo-window | planned |
| 12 | Window groups | kairo-window | planned |
| 13 | Window swallowing | kairo-window | planned |
| 14 | Scratchpads (named, sway-style) | kairo-window + compositor | planned |
| 15 | Minimize / maximize | kairo-window | planned |
| 16 | Fullscreen + fake fullscreen | kairo-window | planned |
| 17 | Global / overlay windows | kairo-window | planned |
| 18 | Window rules (app_id/title regex) | kairo-window + kairo-config | planned |
| 19 | Keyboard + mouse bindings | kairo-input | planned |
| 20 | Multi-monitor + dynamic outputs | kairo-compositor | planned |
| 21 | XWayland compatibility | kairo-compositor | planned |
| 22 | IPC + scripting (get/watch) | kairo-ipc + kairoctl | planned |
| 23 | Hot-reload configuration | kairo-config | planned |
| 24 | MangoWM config migration | kairo-config | planned |
| 25 | Input method (text-input) | kairo-compositor | planned |
| 26 | Application switching | kairo-window + foreign-toplevel | planned |
| 27 | Animations (slide/zoom/fade) | kairo-anim | planned |
| 28 | Borders, gaps, corner radius | kairo-render | planned |
| 29 | Shadows | kairo-render | planned |
| 30 | Opacity | kairo-render | planned |
| 31 | Blur (where supported) | kairo-render | planned (experimental, off by default) |
| 32 | Damage tracking / idle 0% CPU | kairo-render + compositor | planned |
| 33 | Rofi launcher integration | config + compositor | planned |
| 34 | Status-bar (layer-shell) support | kairo-compositor | planned |
| 35 | Label-jump window overview | kairo-tags | planned |
| 36 | Tag overview (non-empty tags) | kairo-tags | planned |
| 37 | Notifications via layer shell | compositor + docs | planned |
| 38 | Screenshot support | compositor (screencopy) | planned |
| 39 | Arch install (PKGBUILD) + scripts | packaging/ + install.sh | planned |
| 40 | CI: fmt, clippy, build, test, smoke | .github/workflows | planned |

Verification notes are appended per milestone in the commit history; the
table above is the single source of truth for what is actually done.
