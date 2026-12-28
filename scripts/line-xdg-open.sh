set -euo pipefail

if [ "$#" -lt 1 ]; then
  exit 0
fi

SELECT_MODE=0
TARGET="$1"
case "$TARGET" in
  /select,|/SELECT,|/select|/SELECT)
    SELECT_MODE=1
    TARGET="${2:-}"
    ;;
  /select,*|/SELECT,*)
    SELECT_MODE=1
    TARGET="${TARGET#*,}"
    ;;
esac

# Strip surrounding double quotes and leading whitespace if Wine passed them literally
TARGET="${TARGET#"${TARGET%%[![:space:]]*}"}"
TARGET="${TARGET#\"}"
TARGET="${TARGET%\"}"
[ -n "$TARGET" ] || exit 0

# Find host xdg-open and dbus-send first so the host DE's MIME/session integration is used
find_host_bin() {
  local bin="$1" fallback="$2"
  for p in "/usr/bin/$bin" "/run/current-system/sw/bin/$bin" "/usr/local/bin/$bin"; do
    if [ -x "$p" ]; then
      printf '%s' "$p"
      return 0
    fi
  done
  printf '%s' "$fallback"
}

XDG_OPEN_BIN="$(find_host_bin xdg-open "@xdgUtils@/bin/xdg-open")"
DBUS_SEND_BIN="$(find_host_bin dbus-send "@dbus@/bin/dbus-send")"

# Percent-encode a local path into a valid file:// URI for org.freedesktop.FileManager1
file_uri() {
  local LC_ALL=C str="$1" out="" i ch
  for (( i = 0; i < ${#str}; i++ )); do
    ch="${str:i:1}"
    case "$ch" in
      [a-zA-Z0-9.~_/-]) out+="$ch" ;;
      *) printf -v ch '%%%02X' "'$ch"; out+="$ch" ;;
    esac
  done
  printf 'file://%s' "$out"
}

# Resolve Windows path -> real Linux path while WINEPREFIX is still set
OPEN_TARGET=""
case "$TARGET" in
  http://*|https://*|mailto:*|file://*)
    OPEN_TARGET="$TARGET"
    ;;
  *)
    UNIX_PATH="$(winepath -u "$TARGET" 2>/dev/null || printf '%s' "$TARGET")"
    if [ -e "$UNIX_PATH" ]; then
      OPEN_TARGET="$(realpath -e "$UNIX_PATH" 2>/dev/null || printf '%s' "$UNIX_PATH")"
    else
      OPEN_TARGET="$UNIX_PATH"
    fi
    ;;
esac

# Build a clean host environment (all -u flags MUST precede VAR=VAL assignments for GNU env)
CLEAN_ENV=(
  -u FONTCONFIG_FILE
  -u WINEPREFIX
  -u WINEARCH
  -u WINEDEBUG
  -u WINE_D3D_CONFIG
  -u WINEDLLOVERRIDES
  -u LIBGL_DRIVERS_PATH
  -u GBM_BACKENDS_PATH
  -u LIBVA_DRIVERS_PATH
  -u __EGL_VENDOR_LIBRARY_FILENAMES
  -u VK_DRIVER_FILES
  -u VK_ICD_FILENAMES
)
if [ -z "${LINE_HOST_LD_LIBRARY_PATH:-}" ]; then
  CLEAN_ENV+=(-u LD_LIBRARY_PATH)
fi
if [ -n "${LINE_HOST_WAYLAND_DISPLAY:-}" ]; then
  CLEAN_ENV+=("WAYLAND_DISPLAY=$LINE_HOST_WAYLAND_DISPLAY")
fi
if [ -n "${LINE_HOST_XDG_SESSION_TYPE:-}" ]; then
  CLEAN_ENV+=("XDG_SESSION_TYPE=$LINE_HOST_XDG_SESSION_TYPE")
fi
if [ -n "${LINE_HOST_LD_LIBRARY_PATH:-}" ]; then
  CLEAN_ENV+=("LD_LIBRARY_PATH=$LINE_HOST_LD_LIBRARY_PATH")
fi

if [ "$SELECT_MODE" -eq 1 ] && [ -e "$OPEN_TARGET" ]; then
  URI="$(file_uri "$OPEN_TARGET")"
  if env "${CLEAN_ENV[@]}" "$DBUS_SEND_BIN" --session \
    --dest=org.freedesktop.FileManager1 --type=method_call \
    /org/freedesktop/FileManager1 org.freedesktop.FileManager1.ShowItems \
    "array:string:$URI" "string:" >/dev/null 2>&1; then
    exit 0
  fi
  OPEN_TARGET="$(dirname "$OPEN_TARGET")"
fi

nohup env "${CLEAN_ENV[@]}" "$XDG_OPEN_BIN" "$OPEN_TARGET" >/dev/null 2>&1 &
