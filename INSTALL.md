# Installing Kairo

Kairo targets Arch Linux. The compositor is an opt-in build that needs wlroots
headers; the CLI and settings service build with Zig alone.

## Quick start

```sh
git clone https://github.com/code-smith404/kairo
cd kairo
./scripts/install.sh --dry-run
./scripts/install.sh
```

The script:

1. Verifies `/etc/arch-release` and `pacman`.
2. Installs missing runtime packages (wayland, xkbcommon, pixman, cairo, pango,
   pam, rofi, foot, grim, slurp, swaybg, pipewire, wireplumber, brightnessctl,
   wl-clipboard, network-manager-applet).
3. Fetches a compatible Zig 0.14.x toolchain with `scripts/get-zig.sh` (Arch's
   `zig` package tracks the newest release and may be too new), then builds with
   `zig build -Doptimize=ReleaseSafe`. The compositor is skipped by default
   because it is still work in progress; set `KAIRO_BUILD_COMPOSITOR=1` to try
   building it when wlroots headers are present. A compositor build failure is
   reported and does not abort the rest of the install.
4. Backs up `~/.config/kairo` to `~/.config/kairo/backups/pre-install-<stamp>`.
5. Installs binaries to `/usr/local/bin` and data to `/usr/local/share/kairo`.
   The display-manager session file is only installed when a compositor binary
   was actually built, because there is no usable Kairo session until then.
6. Writes a default `config.json` **only if none exists**, then generates the
   Rofi and GTK palettes under `~/.config/kairo/theme/`. An existing config is
   kept, and its theme is preserved (`kairo theme sync` regenerates the palettes
   without changing the selected theme).

## Manual build

```sh
sudo pacman -S --needed zig
zig build -Doptimize=ReleaseSafe
sudo install -Dm755 zig-out/bin/kairo /usr/local/bin/kairo
sudo install -Dm644 data/session/kairo.desktop /usr/local/share/wayland-sessions/kairo.desktop
sudo cp -r data/ui data/themes /usr/local/share/kairo/
```

## First login

Log out, pick **Kairo** in your display manager, log in, then run:

```sh
kairo doctor
```

## Upgrade

```sh
cd kairo && git pull
./scripts/install.sh
```

Existing configuration is preserved. New keys take their defaults because the
loader merges over built-in defaults rather than replacing the document.

## Roll back

Backups are written before every save and before install:

```sh
ls ~/.config/kairo/backups/
cp ~/.config/kairo/backups/config-<stamp>.json ~/.config/kairo/config.json
kairo config validate
```

To roll back the binaries, install the previous release tag:

```sh
git checkout v0.1.0 && ./scripts/install.sh
```

## Uninstall

```sh
./scripts/install.sh --uninstall
```

Binaries and shared data are removed; `~/.config/kairo` is deliberately kept.
Delete it yourself with `rm -rf ~/.config/kairo` once you are sure.

## Without root

`PREFIX=$HOME/.local ./scripts/install.sh` installs user-locally. Ensure
`$HOME/.local/bin` is on `PATH`.
