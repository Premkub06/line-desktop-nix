set -euo pipefail

PREFIX="${LINE_DESKTOP_PREFIX:-$HOME/.local/share/line-desktop-nix}"
LOG_FILE="$PREFIX/setup.log"
SIGN_STAMP="$PREFIX/.line-desktop-dlls-signed"
UI_FONT_FILE="$PREFIX/.line-desktop-ui-font"
WINE_DWRITE_REAL="@wine@/lib/wine/x86_64-windows/dwrite.dll"
DWRITE_SHIM="@dwriteShim@/dwrite.dll"
WINE_EXPLORER_REAL="@wine@/lib/wine/x86_64-windows/explorer.exe"
EXPLORER_SHIM="@explorerShim@/explorer.exe"
FILE_DIALOG_SHIM="@fileDialogShim@/line_filedlg.dll"
export LINE_XDG_OPEN_BIN="@lineXdgOpen@/bin/line-xdg-open"
export LINE_FILE_DIALOG_BIN="@lineFileDialog@/bin/line-file-dialog"
TWEMOJI_FONT="@twemojiOutlined@/Twemoji.Mozilla.ttf"
FALLBACK_FONT="@fallbackFont@/LineFallback.ttf"
LINE_SEED_DIR="@lineSeedSansTh@/share/fonts/truetype"
WINE_VERSION_ID="@wine@:@dwriteShim@:@explorerShim@:@fileDialogShim@"
LINE_INSTALLER_URL="https://desktop.line-scdn.net/win/new/LineInst.exe"
THAI_FONT_DIRS=(
  "@tlwg@/share/fonts"
  "@sarabunFont@/share/fonts"
  "@notoFonts@/share/fonts"
  "@ibmPlex@/share/fonts"
  "@liberationTtf@/share/fonts"
)

USE_WAYLAND=0
USE_NIXGL=1
ACTION="launch"
SET_DPI=""
SET_UI_FONT=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --wayland)
      USE_WAYLAND=1
      shift
      ;;
    --no-nixgl)
      USE_NIXGL=0
      shift
      ;;
    --dpi)
      if [ "$#" -lt 2 ]; then
        echo "Missing DPI value for --dpi (e.g. --dpi 120)" >&2
        exit 1
      fi
      SET_DPI="$2"
      ACTION="dpi"
      shift 2
      ;;
    --ui-font)
      if [ "$#" -lt 2 ]; then
        echo "Missing font choice for --ui-font (use: line-seed or noto)" >&2
        exit 1
      fi
      case "$2" in
        line-seed|noto)
          SET_UI_FONT="$2"
          ;;
        *)
          echo "Unknown --ui-font value '$2' (supported: line-seed, noto)" >&2
          exit 1
          ;;
      esac
      shift 2
      ;;
    --install-desktop)
      ACTION="install-desktop"
      shift
      ;;
    --uninstall-desktop)
      ACTION="uninstall-desktop"
      shift
      ;;
    --reinstall)
      ACTION="reinstall"
      shift
      ;;
    --resign)
      ACTION="resign"
      shift
      ;;
    --reset)
      ACTION="reset"
      shift
      ;;
    --winecfg)
      ACTION="winecfg"
      shift
      ;;
    -h|--help)
      cat <<'EOF'
LINE Desktop Launcher (Isolated Wine Staging + LINE Seed Sans TH + Twemoji + fcitx5)

Usage:
  line-desktop                     Launch LINE (runs guided setup on first start)
  line-desktop --ui-font <font>    Set UI font: line-seed (default) or noto
  line-desktop --wayland           Use experimental native Wine Wayland driver
  line-desktop --no-nixgl          Disable automatic nixGL/Mesa override on non-NixOS Linux
  line-desktop --dpi <N>           Set Wine DPI scaling (e.g. 96, 120, 144, 192)
  line-desktop --install-desktop   Install Start Menu (.desktop) & icon for current user
  line-desktop --uninstall-desktop Remove user Start Menu (.desktop) & icon
  line-desktop --resign            Re-sign Wine system DLLs (fixes LINE NO_SIGNATURE check)
  line-desktop --reinstall         Re-download and run official LineInst.exe (keeps chats)
  line-desktop --reset             Wipe isolated Wine prefix and reinstall fresh
  line-desktop --winecfg           Open winecfg inside the LINE prefix
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $1 (try --help)" >&2
      exit 1
      ;;
  esac
done

if [ "$(id -u)" -eq 0 ]; then
  echo "[line-desktop] ERROR: Do not run line-desktop as root (avoid 'sudo')." >&2
  echo "[line-desktop] Wine needs your normal user desktop session (X11/Wayland) and audio." >&2
  echo "[line-desktop] If 'nix' gave Permission denied, enable the Nix daemon once:" >&2
  echo "[line-desktop]   sudo systemctl enable --now nix-daemon.socket" >&2
  exit 1
fi

# UI notification helpers (prefer kdialog on KDE, zenity on GNOME/others, fallback to stdout)
has_gui() {
  [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]
}

is_kde() {
  case "${XDG_CURRENT_DESKTOP:-}" in
    *KDE*|*kde*|*Plasma*|*plasma*) return 0 ;;
    *) return 1 ;;
  esac
}

ui_info() {
  local msg="$1"
  echo "[line-desktop] $msg"
  if has_gui && is_kde && command -v kdialog >/dev/null 2>&1; then
    kdialog --title "LINE Desktop" --msgbox "$msg" || true
  elif has_gui && command -v zenity >/dev/null 2>&1; then
    zenity --info --title="LINE Desktop" --text="$msg" || true
  elif has_gui && command -v kdialog >/dev/null 2>&1; then
    kdialog --title "LINE Desktop" --msgbox "$msg" || true
  fi
}

ui_error() {
  local msg="$1"
  echo "[line-desktop] ERROR: $msg" >&2
  if has_gui && is_kde && command -v kdialog >/dev/null 2>&1; then
    kdialog --title "LINE Desktop" --error "$msg" || true
  elif has_gui && command -v zenity >/dev/null 2>&1; then
    zenity --error --title="LINE Desktop" --text="$msg" || true
  elif has_gui && command -v kdialog >/dev/null 2>&1; then
    kdialog --title "LINE Desktop" --error "$msg" || true
  fi
}

ui_confirm() {
  local msg="$1"
  if has_gui && is_kde && command -v kdialog >/dev/null 2>&1; then
    kdialog --title "LINE Desktop" --yesno "$msg"
    return $?
  elif has_gui && command -v zenity >/dev/null 2>&1; then
    zenity --question --title="LINE Desktop" --text="$msg"
    return $?
  elif has_gui && command -v kdialog >/dev/null 2>&1; then
    kdialog --title "LINE Desktop" --yesno "$msg"
    return $?
  else
    read -r -p "$msg [y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]]
  fi
}

# Preserve host desktop environment so line-xdg-open / line-file-dialog can launch native Linux apps cleanly
export LINE_HOST_WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}"
export LINE_HOST_XDG_SESSION_TYPE="${XDG_SESSION_TYPE:-}"
export LINE_HOST_LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"

# Recover XWayland's XAUTHORITY when launched from an environment that dropped it
# (for example a bare systemd unit or a subprocess with a minimal environment).
# Without it Wine cannot open any X11 window ("Authorization required").
if [ "$USE_WAYLAND" -eq 0 ] && [ -n "${DISPLAY:-}" ] && { [ -z "${XAUTHORITY:-}" ] || [ ! -r "${XAUTHORITY:-}" ]; }; then
  xauth_candidate=""
  if command -v systemctl >/dev/null 2>&1; then
    xauth_candidate="$(systemctl --user show-environment 2>/dev/null | sed -n 's/^XAUTHORITY=//p' | head -n 1 || true)"
  fi
  if [ -z "$xauth_candidate" ] || [ ! -r "$xauth_candidate" ]; then
    for candidate in /run/user/"$(id -u)"/xauth_* "$HOME/.Xauthority"; do
      if [ -r "$candidate" ]; then
        xauth_candidate="$candidate"
        break
      fi
    done
  fi
  if [ -n "$xauth_candidate" ] && [ -r "$xauth_candidate" ]; then
    export XAUTHORITY="$xauth_candidate"
  fi
fi

# Configure Wine + Thai IME + isolated Fontconfig (no Noto Color Emoji) + WineD3D/OpenGL
export WINEPREFIX="$PREFIX"
export WINEARCH="win64"
export WINEDEBUG="${WINEDEBUG:--all}"
export FONTCONFIG_FILE="@lineFontConfig@"
export WINE_D3D_CONFIG="renderer=gl"

# Detect running IME daemon (fcitx5 / IBus) if XMODIFIERS is unset
if [ -z "${XMODIFIERS:-}" ]; then
  detected_ime=""
  for proc_comm in /proc/[0-9]*/comm; do
    [ -r "$proc_comm" ] || continue
    read -r comm_name < "$proc_comm" 2>/dev/null || continue
    case "$comm_name" in
      fcitx5|.fcitx5-wrapped|fcitx|.fcitx-wrapped)
        detected_ime="fcitx"
        break
        ;;
      ibus-daemon|.ibus-daemon-wr*)
        detected_ime="ibus"
        ;;
    esac
  done
  if [ -n "$detected_ime" ]; then
    export XMODIFIERS="@im=$detected_ime"
    export GTK_IM_MODULE="${GTK_IM_MODULE:-$detected_ime}"
    export QT_IM_MODULE="${QT_IM_MODULE:-$detected_ime}"
    export SDL_IM_MODULE="${SDL_IM_MODULE:-$detected_ime}"
  fi
fi

# Ensure user's Nix profile bin is searchable when launched from a Start Menu .desktop entry
if [ -d "$HOME/.nix-profile/bin" ] && [[ ":$PATH:" != *":$HOME/.nix-profile/bin:"* ]]; then
  export PATH="$HOME/.nix-profile/bin:$PATH"
fi

# On non-NixOS Linux, use bundled Mesa + libglvnd by default (hardware GL on Intel/AMD/hybrid
# laptops and llvmpipe fallback on NVIDIA-only/VM). Set LINE_DESKTOP_GL_WRAPPER to opt into nixGL.
GL_WRAPPER=()
GL_ENV=()
if [ ! -e /etc/NIXOS ] && [ ! -d /run/opengl-driver/lib/dri ] && [ "$USE_NIXGL" -eq 1 ]; then
  if [ -n "${LINE_DESKTOP_GL_WRAPPER:-}" ] && command -v "$LINE_DESKTOP_GL_WRAPPER" >/dev/null 2>&1; then
    case "$LINE_DESKTOP_GL_WRAPPER" in
      nixglhost|*/nixglhost)
        GL_WRAPPER=("$LINE_DESKTOP_GL_WRAPPER" "--")
        ;;
      *)
        GL_WRAPPER=("$LINE_DESKTOP_GL_WRAPPER")
        ;;
    esac
  else
    vk_icds=""
    for icd in "@mesa@/share/vulkan/icd.d"/*.json; do
      [ -f "$icd" ] && vk_icds="${vk_icds:+$vk_icds:}$icd"
    done
    GL_ENV=(
      "LIBGL_DRIVERS_PATH=@mesa@/lib/dri"
      "GBM_BACKENDS_PATH=@mesa@/lib/gbm"
      "LIBVA_DRIVERS_PATH=@mesa@/lib/dri"
      "__EGL_VENDOR_LIBRARY_FILENAMES=@mesa@/share/glvnd/egl_vendor.d/50_mesa.json"
      "LD_LIBRARY_PATH=@mesa@/lib:@libglvnd@/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    )
    if [ -n "$vk_icds" ]; then
      GL_ENV+=("VK_DRIVER_FILES=$vk_icds")
    fi
  fi
fi

install_user_desktop_entry() {
  local apps_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  local icons_dir="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps"
  local exec_bin="line-desktop"
  if [ -x "$HOME/.nix-profile/bin/line-desktop" ]; then
    exec_bin="$HOME/.nix-profile/bin/line-desktop"
  elif command -v line-desktop >/dev/null 2>&1; then
    exec_bin="$(command -v line-desktop)"
  fi
  mkdir -p "$apps_dir" "$icons_dir"
  install -m 0644 "@lineIconSvg@" \
    "$icons_dir/line-desktop.svg"
  cat > "$apps_dir/line-desktop.desktop" <<DESKTOP
[Desktop Entry]
Name=LINE
GenericName=LINE Desktop Messaging
Comment=LINE PC Messenger (Thai fonts, fcitx5 IME & isolated Wine prefix)
Exec=$exec_bin
Icon=line-desktop
Terminal=false
Type=Application
Categories=Network;InstantMessaging;Chat;
Keywords=line;chat;messenger;thai;
StartupNotify=true
StartupWMClass=line.exe
DESKTOP
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$apps_dir" >/dev/null 2>&1 || true
  fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor" >/dev/null 2>&1 || true
  fi
  if command -v kbuildsycoca6 >/dev/null 2>&1; then
    kbuildsycoca6 >/dev/null 2>&1 || true
  fi
}

uninstall_user_desktop_entry() {
  local apps_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  local icons_dir="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps"
  rm -f "$apps_dir/line-desktop.desktop" \
    "$icons_dir/line-desktop.svg"
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$apps_dir" >/dev/null 2>&1 || true
  fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor" >/dev/null 2>&1 || true
  fi
  if command -v kbuildsycoca6 >/dev/null 2>&1; then
    kbuildsycoca6 >/dev/null 2>&1 || true
  fi
}

# Scope XWayland/Wayland & Mesa GL env ONLY to Wine processes so kdialog/zenity dialogs
# continue running natively on Wayland without losing display connectivity.
run_wine() {
  if [ "$USE_WAYLAND" -eq 0 ]; then
    env -u WAYLAND_DISPLAY XDG_SESSION_TYPE=x11 "${GL_ENV[@]}" "${GL_WRAPPER[@]}" "$@"
  else
    env DISPLAY="" "${GL_ENV[@]}" "${GL_WRAPPER[@]}" "$@"
  fi
}

apply_thai_fonts_and_registry() {
  mkdir -p "$PREFIX/drive_c/windows/Fonts"
  for font_root in "${THAI_FONT_DIRS[@]}"; do
    if [ -d "$font_root" ]; then
      find "$font_root" -type f \( -iname '*.ttf' -o -iname '*.otf' \) -print0 | while IFS= read -r -d "" f; do
        local base
        base="$(basename "$f")"
        ln -sf "$f" "$PREFIX/drive_c/windows/Fonts/$base"
      done
    fi
  done

  # Install patched Twemoji Mozilla, LINE Symbols Fallback, and LINE Seed Sans TH as regular files
  # in windows/Fonts so Wine DirectWrite resolves them reliably without symlink quirks.
  if [ -f "$TWEMOJI_FONT" ]; then
    install -m 0644 "$TWEMOJI_FONT" "$PREFIX/drive_c/windows/Fonts/Twemoji.Mozilla.ttf"
  fi
  if [ -f "$FALLBACK_FONT" ]; then
    install -m 0644 "$FALLBACK_FONT" "$PREFIX/drive_c/windows/Fonts/LineFallback.ttf"
  fi
  if [ -d "$LINE_SEED_DIR" ]; then
    for f in "$LINE_SEED_DIR"/*.ttf; do
      [ -f "$f" ] && install -m 0644 "$f" "$PREFIX/drive_c/windows/Fonts/$(basename "$f")"
    done
  fi

  # Resolve UI font preference (line-seed default, or noto)
  local ui_font="line-seed"
  if [ -n "$SET_UI_FONT" ]; then
    ui_font="$SET_UI_FONT"
    printf '%s\n' "$ui_font" > "$UI_FONT_FILE"
  elif [ -f "$UI_FONT_FILE" ]; then
    local saved=""
    saved="$(tr -d '[:space:]' < "$UI_FONT_FILE" 2>/dev/null || true)"
    if [ "$saved" = "line-seed" ] || [ "$saved" = "noto" ]; then
      ui_font="$saved"
    fi
  fi

  local segoe_ui="LINE Seed Sans TH"
  local leelawadee_ui="LINE Seed Sans TH"
  local tahoma_ui="LINE Seed Sans TH"
  local sans_ui="LINE Seed Sans TH"
  if [ "$ui_font" = "noto" ]; then
    segoe_ui="Noto Sans"
    leelawadee_ui="Noto Sans Thai"
    tahoma_ui="Noto Sans Thai"
    sans_ui="Liberation Sans"
  fi

  # Purge any previously cached host fonts (e.g. NotoColorEmoji.ttf) so Wine rescans
  # strictly through our isolated FONTCONFIG_FILE.
  run_wine wine reg delete 'HKCU\Software\Wine\Fonts\External Fonts' /f >>"$LOG_FILE" 2>&1 || true

  local reg_file="$PREFIX/line-desktop-fonts.reg"
  cat > "$reg_file" <<REG
Windows Registry Editor Version 5.00

[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion\Fonts]
"Twemoji Mozilla (TrueType)"="Twemoji.Mozilla.ttf"
"LINE Symbols Fallback (TrueType)"="LineFallback.ttf"
"LINE Seed Sans TH (TrueType)"="LINESeedSansTH_Rg.ttf"
"LINE Seed Sans TH Bold (TrueType)"="LINESeedSansTH_Bd.ttf"
"LINE Seed Sans TH ExtraBold (TrueType)"="LINESeedSansTH_XBd.ttf"
"LINE Seed Sans TH Heavy (TrueType)"="LINESeedSansTH_He.ttf"
"LINE Seed Sans TH Thin (TrueType)"="LINESeedSansTH_Th.ttf"

[HKEY_CURRENT_USER\Control Panel\Desktop]
"FontSmoothing"="2"
"FontSmoothingType"=dword:00000002
"FontSmoothingGamma"=dword:00000578
"FontSmoothingOrientation"=dword:00000001

[HKEY_CURRENT_USER\Software\Wine\Fonts\Replacements]
"Segoe UI Emoji"="Twemoji Mozilla"
"Segoe UI Symbol"="LINE Symbols Fallback"
"Segoe UI Historic"="LINE Symbols Fallback"
"Javanese Text"="LINE Symbols Fallback"
"Microsoft Himalaya"="LINE Symbols Fallback"
"Segoe UI"="$segoe_ui"
"Segoe UI Variable"="$segoe_ui"
"Segoe UI Semibold"="$segoe_ui"
"Leelawadee UI"="$leelawadee_ui"
"Leelawadee UI Semilight"="$leelawadee_ui"
"Tahoma"="$tahoma_ui"
"Arial Unicode MS"="$tahoma_ui"
"MS Sans Serif"="$sans_ui"
"MS Serif"="$sans_ui"
"Microsoft Sans Serif"="$sans_ui"
"Arial"="$sans_ui"

[HKEY_CURRENT_USER\Software\Wine\X11 Driver]
"InputStyle"="root"
"ClientSideAntiAliasWithCore"="Y"
"ClientSideAntiAliasWithRender"="Y"

[HKEY_CURRENT_USER\Software\Wine\Direct3D]
"renderer"="gl"

; Prevent Wine from dropping duplicate broken LINE.lnk / wine/Programs/LINE.desktop shortcuts
; and load our native explorer.exe shim so "Open folder" uses the host Linux file manager
[HKEY_CURRENT_USER\Software\Wine\DllOverrides]
"winemenubuilder.exe"=""
"explorer.exe"="native,builtin"

; Load our dwrite.dll shim (fixes Wine bug #61040 for LineCall/LineMediaPlayer + Qt6 color emoji)
[HKEY_CURRENT_USER\Software\Wine\AppDefaults\LINE.exe\DllOverrides]
"dwrite"="native,builtin"

; Fix LineMediaPlayer.exe & LineCall.exe under Wine 11.x (msvcp140_2 + DirectComposition + dwrite)
[HKEY_CURRENT_USER\Software\Wine\AppDefaults\LineMediaPlayer.exe\DllOverrides]
"dwrite"="native,builtin"
"msvcp140"="native,builtin"
"msvcp140_1"="native,builtin"
"msvcp140_2"="native,builtin"
"vcruntime140"="native,builtin"
"vcruntime140_1"="native,builtin"
"dcomp"=""

[HKEY_CURRENT_USER\Software\Wine\AppDefaults\LineCall.exe\DllOverrides]
"dwrite"="native,builtin"
"msvcp140"="native,builtin"
"msvcp140_1"="native,builtin"
"msvcp140_2"="native,builtin"
"vcruntime140"="native,builtin"
"vcruntime140_1"="native,builtin"
"dcomp"=""

; Open folders and files using the host Linux desktop environment's default apps (xdg-open / FileManager1)
[-HKEY_CLASSES_ROOT\Folder\shell\open\ddeexec]
[HKEY_CLASSES_ROOT\Folder\shell\open\command]
@="C:\\\\windows\\\\system32\\\\start.exe /unix @lineXdgOpen@/bin/line-xdg-open \\"%1\\""

[-HKEY_CLASSES_ROOT\Directory\shell\open\ddeexec]
[HKEY_CLASSES_ROOT\Directory\shell\open\command]
@="C:\\\\windows\\\\system32\\\\start.exe /unix @lineXdgOpen@/bin/line-xdg-open \\"%1\\""

[HKEY_CLASSES_ROOT\Unknown\shell\openas\command]
@="C:\\\\windows\\\\system32\\\\start.exe /unix @lineXdgOpen@/bin/line-xdg-open \\"%1\\""

[HKEY_CLASSES_ROOT\*\shell\open\command]
@="C:\\\\windows\\\\system32\\\\start.exe /unix @lineXdgOpen@/bin/line-xdg-open \\"%1\\""

; Route CLSID_FileOpenDialog / CLSID_FileSaveDialog to line_filedlg.dll
[HKEY_LOCAL_MACHINE\Software\Classes\CLSID\{DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7}\InprocServer32]
@="C:\\\\windows\\\\system32\\\\line_filedlg.dll"
"ThreadingModel"="Apartment"

[HKEY_LOCAL_MACHINE\Software\Classes\CLSID\{C0B4E2F3-BA21-4773-8DBA-335EC946EB8B}\InprocServer32]
@="C:\\\\windows\\\\system32\\\\line_filedlg.dll"
"ThreadingModel"="Apartment"

[HKEY_CURRENT_USER\Software\Classes\CLSID\{DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7}\InprocServer32]
@="C:\\\\windows\\\\system32\\\\line_filedlg.dll"
"ThreadingModel"="Apartment"

[HKEY_CURRENT_USER\Software\Classes\CLSID\{C0B4E2F3-BA21-4773-8DBA-335EC946EB8B}\InprocServer32]
@="C:\\\\windows\\\\system32\\\\line_filedlg.dll"
"ThreadingModel"="Apartment"
REG
  run_wine wine regedit /S "$reg_file" >>"$LOG_FILE" 2>&1 || true
}

apply_dpi() {
  local dpi="$1"
  if ! [[ "$dpi" =~ ^[0-9]+$ ]] || [ "$dpi" -lt 72 ] || [ "$dpi" -gt 384 ]; then
    ui_error "Invalid DPI value '$dpi'. Expected a number between 72 and 384 (e.g. 96, 120, 144)."
    exit 1
  fi
  local hex_dpi
  hex_dpi="$(printf '%08x' "$dpi")"
  local reg_file="$PREFIX/line-desktop-dpi.reg"
  cat > "$reg_file" <<REG
Windows Registry Editor Version 5.00

[HKEY_CURRENT_USER\Control Panel\Desktop]
"LogPixels"=dword:$hex_dpi
REG
  run_wine wine regedit /S "$reg_file" >>"$LOG_FILE" 2>&1
  wineserver -w || true
}

find_line_exe() {
  # LINE installs and auto-updates under AppData/Local/LINE/bin/current/LINE.exe
  local found=""
  if [ -d "$PREFIX/drive_c/users" ]; then
    found="$(find "$PREFIX/drive_c/users" -maxdepth 6 -type f \
      \( -path "*/AppData/Local/LINE/bin/current/LINE.exe" -o -path "*/AppData/Local/LINE/bin/LineLauncher.exe" \) \
      2>/dev/null | head -n 1 || true)"
  fi
  echo "$found"
}

# Install our 64-bit shims into the Wine prefix:
# - dwrite.dll (Wine bug #61040 for LineCall/LineMediaPlayer + Qt6 color emoji)
# - explorer.exe (routes "Open folder" to host Linux File Manager while keeping /desktop)
# - line_filedlg.dll (COM InprocServer32 native Linux File Open / Save As picker)
install_dwrite_shim() {
  local win_dir="$PREFIX/drive_c/windows"
  local sys32="$win_dir/system32"
  if [ ! -d "$sys32" ]; then
    return 0
  fi
  if [ -f "$WINE_DWRITE_REAL" ] && [ -f "$DWRITE_SHIM" ]; then
    echo "[line-desktop] Installing dwrite.dll plugin/call shim (Wine bug #61040 fix)..." | tee -a "$LOG_FILE"
    install -m 0644 "$WINE_DWRITE_REAL" "$sys32/dwrite_real.dll"
    install -m 0644 "$DWRITE_SHIM" "$sys32/dwrite.dll"
  fi
  if [ -f "$WINE_EXPLORER_REAL" ] && [ -f "$EXPLORER_SHIM" ]; then
    echo "[line-desktop] Installing explorer.exe host File Manager shim..." | tee -a "$LOG_FILE"
    install -m 0755 "$WINE_EXPLORER_REAL" "$sys32/explorer_real.exe"
    install -m 0755 "$EXPLORER_SHIM" "$sys32/explorer.exe"
    install -m 0755 "$EXPLORER_SHIM" "$win_dir/explorer.exe"
  fi
  if [ -f "$FILE_DIALOG_SHIM" ]; then
    echo "[line-desktop] Installing line_filedlg.dll native Linux File Picker shim..." | tee -a "$LOG_FILE"
    install -m 0644 "$FILE_DIALOG_SHIM" "$sys32/line_filedlg.dll"
  fi
}

# Self-sign Wine system DLLs in system32 & syswow64 using osslsigncode.
# LINE PC 26.1+ verifies that core Windows DLLs (gdiplus.dll, crypt32.dll, etc.)
# carry an Authenticode signature; Wine's open-source DLLs are unsigned and fail
# with `Reason : NO_SIGNATURE` unless signed.
sign_prefix_dlls() {
  local win_dir="$PREFIX/drive_c/windows"
  if [ ! -d "$win_dir/system32" ] && [ ! -d "$win_dir/syswow64" ]; then
    return 0
  fi

  # Place shim before signing so both dwrite.dll and dwrite_real.dll are Authenticode-signed
  install_dwrite_shim

  echo "[line-desktop] Signing Wine system DLLs (fixes LINE NO_SIGNATURE verification)..." | tee -a "$LOG_FILE"
  local tmp_dir
  tmp_dir="$(mktemp -d)"
  local key="$tmp_dir/codesign.key"
  local crt="$tmp_dir/codesign.crt"
  local conf="$tmp_dir/codesign.conf"

  cat > "$conf" <<'CONF'
[req]
distinguished_name = dn
x509_extensions = v3_req
prompt = no

[dn]
C = US
ST = Washington
L = Redmond
O = Microsoft Corporation
CN = Microsoft Windows

[v3_req]
subjectAltName = @alt_names

[alt_names]
DNS.1 = microsoft.com
CONF

  openssl req -x509 -new -nodes -sha256 -utf8 -days 3650 -newkey rsa:2048 \
    -keyout "$key" -out "$crt" -config "$conf" >>"$LOG_FILE" 2>&1

  local jobs
  jobs="$(nproc 2>/dev/null || echo 4)"
  local dirs=()
  [ -d "$win_dir/system32" ] && dirs+=("$win_dir/system32")
  [ -d "$win_dir/syswow64" ] && dirs+=("$win_dir/syswow64")

  # shellcheck disable=SC2016
  find "${dirs[@]}" -maxdepth 1 \( -type f -o -type l \) -iname '*.dll' -print0 \
    | xargs -0 -P "$jobs" -I{} sh -c '
        dll="$1"
        crt="$2"
        key="$3"
        signed="${dll}.line-signed"
        if osslsigncode sign -certs "$crt" -key "$key" -in "$dll" -out "$signed" >/dev/null 2>&1 && [ -s "$signed" ]; then
          mv -f "$signed" "$dll"
        else
          rm -f "$signed"
        fi
      ' _ "{}" "$crt" "$key"

  rm -rf "$tmp_dir"
  printf '%s\n' "$WINE_VERSION_ID" > "$SIGN_STAMP"
  echo "[line-desktop] DLL signing complete." | tee -a "$LOG_FILE"
}

ensure_dlls_signed() {
  local stamped=""
  if [ -f "$SIGN_STAMP" ]; then
    stamped="$(cat "$SIGN_STAMP" 2>/dev/null || true)"
  fi
  if [ "$stamped" != "$WINE_VERSION_ID" ]; then
    sign_prefix_dlls
  fi
}

progress_pid=""
shadow_pid=""
cleanup_helpers() {
  if [ -n "$progress_pid" ]; then
    kill "$progress_pid" 2>/dev/null || true
    progress_pid=""
  fi
  if [ -n "$shadow_pid" ]; then
    kill "$shadow_pid" 2>/dev/null || true
    shadow_pid=""
  fi
}
trap cleanup_helpers EXIT

start_shadow_fix() {
  if [ "$USE_WAYLAND" -eq 0 ] && [ -n "${DISPLAY:-}" ] && [ -z "$shadow_pid" ]; then
    mkdir -p "$PREFIX"
    exec 9>"$PREFIX/.shadow-fix.lock"
    if flock -n 9; then
      "@lineShadowFix@/bin/line-shadow-fix" >/dev/null 2>&1 &
      shadow_pid=$!
    fi
  fi
}

run_first_time_setup() {
  mkdir -p "$PREFIX"
  : > "$LOG_FILE"

  if has_gui && command -v zenity >/dev/null 2>&1; then
    (
      echo "# Initializing isolated Wine prefix, Thai fonts and DLL signatures for LINE..."
      sleep 9999
    ) | zenity --progress --pulsate --no-cancel --auto-close \
        --title="LINE Desktop Setup" \
        --text="Setting up LINE Desktop (Wine Staging + Thai fonts + DLL signing)..." &
    progress_pid=$!
  elif has_gui && command -v kdialog >/dev/null 2>&1; then
    kdialog --title "LINE Desktop Setup" \
      --passivepopup "Setting up LINE Desktop prefix, Thai fonts, DLL signatures, and downloading the official installer... Please wait." 15 &
  fi

  echo "[line-desktop] Initializing Wine prefix at $PREFIX..." | tee -a "$LOG_FILE"
  run_wine env WINEDLLOVERRIDES="mscoree,mshtml=" wineboot --init >>"$LOG_FILE" 2>&1
  wineserver -w >>"$LOG_FILE" 2>&1 || true

  echo "[line-desktop] Setting Windows 10 mode and Thai font mappings..." | tee -a "$LOG_FILE"
  run_wine winetricks -q win10 >>"$LOG_FILE" 2>&1 || true
  apply_thai_fonts_and_registry

  echo "[line-desktop] Installing Visual C++ runtime (vcrun2019)..." | tee -a "$LOG_FILE"
  run_wine winetricks -q vcrun2019 >>"$LOG_FILE" 2>&1 || true
  wineserver -w >>"$LOG_FILE" 2>&1 || true

  # Must sign system32/syswow64 DLLs BEFORE launching LineInst.exe
  sign_prefix_dlls

  local installer="$PREFIX/LineInst.exe"
  echo "[line-desktop] Downloading official LINE installer..." | tee -a "$LOG_FILE"
  if ! curl -fL --retry 3 --connect-timeout 20 "$LINE_INSTALLER_URL" -o "$installer" >>"$LOG_FILE" 2>&1; then
    if [ -n "$progress_pid" ]; then
      kill "$progress_pid" 2>/dev/null || true
      progress_pid=""
    fi
    ui_error "Failed to download LineInst.exe. Please check your internet connection and see $LOG_FILE."
    exit 1
  fi

  if [ -n "$progress_pid" ]; then
    kill "$progress_pid" 2>/dev/null || true
    progress_pid=""
  fi

  # Start shadow/KDE-icon helper BEFORE LineInst.exe because LineInst.exe auto-launches LINE.exe
  start_shadow_fix

  echo "[line-desktop] Launching official LINE installer..." | tee -a "$LOG_FILE"
  run_wine wine "$installer" >>"$LOG_FILE" 2>&1 || true
  wineserver -w >>"$LOG_FILE" 2>&1 || true
}

case "$ACTION" in
  install-desktop)
    install_user_desktop_entry
    echo "[line-desktop] Installed LINE Desktop Start Menu shortcut (~/.local/share/applications/line-desktop.desktop)."
    exit 0
    ;;
  uninstall-desktop)
    uninstall_user_desktop_entry
    echo "[line-desktop] Removed user LINE Desktop Start Menu shortcut."
    exit 0
    ;;
  reset)
    if ui_confirm "Reset LINE Desktop Wine prefix at $PREFIX? (You will need to log in again.)"; then
      wineserver -k 2>/dev/null || true
      rm -rf "$PREFIX"
      run_first_time_setup
    fi
    exit 0
    ;;
  resign)
    mkdir -p "$PREFIX"
    wineserver -k 2>/dev/null || true
    sign_prefix_dlls
    ui_info "Re-signed Wine system DLLs for LINE Desktop."
    exit 0
    ;;
  reinstall)
    if [ ! -d "$PREFIX/drive_c" ]; then
      run_first_time_setup
    else
      mkdir -p "$PREFIX"
      apply_thai_fonts_and_registry
      wineserver -w >>"$LOG_FILE" 2>&1 || true
      sign_prefix_dlls
      start_shadow_fix
      installer="$PREFIX/LineInst.exe"
      curl -fL --retry 3 --connect-timeout 20 "$LINE_INSTALLER_URL" -o "$installer"
      run_wine wine "$installer"
      wineserver -w || true
    fi
    exit 0
    ;;
  dpi)
    mkdir -p "$PREFIX"
    apply_dpi "$SET_DPI"
    ui_info "LINE Desktop DPI set to $SET_DPI. Restart LINE for changes to take effect."
    exit 0
    ;;
  winecfg)
    mkdir -p "$PREFIX"
    if [ "$USE_WAYLAND" -eq 0 ]; then
      exec env -u WAYLAND_DISPLAY XDG_SESSION_TYPE=x11 "${GL_ENV[@]}" "${GL_WRAPPER[@]}" winecfg
    else
      exec env DISPLAY="" "${GL_ENV[@]}" "${GL_WRAPPER[@]}" winecfg
    fi
    ;;
esac

# Normal launch flow
LINE_EXE="$(find_line_exe)"
if [ -z "$LINE_EXE" ]; then
  run_first_time_setup
  LINE_EXE="$(find_line_exe)"
fi

if [ -z "$LINE_EXE" ]; then
  ui_error "LINE executable was not found after setup. Run 'line-desktop --reinstall' or check $LOG_FILE."
  exit 1
fi

is_line_running() {
  local pid_dir cmd env_prefix
  for pid_dir in /proc/[0-9]*; do
    [ -r "$pid_dir/cmdline" ] && [ -r "$pid_dir/environ" ] || continue
    cmd="$(tr '\0' ' ' < "$pid_dir/cmdline" 2>/dev/null || true)"
    case "$cmd" in
      *\\LINE.exe*|*/LINE.exe*)
        env_prefix="$(tr '\0' '\n' < "$pid_dir/environ" 2>/dev/null | sed -n 's/^WINEPREFIX=//p' | head -n 1 || true)"
        if [ "$env_prefix" = "$PREFIX" ]; then
          return 0
        fi
        ;;
    esac
  done
  return 1
}

# If LINE is already running in this prefix, invoke it directly to restore the window
# without running prefix maintenance or blocking on wineserver -w.
if is_line_running; then
  if [ "$USE_WAYLAND" -eq 0 ]; then
    exec env -u WAYLAND_DISPLAY XDG_SESSION_TYPE=x11 "${GL_ENV[@]}" "${GL_WRAPPER[@]}" wine "$LINE_EXE"
  else
    exec env DISPLAY="" "${GL_ENV[@]}" "${GL_WRAPPER[@]}" wine "$LINE_EXE"
  fi
fi

# Clear any orphaned background Wine processes (e.g. stale LineCall.exe / winedevice.exe)
# left over from a previous session before updating registry and starting a fresh LINE instance.
wineserver -k >>"$LOG_FILE" 2>&1 || true

# Flush registry writes; if anything keeps wineserver alive past 3s, reset it.
apply_thai_fonts_and_registry
if ! timeout 3 wineserver -w >>"$LOG_FILE" 2>&1; then
  wineserver -k >>"$LOG_FILE" 2>&1 || true
fi
for reg in "$PREFIX/system.reg" "$PREFIX/user.reg"; do
  if [ -f "$reg" ]; then
    sed -i '/NotoColorEmoji/Id' "$reg" 2>/dev/null || true
  fi
done
ensure_dlls_signed

is_line_session_active() {
  local pid_dir cmd env_prefix
  for pid_dir in /proc/[0-9]*; do
    [ -r "$pid_dir/cmdline" ] && [ -r "$pid_dir/environ" ] || continue
    cmd="$(tr '\0' ' ' < "$pid_dir/cmdline" 2>/dev/null || true)"
    case "$cmd" in
      *\\LINE.exe*|*/LINE.exe*|*\\LineLauncher.exe*|*/LineLauncher.exe*|*\\LineUpdater.exe*|*/LineUpdater.exe*|*\\LineInst.exe*|*/LineInst.exe*)
        env_prefix="$(tr '\0' '\n' < "$pid_dir/environ" 2>/dev/null | sed -n 's/^WINEPREFIX=//p' | head -n 1 || true)"
        if [ "$env_prefix" = "$PREFIX" ]; then
          return 0
        fi
        ;;
    esac
  done
  return 1
}

wait_for_line_exit_and_cleanup() {
  # LineLauncher.exe exits quickly after spawning LINE.exe; wait briefly for LINE.exe to appear.
  local waited=0
  while [ "$waited" -lt 30 ]; do
    if is_line_session_active; then
      break
    fi
    sleep 0.5
    waited=$((waited + 1))
  done

  while is_line_session_active; do
    sleep 2
  done

  # LINE.exe has exited (e.g. via Quit). Flush Wine state briefly, then shut down lingering
  # background processes (LineCall.exe / LineMediaPlayer.exe / winedevice.exe / wineserver).
  if ! timeout 2 wineserver -w 2>/dev/null; then
    wineserver -k 2>/dev/null || true
  fi
}

if [ "$USE_WAYLAND" -eq 0 ] && [ -n "${DISPLAY:-}" ]; then
  start_shadow_fix
  env -u WAYLAND_DISPLAY XDG_SESSION_TYPE=x11 "${GL_ENV[@]}" "${GL_WRAPPER[@]}" wine "$LINE_EXE" || true
  wait_for_line_exit_and_cleanup
elif [ "$USE_WAYLAND" -eq 0 ]; then
  env -u WAYLAND_DISPLAY XDG_SESSION_TYPE=x11 "${GL_ENV[@]}" "${GL_WRAPPER[@]}" wine "$LINE_EXE" || true
  wait_for_line_exit_and_cleanup
else
  env DISPLAY="" "${GL_ENV[@]}" "${GL_WRAPPER[@]}" wine "$LINE_EXE" || true
  wait_for_line_exit_and_cleanup
fi
