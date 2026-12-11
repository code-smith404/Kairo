#!/usr/bin/env bash
# Kairo installer for Arch Linux.
#
#   ./scripts/install.sh            install
#   ./scripts/install.sh --dry-run  show what would happen
#   ./scripts/install.sh --uninstall
#
# Safe by design: existing user configuration is backed up with a timestamp
# before anything is written, and system files are only replaced on request.
set -euo pipefail

PREFIX="${PREFIX:-/usr/local}"
BIN_DIR="$PREFIX/bin"
SHARE_DIR="$PREFIX/share/kairo"
SESSION_DIR="$PREFIX/share/wayland-sessions"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/kairo"
STAMP="$(date +%Y%m%d-%H%M%S)"
DRY_RUN=0
MODE=install

PACKAGES=(
  wayland libxkbcommon pixman cairo pango pam
  rofi foot grim slurp swaybg
  pipewire wireplumber brightnessctl network-manager-applet
  wl-clipboard mako
)
BUILD_DEPS=(zig meson ninja wayland-protocols wlroots xorg-xwayland)

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --uninstall) MODE=uninstall ;;
    --help|-h)
      sed -n '2,12p' "$0"
      exit 0
      ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

say() { printf '\033[1;34m::\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '   would run: %s\n' "$*"
  else
    "$@"
  fi
}

require_arch() {
  [ -f /etc/arch-release ] || fail "Kairo targets Arch Linux; /etc/arch-release not found."
  command -v pacman >/dev/null || fail "pacman not found."
}

missing_packages() {
  local missing=()
  for pkg in "$@"; do
    pacman -Qq "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
  done
  printf '%s\n' "${missing[@]:-}"
}

install_deps() {
  local missing
  missing="$(missing_packages "${PACKAGES[@]}")"
  if [ -n "${missing// /}" ]; then
    say "Installing runtime packages: $missing"
    run sudo pacman -S --needed --noconfirm $missing
  else
    say "Runtime packages already present."
  fi

  if [ ! -x "$PREFIX/bin/kairo-compositor" ]; then
    local bmissing
    bmissing="$(missing_packages "${BUILD_DEPS[@]}")"
    if [ -n "${bmissing// /}" ]; then
      say "Build dependencies: $bmissing"
      run sudo pacman -S --needed --noconfirm $bmissing
    fi
  fi
}

build() {
  # Arch's zig package tracks the newest release; this project needs 0.14.x.
  # scripts/get-zig.sh fetches a compatible toolchain without touching the system.
  local zig_bin
  if zig_bin="$(bash scripts/get-zig.sh 2>/dev/null)" && [ -x "$zig_bin" ]; then
    :
  else
    fail "a Zig 0.14.x toolchain is required. Run scripts/get-zig.sh, or install zig 0.14."
  fi
  say "Building Kairo (Zig $("$zig_bin" version))"
  export ZIG_LOCAL_CACHE_DIR="${ZIG_LOCAL_CACHE_DIR:-/tmp/kairo-zig-cache}"
  run "$zig_bin" build -Doptimize=ReleaseSafe
  # The compositor is work in progress and does not build yet; skip it unless
  # a developer explicitly asks for it.
  if [ "${KAIRO_BUILD_COMPOSITOR:-0}" = "1" ]; then
    say "Compositor (experimental)"
    if "$zig_bin" build -Dcompositor-bin -Doptimize=ReleaseSafe 2>/tmp/kairo-compositor-build.log; then
      say "Compositor built."
    else
      warn "Compositor did not build. See /tmp/kairo-compositor-build.log."
    fi
  else
    say "Skipping compositor (work in progress)."
  fi
}

backup_config() {
  if [ -d "$CONFIG_DIR" ]; then
    local dest="$CONFIG_DIR/backups/pre-install-$STAMP"
    say "Backing up existing configuration to $dest"
    run mkdir -p "$dest"
    run cp -a "$CONFIG_DIR/." "$dest/" 2>/dev/null || true
  fi
}

install_files() {
  say "Installing to $PREFIX"
  run install -d "$BIN_DIR" "$SHARE_DIR" "$SESSION_DIR" "$SHARE_DIR/ui" "$SHARE_DIR/themes" "$SHARE_DIR/icons/hicolor/scalable/apps"
  run install -m 0755 zig-out/bin/kairo "$BIN_DIR/kairo"
  if [ -x zig-out/bin/kairo-compositor ]; then
    run install -m 0755 zig-out/bin/kairo-compositor "$BIN_DIR/kairo-compositor"
  fi
  run install -m 0644 data/ui/index.html data/ui/app.css data/ui/app.js \
    data/ui/favicon.svg data/ui/logo.svg "$SHARE_DIR/ui/"
  run install -m 0644 data/themes/*.json "$SHARE_DIR/themes/"
  run install -m 0644 assets/kairo-logo.svg "$SHARE_DIR/icons/hicolor/scalable/apps/kairo.svg"
  # The compositor cannot host a full session yet, so a display-manager entry
  # would only offer a login that leaves you on a bare screen. Install it only
  # when a compositor binary was actually built.
  if [ -x zig-out/bin/kairo-compositor ]; then
    run install -m 0644 data/session/kairo.desktop "$SESSION_DIR/kairo.desktop"
  else
    warn "Skipping the display-manager session entry (no compositor built)."
  fi
  run install -m 0644 docs/CONFIGURATION.md "$SHARE_DIR/CONFIGURATION.md" 2>/dev/null || true
}

seed_config() {
  if [ -f "$CONFIG_DIR/config.json" ]; then
    say "Keeping existing config.json (a backup was made)."
    say "Regenerating Rofi and GTK palettes from it, keeping your theme"
    run "$BIN_DIR/kairo" theme sync
  else
    say "Writing default configuration"
    run mkdir -p "$CONFIG_DIR"
    if [ "$DRY_RUN" -eq 0 ]; then
      "$BIN_DIR/kairo" config defaults > "$CONFIG_DIR/config.json"
      "$BIN_DIR/kairo" theme apply kairo-ink
    fi
  fi
}

post_install() {
  cat <<EOF

Kairo is installed.

  This installs the settings app and CLI. The compositor is not part of a
  normal install yet, so there is no "Kairo" session to log into.

  First run: kairo doctor
  Settings:  kairo settings --open
  Docs:      $SHARE_DIR/CONFIGURATION.md

  Config:    $CONFIG_DIR/config.json
  Backups:   $CONFIG_DIR/backups/

EOF
}

uninstall() {
  say "Removing Kairo binaries and data"
  run sudo rm -f "$BIN_DIR/kairo" "$BIN_DIR/kairo-compositor"
  run sudo rm -rf "$SHARE_DIR"
  run sudo rm -f "$SESSION_DIR/kairo.desktop"
  echo
  say "Your configuration was kept at $CONFIG_DIR"
  echo "   Remove it with: rm -rf $CONFIG_DIR"
}

main() {
  require_arch
  if [ "$MODE" = uninstall ]; then
    uninstall
    exit 0
  fi
  install_deps
  build
  backup_config
  install_files
  seed_config
  post_install
}

main "$@"
