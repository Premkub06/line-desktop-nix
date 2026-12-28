# line-desktop-nix

Standalone Nix Flake for running the official Windows **LINE Desktop** client on **Linux** inside an isolated 64-bit Wine Staging prefix — pre-configured so **chat, Thai input (`fcitx5`), Color Emoji, Voice/Video Calls, and Photo/Video Viewer** work out of the box without polluting host system packages.

> [!NOTE]
> **Unofficial community wrapper.** No LINE binaries are bundled or redistributed in this repository — `LineInst.exe` is downloaded directly from LINE's official CDN (`desktop.line-scdn.net`) on first launch.

## Screenshots

| LINE Desktop (LINE Seed Sans TH) | Native Linux File Picker (XDG Portal) | Voice & Video Call (`LineCall.exe`) |
| :---: | :---: | :---: |
| ![LINE Desktop Chat](docs/screenshots/chat.png) | ![Native Linux File Picker](docs/screenshots/file-picker.png) | ![Voice and Video Call](docs/screenshots/call.png) |

## Features & Fixes Included

- **LINE 26.1+ `NO_SIGNATURE` fix**: Automatically generates a local self-signed certificate and Authenticode-signs Wine's `system32` & `syswow64` DLLs in parallel via `openssl` + `osslsigncode` (~2–3 seconds, re-runs automatically after Wine upgrades).
- **`Qt6Core.dll` crash fix + Color Emoji & Symbol Fallback**: Uses an isolated `FONTCONFIG_FILE` so Wine 11.x never scans `NotoColorEmoji.ttf`, patches **Twemoji Mozilla** (COLRv0) with valid base-glyph outlines (`shim/twemoji-outline-patch.py`) plus newer Unicode 15+ emoji from Noto Emoji (`shim/emoji-merge-patch.py`), and builds `LineFallback.ttf` (`shim/font-fallback-patch.py`, DejaVu Sans + Noto decorative scripts) so special characters in usernames/chats never render as boxes.
- **Voice/Video Calls (`LineCall.exe`) & Photo/Video Viewer (`LineMediaPlayer.exe`)**: Cross-compiles a 64-bit `dwrite.dll` shim (`ProcessImageFileMapping` hook for Wine bug #61040 + Qt6 color-glyph fix) and sets per-app DLL overrides (`dcomp=""`, `msvcp140*`, `vcruntime140*`).
- **LINE Seed Sans TH & Thai IME (`fcitx5` / `IBus`)**: Bundles LINE's official **LINE Seed Sans TH** font (switchable via `--ui-font noto`) with RGB subpixel smoothing (gamma 1400) and automatic host IME detection (`fcitx5`, `IBus`, or XKB) over XWayland (`XDG_SESSION_TYPE=x11`, `WINE_D3D_CONFIG=renderer=gl`).
- **Native Linux File Picker & Host File Manager**: Replaces Wine's built-in file dialogs and Wine Explorer with your Linux desktop's native tools — **Attach File / Save As** invoke `org.freedesktop.portal.FileChooser` (`shim/portal-file-dialog.c`, falling back to `kdialog`/`zenity`) via a custom COM `IFileOpenDialog`/`IFileSaveDialog` DLL (`shim/file-dialog.c`), and **Open File / Open Folder** launches your host default app / file manager (`Dolphin`, `Nautilus`, `Thunar`, etc. with file highlighting via `org.freedesktop.FileManager1` / `xdg-open` and `shim/explorer-xdg.c`).
- **XWayland Shadow & KDE Taskbar Icon Fix**: Automatically runs a lightweight XCB helper (`shim/line-shadow-fix.c`) scoped to LINE's lifetime to hide LINE's floating ghost shadow windows when switching apps and bind `_KDE_NET_WM_DESKTOP_FILE` so KDE Plasma Taskbar always displays the LINE icon.
- **GPU Ready Out of the Box**: Bundles Mesa + `libglvnd` by default so **Intel, AMD, hybrid NVIDIA laptops, NVIDIA-only desktops (via `llvmpipe`), and VMs all work for Video Calls without extra wrappers**; optional `LINE_DESKTOP_GL_WRAPPER=nixglhost` override is also supported.

---

## Quick Install (Recommended)

Works on any `x86_64` Linux distribution:

```bash
curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash
```

What [`install.sh`](./install.sh) does automatically:
- Installs Nix (after confirmation) if not installed, and enables `nix-daemon.socket` if inactive
- Installs or upgrades `line-desktop` in your user Nix profile
- Adds the **LINE** Start Menu shortcut & icon (`~/.local/share/applications/line-desktop.desktop`)
- Automatically cleans unused build-time tools (`MinGW`, `Python/fontTools`, `unzip`) via `nix store gc` (pass `--no-gc` to skip)

Useful installer flags:
```bash
# Update to the latest version anytime (keeps your LINE login & chats)
curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash -s -- --update

# Clean build-time tools & old profile versions anytime to free disk space
curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash -s -- --clean

# Uninstall & reclaim Nix store space (keeps chats; add --purge to also delete ~/.local/share/line-desktop-nix)
curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash -s -- --uninstall
```

---

## Manual Install (Nix CLI / Flake)

### Try immediately without installing
```bash
nix run github:Premkub06/line-desktop-nix
```

### Install for your user & update anytime
```bash
nix profile install github:Premkub06/line-desktop-nix#line-desktop

# Add Start Menu icon (.desktop)
line-desktop --install-desktop

# Update later (keeps your LINE login & chats)
nix profile upgrade line-desktop
```

### Clone locally & build
```bash
git clone https://github.com/Premkub06/line-desktop-nix.git
cd line-desktop-nix
./install.sh --local
```

### Declarative Flake module (`flake.nix`)
```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    line-desktop = {
      url = "github:Premkub06/line-desktop-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, line-desktop, ... }: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        line-desktop.nixosModules.default
        ./configuration.nix
      ];
    };
  };
}
```

---

## CLI Options

```bash
line-desktop                     # Launch LINE (runs first-time setup automatically)
line-desktop --ui-font line-seed # Use LINE Seed Sans TH UI font (default)
line-desktop --ui-font noto      # Switch UI font to Noto Sans / Noto Sans Thai
line-desktop --dpi 144           # Set Wine DPI scaling (96, 120, 144, 192)
line-desktop --install-desktop   # Install user Start Menu shortcut & icon
line-desktop --uninstall-desktop # Remove user Start Menu shortcut & icon
line-desktop --resign            # Force re-install dwrite shim & re-sign Wine DLLs
line-desktop --reinstall         # Re-download & run official LineInst.exe (keeps chats)
line-desktop --reset             # Wipe ~/.local/share/line-desktop-nix and reinstall fresh
line-desktop --wayland           # Experimental native Wine Wayland driver
line-desktop --no-nixgl          # Skip automatic nixGL/Mesa override
line-desktop --winecfg           # Open winecfg inside the isolated LINE prefix
```

## Troubleshooting

- **Voice/Video Calls**: Check that PipeWire/PulseAudio sees your mic & speaker (`line-desktop --winecfg` → Audio tab). If clicking Call stops responding after LINE has been open for hours, run `pkill -f LineCall.exe` and click Call again.
- **Reclaim build-time disk space**: Run `curl -fsSL https://raw.githubusercontent.com/Premkub06/line-desktop-nix/main/install.sh | bash -s -- --clean` (or `nix-collect-garbage -d`) to free build-only tools (`MinGW`, `Python/fontTools`) and old versions while keeping `line-desktop` working.
- **Fallback to Wine's built-in file picker**: `LINE_NATIVE_FILE_DIALOG=0 line-desktop`
- **Opt into host NVIDIA OpenGL wrapper (`nixglhost`)**: `LINE_DESKTOP_GL_WRAPPER=nixglhost line-desktop`
- **Custom prefix path**: `LINE_DESKTOP_PREFIX=/path/to/prefix line-desktop`
- **Wine debug logs**: `WINEDEBUG=err+all line-desktop` (setup log: `~/.local/share/line-desktop-nix/setup.log`)

## Credits & License

- MIT License — see [LICENSE](./LICENSE).
- `shim/dwrite-colorfix.c`, `shim/image-mapping.c`, `shim/twemoji-outline-patch.py`, `shim/emoji-merge-patch.py`, `shim/font-fallback-patch.py`, and `shim/line-shadow-fix.c` are adapted from [Namnarak/line-linux-helper](https://github.com/Namnarak/line-linux-helper) (MIT License).
- **Twemoji Mozilla** color emoji: emoji art by Twitter (CC-BY 4.0), COLR font by Mozilla (Apache-2.0); newer emoji outlines from **Noto Emoji** (SIL OFL 1.1).
- **LINE Symbols Fallback**: built at package time from **DejaVu Sans** (Bitstream Vera/Arev) and **Noto** script fonts (SIL OFL 1.1).
- **LINE Seed Sans TH**: official LINE typeface (SIL Open Font License 1.1).
