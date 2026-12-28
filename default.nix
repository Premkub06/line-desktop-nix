{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  runCommand,
  pkgsCross,
  pkg-config,
  libxcb,
  python3,
  unzip,
  util-linux,
  writeText,
  writeShellApplication,
  wineWow64Packages,
  winetricks,
  curl,
  coreutils,
  findutils,
  gnused,
  fontconfig,
  openssl,
  osslsigncode,
  zenity,
  kdePackages,
  xdg-utils,
  dbus,
  mesa,
  libglvnd,
  tlwg,
  sarabun-font,
  noto-fonts,
  noto-fonts-monochrome-emoji,
  ibm-plex,
  liberation_ttf,
  dejavu_fonts,
}:
let
  mingwCc = pkgsCross.mingw-msvcrt-x86_64.buildPackages.gcc;

  # Substitute @key@ placeholders in a static template file without IFD
  renderTemplate =
    path: vars:
    builtins.replaceStrings
      (map (k: "@${k}@") (builtins.attrNames vars))
      (map builtins.toString (builtins.attrValues vars))
      (builtins.readFile path);

  # Cross-compiled 64-bit Windows dwrite.dll shim:
  # 1. Hooks NtQueryInformationProcess(ProcessImageFileMapping) (Wine bug #61040) so LINE 26.7+
  #    accepts named-pipe connections from LineCall.exe (voice/video calls) & LineMediaPlayer.exe.
  # 2. Fixes Qt6 IDWriteColorGlyphRunEnumerator::GetCurrentRun E_NOT_VALID_STATE for color emoji.
  dwriteShim = runCommand "line-desktop-dwrite-shim" { nativeBuildInputs = [ mingwCc ]; } ''
    mkdir -p "$out"
    x86_64-w64-mingw32-gcc -shared -s -O2 -mcx16 \
      -o "$out/dwrite.dll" \
      ${./shim/dwrite-colorfix.c} \
      ${./shim/image-mapping.c}
  '';

  # Cross-compiled 64-bit explorer.exe shim:
  # Forwards Wine's internal /desktop & /factory calls to explorer_real.exe, while routing
  # LINE's "Open folder" (`explorer /select, C:\...`) to the host Linux File Manager.
  explorerShim = runCommand "line-desktop-explorer-shim" { nativeBuildInputs = [ mingwCc ]; } ''
    mkdir -p "$out"
    x86_64-w64-mingw32-gcc -mwindows -municode -s -O2 \
      -o "$out/explorer.exe" \
      ${./shim/explorer-xdg.c} \
      -lshell32
  '';

  # 64-bit COM InprocServer32 File Dialog DLL (CLSID_FileOpenDialog / CLSID_FileSaveDialog)
  fileDialogShim = runCommand "line-desktop-file-dialog-shim" { nativeBuildInputs = [ mingwCc ]; } ''
    mkdir -p "$out"
    x86_64-w64-mingw32-gcc -shared -s -O2 -Wall -Wextra \
      -o "$out/line_filedlg.dll" \
      ${./shim/file-dialog.c} \
      -lole32 -lshell32 -luuid
  '';

  # Lightweight X11/XWayland XCB helper:
  # 1. Hides LINE's floating borderless shadow windows so they don't ghost over other apps.
  # 2. Sets _KDE_NET_WM_DESKTOP_FILE="line-desktop" so KDE Plasma Taskbar shows the icon.
  lineShadowFix =
    runCommand "line-desktop-shadow-fix"
      {
        nativeBuildInputs = [
          stdenv.cc
          pkg-config
        ];
        buildInputs = [ libxcb ];
      }
      ''
        mkdir -p "$out/bin"
        $CC -O2 -Wall -Wextra ${./shim/line-shadow-fix.c} \
          $(pkg-config --cflags --libs xcb) \
          -o "$out/bin/line-shadow-fix"
      '';

  # XDG Desktop Portal FileChooser helper (org.freedesktop.portal.FileChooser via libdbus-1)
  portalFileDialog =
    runCommand "line-desktop-portal-file-dialog"
      {
        nativeBuildInputs = [
          stdenv.cc
          pkg-config
        ];
        buildInputs = [ dbus ];
      }
      ''
        mkdir -p "$out/bin"
        $CC -O2 -Wall -Wextra ${./shim/portal-file-dialog.c} \
          $(pkg-config --cflags --libs dbus-1) \
          -o "$out/bin/line-portal-file-dialog"
      '';

  # Twemoji Mozilla COLRv0 color emoji (CC-BY 4.0 art / Apache-2.0 font), patched at build time
  # so every base glyph has a composite outline with valid bounds for LINE's Qt6 DirectWrite path.
  twemojiRaw = fetchurl {
    url = "https://github.com/mozilla/twemoji-colr/releases/download/v0.7.0/Twemoji.Mozilla.ttf";
    sha256 = "6d90152ee0d29e82fe2a87793af5aa4b7ad13e6538360889e141e81ed299ee8e";
  };

  twemojiOutlined =
    runCommand "line-desktop-twemoji-outlined"
      { nativeBuildInputs = [ (python3.withPackages (ps: [ ps.fonttools ])) ]; }
      ''
        mkdir -p "$out"
        python3 ${./shim/twemoji-outline-patch.py} ${twemojiRaw} "$out/Twemoji.Mozilla.ttf"
        python3 ${./shim/emoji-merge-patch.py} "$out/Twemoji.Mozilla.ttf" \
          ${noto-fonts-monochrome-emoji}/share/fonts/noto/NotoEmoji.ttf \
          "$out/Twemoji.Mozilla.merged.ttf"
        mv "$out/Twemoji.Mozilla.merged.ttf" "$out/Twemoji.Mozilla.ttf"
      '';

  # Broad symbol + decorative script fallback font (DejaVu Sans + Noto script fonts)
  fallbackFont =
    runCommand "line-desktop-fallback-font"
      { nativeBuildInputs = [ (python3.withPackages (ps: [ ps.fonttools ])) ]; }
      ''
        mkdir -p "$out"
        python3 ${./shim/font-fallback-patch.py} \
          ${dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf \
          "$out/LineFallback.ttf" \
          $(find ${noto-fonts}/share/fonts/noto -maxdepth 1 -type f \( \
            -name 'NotoSansJavanese.ttf' -o -name 'NotoSerifTibetan.ttf' -o -name 'NotoSansMyanmar.ttf' \
            -o -name 'NotoSansLao.ttf' -o -name 'NotoSansKhmer.ttf' -o -name 'NotoSansBalinese.ttf' \
            -o -name 'NotoSansTaiTham.ttf' -o -name 'NotoSansCham.ttf' -o -name 'NotoSansKayahLi.ttf' \
            -o -name 'NotoSansSundanese.ttf' \) | sort)
      '';

  # Official LINE Seed Sans TH (SIL OFL 1.1) from seed.line.me for crisp native LINE Thai/Latin UI.
  lineSeedSansThZip = fetchurl {
    url = "https://seed.line.me/src/images/fonts/LINE_Seed_Sans_TH.zip";
    sha256 = "9ec666c8b0a325bb24c749cc17bee8dd76ab718a5ca78f8a22930d3d4a60778d";
  };

  lineSeedSansTh =
    runCommand "line-seed-sans-th"
      { nativeBuildInputs = [ unzip ]; }
      ''
        mkdir -p "$out/share/fonts/truetype"
        unzip -q -j ${lineSeedSansThZip} 'LINE_Seed_Sans_TH_V1.003/Desktop/TTF/*.ttf' \
          -d "$out/share/fonts/truetype"
      '';

  # Isolated Fontconfig for LINE's Wine process (excludes host NotoColorEmoji.ttf to prevent Qt6 crash)
  lineFontConfig = writeText "line-desktop-fonts.conf" (
    renderTemplate ./assets/fonts.conf {
      inherit
        lineSeedSansTh
        tlwg
        ;
      sarabunFont = sarabun-font;
      notoFonts = noto-fonts;
      ibmPlex = ibm-plex;
      liberationTtf = liberation_ttf;
    }
  );

  # Host Linux default-application opener invoked by Wine ShellExecute / explorer.exe shim
  lineXdgOpen = writeShellApplication {
    name = "line-xdg-open";
    runtimeInputs = [
      coreutils
      wineWow64Packages.stagingFull
    ];
    text = renderTemplate ./scripts/line-xdg-open.sh {
      inherit dbus;
      xdgUtils = xdg-utils;
    };
  };

  # File dialog bridge invoked by line_filedlg.dll (XDG Desktop Portal primary, kdialog/zenity fallback)
  lineFileDialog = writeShellApplication {
    name = "line-file-dialog";
    runtimeInputs = [
      coreutils
      wineWow64Packages.stagingFull
    ];
    text = renderTemplate ./scripts/line-file-dialog.sh {
      inherit portalFileDialog zenity;
      kdialog = kdePackages.kdialog;
    };
  };

  # Main CLI & Wine launcher (`line-desktop`)
  lineLauncher = writeShellApplication {
    name = "line-desktop";
    runtimeInputs = [
      wineWow64Packages.stagingFull
      winetricks
      curl
      coreutils
      findutils
      gnused
      util-linux
      fontconfig
      openssl
      osslsigncode
      zenity
      kdePackages.kdialog
    ];
    text = renderTemplate ./scripts/line-desktop.sh {
      inherit
        dwriteShim
        explorerShim
        fileDialogShim
        lineXdgOpen
        lineFileDialog
        lineShadowFix
        lineFontConfig
        twemojiOutlined
        fallbackFont
        lineSeedSansTh
        tlwg
        mesa
        libglvnd
        ;
      wine = wineWow64Packages.stagingFull;
      sarabunFont = sarabun-font;
      notoFonts = noto-fonts;
      ibmPlex = ibm-plex;
      liberationTtf = liberation_ttf;
      lineIconSvg = "${./assets/line-desktop.svg}";
    };
  };
in
stdenvNoCC.mkDerivation {
  pname = "line-desktop";
  version = "0.1.0";

  src = ./assets;
  dontBuild = true;

  installPhase = ''
    mkdir -p $out/bin $out/share/applications $out/share/icons/hicolor/scalable/apps
    ln -s ${lineLauncher}/bin/line-desktop $out/bin/line-desktop
    install -Dm644 line-desktop.desktop \
      $out/share/applications/line-desktop.desktop
    install -Dm644 line-desktop.svg \
      $out/share/icons/hicolor/scalable/apps/line-desktop.svg
  '';

  meta = with lib; {
    description = "LINE Desktop PC client wrapper for Linux (Wine Staging, LINE Seed Sans TH, Twemoji color emoji, Voice/Video Call shim)";
    homepage = "https://line.me";
    license = licenses.mit;
    mainProgram = "line-desktop";
    platforms = [ "x86_64-linux" ];
  };
}
