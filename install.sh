#!/usr/bin/env bash
# Installer / updater / uninstaller for line-desktop-nix
# Works on NixOS and non-NixOS Linux (Ubuntu, Arch, CachyOS, Fedora, Mint, Debian, etc.)
#
# Quick install:
#   curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash
set -euo pipefail

DEFAULT_FLAKE_REF="github:Premkub06/line-desktop-nix"
FLAKE_REF="${FLAKE_REF:-$DEFAULT_FLAKE_REF}"
PREFIX="${LINE_DESKTOP_PREFIX:-$HOME/.local/share/line-desktop-nix}"

ACTION="install"
WITH_NIXGL=0
PURGE=0
ASSUME_YES=0
LOCAL_MODE=0
AUTO_GC=1

# Colors (only when stdout is a terminal)
if [ -t 1 ]; then
  C_BLUE='\033[1;34m'
  C_GREEN='\033[1;32m'
  C_YELLOW='\033[1;33m'
  C_RED='\033[1;31m'
  C_RESET='\033[0m'
else
  C_BLUE='' C_GREEN='' C_YELLOW='' C_RED='' C_RESET=''
fi

info()  { printf '%b[line-desktop]%b %s\n' "$C_BLUE" "$C_RESET" "$*"; }
ok()    { printf '%b[line-desktop]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn()  { printf '%b[line-desktop]%b %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
error() { printf '%b[line-desktop] ERROR:%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }

usage() {
  cat <<'EOF'
line-desktop-nix installer (NixOS & non-NixOS Linux)

Usage:
  install.sh [options]

Options:
  --update        Install or upgrade line-desktop to the latest version (default)
  --with-nixgl    Also install nixGL (Intel/AMD/NVIDIA) on non-NixOS Linux
  --local         Install from this local git clone instead of GitHub
  --clean         Clean build-time tools (MinGW/Python/fontTools) & old profile versions
  --no-gc         Skip automatic Nix store garbage collection after install/uninstall
  --uninstall     Remove line-desktop and its Start Menu shortcut (keeps chats)
  --purge         With --uninstall, also delete ~/.local/share/line-desktop-nix (chats/prefix)
  -y, --yes       Skip interactive confirmation prompts
  -h, --help      Show this help message

Examples:
  curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash
  curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash -s -- --with-nixgl
  curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash -s -- --clean
  curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash -s -- --uninstall
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --update)
      ACTION="install"
      shift
      ;;
    --with-nixgl)
      WITH_NIXGL=1
      shift
      ;;
    --local)
      LOCAL_MODE=1
      shift
      ;;
    --clean)
      ACTION="clean"
      shift
      ;;
    --no-gc)
      AUTO_GC=0
      shift
      ;;
    --uninstall)
      ACTION="uninstall"
      shift
      ;;
    --purge)
      PURGE=1
      shift
      ;;
    -y|--yes)
      ASSUME_YES=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      error "Unknown option: $1 (try --help)"
      exit 1
      ;;
  esac
done

# Sanity checks
if [ "$(uname -s)" != "Linux" ]; then
  error "line-desktop-nix only supports Linux."
  exit 1
fi

if [ "$(uname -m)" != "x86_64" ]; then
  error "line-desktop-nix currently supports x86_64-linux only (detected: $(uname -m))."
  exit 1
fi

if [ "$(id -u)" -eq 0 ]; then
  error "Do not run this script as root (avoid 'sudo')."
  echo "Run it as your normal user; sudo will be requested only if Nix setup needs it." >&2
  exit 1
fi

if [ "$LOCAL_MODE" -eq 1 ]; then
  if [ -z "${BASH_SOURCE[0]:-}" ] || [ ! -f "${BASH_SOURCE[0]}" ]; then
    error "--local requires running install.sh from a cloned repository directory."
    exit 1
  fi
  SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  if [ ! -f "$SCRIPT_DIR/flake.nix" ]; then
    error "No flake.nix found in $SCRIPT_DIR."
    exit 1
  fi
  FLAKE_REF="path:$SCRIPT_DIR"
fi

confirm() {
  local prompt="$1"
  if [ "$ASSUME_YES" -eq 1 ]; then
    return 0
  fi
  if [ -r /dev/tty ]; then
    local ans=""
    printf '%s [Y/n]: ' "$prompt" >/dev/tty
    read -r ans </dev/tty || true
    case "$ans" in
      ""|[Yy]|[Yy][Ee][Ss]) return 0 ;;
      *) return 1 ;;
    esac
  else
    error "Non-interactive terminal: re-run with --yes to confirm: $prompt"
    return 1
  fi
}

load_nix_env() {
  if [ -f /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh ]; then
    # shellcheck source=/dev/null
    . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
  elif [ -f "$HOME/.nix-profile/etc/profile.d/nix.sh" ]; then
    # shellcheck source=/dev/null
    . "$HOME/.nix-profile/etc/profile.d/nix.sh"
  fi
  if [ -d "$HOME/.nix-profile/bin" ] && [[ ":$PATH:" != *":$HOME/.nix-profile/bin:"* ]]; then
    export PATH="$HOME/.nix-profile/bin:$PATH"
  fi
}

nix_cmd() {
  nix --extra-experimental-features "nix-command flakes" "$@"
}

nix_profile_add() {
  if nix_cmd profile add --help >/dev/null 2>&1; then
    nix_cmd profile add "$@"
  else
    nix_cmd profile install "$@"
  fi
}

ensure_nix_daemon() {
  # On distros like Arch/CachyOS where Nix is installed via pacman, nix-daemon.socket
  # starts disabled, causing "opening lock file /nix/var/nix/db/big-lock: Permission denied".
  if [ -S /nix/var/nix/daemon-socket/socket ] || [ -w /nix/var/nix/db ]; then
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 \
    && systemctl list-unit-files nix-daemon.socket 2>/dev/null | grep -q 'nix-daemon\.socket'; then
    warn "Nix daemon socket is not running (this causes Permission denied on /nix/var/nix/db)."
    info "Enabling and starting nix-daemon.socket (requires sudo)..."
    sudo systemctl enable --now nix-daemon.socket
  fi
}

ensure_nix() {
  load_nix_env
  if command -v nix >/dev/null 2>&1; then
    ensure_nix_daemon
    return 0
  fi

  if ! command -v curl >/dev/null 2>&1; then
    error "'curl' is required to install Nix. Please install curl first."
    exit 1
  fi

  warn "Nix is not installed on this system."
  echo "  This script can install Nix using the official Determinate Nix Installer:"
  echo "  https://install.determinate.systems/nix"
  if ! confirm "Install Nix now?"; then
    info "Cancelled. Install Nix manually and re-run this script."
    exit 1
  fi

  curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix \
    | sh -s -- install --no-confirm

  load_nix_env
  if ! command -v nix >/dev/null 2>&1; then
    error "Nix was installed, but 'nix' is not in PATH yet. Please restart your terminal and re-run."
    exit 1
  fi
  ensure_nix_daemon
}

install_nixgl_if_requested() {
  if [ "$WITH_NIXGL" -ne 1 ]; then
    return 0
  fi
  if [ -e /etc/NIXOS ]; then
    info "NixOS detected — skipping NVIDIA/OpenGL wrapper (not needed on NixOS)."
    return 0
  fi

  if [ -e /dev/nvidiactl ] || command -v nvidia-smi >/dev/null 2>&1; then
    # Use nix-gl-host (detects host /usr/lib*/libGLX_nvidia.so directly — works on all
    # NVIDIA driver versions including modern Open Kernel Module builds where nixGLNvidia fails).
    info "NVIDIA GPU detected — installing nix-gl-host (nixglhost) for host NVIDIA OpenGL..."
    if nix_cmd profile list 2>/dev/null | grep -q 'nix-gl-host'; then
      nix_cmd profile upgrade nix-gl-host 2>/dev/null || nix_cmd profile upgrade '.*nix-gl-host.*' 2>/dev/null || true
    else
      if ! nix_profile_add "github:numtide/nix-gl-host"; then
        warn "Could not install nix-gl-host; continuing with built-in Mesa OpenGL fallback."
      fi
    fi
  else
    info "No proprietary NVIDIA GPU detected — line-desktop already bundles Mesa hardware OpenGL for Intel/AMD."
  fi
}

cleanup_nix_store() {
  local mode="${1:-build-only}"
  if ! command -v nix >/dev/null 2>&1; then
    return 0
  fi
  if [ "$mode" = "wipe-history" ]; then
    info "Clearing old user Nix profile versions and unused build-time tools (MinGW/Python/fontTools)..."
    nix_cmd profile wipe-history >/dev/null 2>&1 || true
  else
    info "Cleaning up unused build-time tools (MinGW/Python/fontTools) from Nix store..."
  fi
  nix_cmd store gc || warn "Nix garbage collection skipped (you can run 'nix store gc' manually later)."
}

do_clean() {
  load_nix_env
  if ! command -v nix >/dev/null 2>&1; then
    error "Nix is not installed."
    exit 1
  fi
  ensure_nix_daemon
  cleanup_nix_store wipe-history
  ok "Nix store cleanup complete (line-desktop remains installed and ready)."
}

nix_profile_remove_line_desktop() {
  nix_cmd profile remove line-desktop >/dev/null 2>&1 || true
  if nix_cmd profile list 2>/dev/null | grep -q 'line-desktop'; then
    nix_cmd profile remove '.*line-desktop.*' >/dev/null 2>&1 || true
  fi
}

do_uninstall() {
  load_nix_env

  if command -v line-desktop >/dev/null 2>&1; then
    line-desktop --uninstall-desktop || true
  else
    local apps_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
    local icons_dir="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps"
    rm -f "$apps_dir/line-desktop.desktop" \
          "$icons_dir/line-desktop.svg"
    if command -v update-desktop-database >/dev/null 2>&1; then
      update-desktop-database "$apps_dir" >/dev/null 2>&1 || true
    fi
    info "Removed Start Menu shortcut & icon."
  fi

  if command -v nix >/dev/null 2>&1; then
    ensure_nix_daemon
    if nix_cmd profile list 2>/dev/null | grep -q 'line-desktop'; then
      info "Removing line-desktop from your Nix profile..."
      nix_profile_remove_line_desktop
      if nix_cmd profile list 2>/dev/null | grep -q 'line-desktop'; then
        warn "Could not automatically remove line-desktop from nix profile. Run 'nix profile list' to check."
      fi
    else
      info "line-desktop is not installed in your Nix profile."
    fi
    if [ "$AUTO_GC" -eq 1 ]; then
      cleanup_nix_store wipe-history
    fi
  fi

  if [ "$PURGE" -eq 1 ]; then
    if [ -d "$PREFIX" ]; then
      if confirm "Delete Wine prefix & LINE chat data at $PREFIX?"; then
        rm -rf "$PREFIX"
        ok "Deleted $PREFIX."
      else
        info "Kept $PREFIX."
      fi
    fi
  else
    info "Your LINE login & chat data at $PREFIX was preserved (use --uninstall --purge to remove it)."
  fi

  ok "Uninstall complete."
}

do_install() {
  ensure_nix

  local target="${FLAKE_REF}#line-desktop"
  info "Installing/updating line-desktop from ${target}..."

  if nix_cmd profile list 2>/dev/null | grep -q 'line-desktop'; then
    if [ "$LOCAL_MODE" -eq 1 ] || [ "$FLAKE_REF" != "$DEFAULT_FLAKE_REF" ]; then
      nix_profile_remove_line_desktop
      nix_profile_add "$target"
    else
      if ! nix_cmd profile upgrade line-desktop 2>/dev/null; then
        nix_profile_remove_line_desktop
        nix_profile_add "$target"
      fi
    fi
  else
    nix_profile_add "$target"
  fi

  install_nixgl_if_requested

  load_nix_env
  local bin_path="$HOME/.nix-profile/bin/line-desktop"
  if [ ! -x "$bin_path" ]; then
    bin_path="$(command -v line-desktop || true)"
  fi

  if [ -n "$bin_path" ]; then
    info "Installing Start Menu shortcut & icon..."
    "$bin_path" --install-desktop
  else
    warn "Installed into Nix profile, but 'line-desktop' was not found on PATH yet."
  fi

  if [ "$AUTO_GC" -eq 1 ]; then
    cleanup_nix_store build-only
  fi

  echo ""
  ok "LINE Desktop is ready!"
  echo "  • Launch from your Start Menu (search 'LINE') or run: line-desktop"
  echo "  • Update anytime by re-running this script or: nix profile upgrade line-desktop"
  if [ ! -e /etc/NIXOS ] && [ "$WITH_NIXGL" -eq 0 ] \
    && { [ -e /dev/nvidiactl ] || command -v nvidia-smi >/dev/null 2>&1; }; then
    local has_nixgl=0
    for c in nixGL nixGLNvidia nixglhost; do
      if command -v "$c" >/dev/null 2>&1; then
        has_nixgl=1
        break
      fi
    done
    if [ "$has_nixgl" -eq 0 ]; then
      echo "  • Tip (NVIDIA on non-NixOS): re-run with --with-nixgl so Wine uses your proprietary NVIDIA driver."
    fi
  fi
  if ! command -v line-desktop >/dev/null 2>&1; then
    echo "  • Note: open a new terminal so ~/.nix-profile/bin is in your PATH."
  fi
}

case "$ACTION" in
  install)   do_install ;;
  clean)     do_clean ;;
  uninstall) do_uninstall ;;
esac
