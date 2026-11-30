# Roadmap

Ordered by the rewrite execution plan. Items move to
`docs/FEATURE-PARITY.md` statuses as they land.

## Phase 1 — foundation (current)
- [ ] Workspace + pure-logic crates: common, layout, window, config, tags,
      input, anim, render, ipc — with exhaustive unit tests.
- [ ] CI: fmt, clippy -D warnings, build, tests on every push.

## Phase 2 — compositor core
- [ ] Smithay 0.7 state, winit backend (dev/CI) and udev/logind backend
      (real sessions), output hotplug and per-output tag binding.
- [ ] Window mapping/unmapping, rules application, focus handling.
- [ ] Rendering: FramePlan -> Smithay elements, damage tracking, animations.

## Phase 3 — desktop integration
- [ ] IPC server + kairoctl (get/watch/run/reload), rofi launcher binding.
- [ ] Layer-shell (bars, notifications), foreign-toplevel app switching,
      text-input IME, gamma/idle/screencopy protocols.
- [ ] XWayland: managed X11 surfaces + unmanaged overrides.

## Phase 4 — packaging and release
- [ ] install.sh / uninstall.sh with dependency checks, Arch PKGBUILD.
- [ ] INSTALL.md, USAGE.md (keybinds/config/IPC reference), PERFORMANCE.md.
- [ ] CI release builds with artifacts; parity checklist marked verified;
      PR `rust-rewrite` -> `main` for review.

## Later
- [ ] Blur (scenefx-equivalent) behind a feature flag.
- [ ] Draggable tag overview, GNOME-style app switcher polish.
- [ ] Config editor tooling on top of IPC.
