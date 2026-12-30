{
  lib,
  stdenv,
  pkg-config,
  qt6,
  kdePackages,
  nixConfDir ? "/home/Yuhw/nix-conf",
}:

stdenv.mkDerivation {
  pname = "nix-updater-tray";
  version = "1.1.0";

  dontUnpack = true;

  nativeBuildInputs = [
    pkg-config
    qt6.wrapQtAppsHook
  ];
  buildInputs = [
    qt6.qtbase
    qt6.qtwayland
    kdePackages.kcolorscheme
    kdePackages.kconfig
  ];

  buildPhase = ''
    runHook preBuild
    $CXX -std=c++20 -O2 -fPIC \
      -DNIX_CONF_DIR='"${nixConfDir}"' \
      -DNIX_UPDATER_ICON_DIR="\"$out/share/nix-updater\"" \
      $(pkg-config --cflags Qt6Widgets Qt6Network) \
      -I${kdePackages.kcolorscheme.dev}/include/KF6/KColorScheme \
      -I${kdePackages.kconfig.dev}/include/KF6/KConfigCore \
      -I${kdePackages.kconfig.dev}/include/KF6/KConfigGui \
      -I${kdePackages.kconfig.dev}/include/KF6/KConfig \
      ${./nix-updater-tray.cpp} -o nix-updater-tray \
      $(pkg-config --libs Qt6Widgets Qt6Network) \
      -L${kdePackages.kcolorscheme}/lib -lKF6ColorScheme \
      -L${kdePackages.kconfig}/lib -lKF6ConfigCore -lKF6ConfigGui
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 nix-updater-tray "$out/bin/nix-updater-tray"
    install -Dm644 ${./nix-updater-tray.svg} "$out/share/nix-updater/nix-updater-tray.svg"
    install -Dm644 ${./nix-updater-tray-update.svg} "$out/share/nix-updater/nix-updater-tray-update.svg"
    install -Dm644 ${./nix-updater-tray.desktop} "$out/share/applications/nix-updater-tray.desktop"
    install -Dm644 ${./nix-updater-tray.svg} "$out/share/icons/hicolor/scalable/apps/nix-updater-tray.svg"
    runHook postInstall
  '';

  meta = {
    description = "System tray updater for the NixOS flake (nix flake update + nixos-rebuild switch)";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "nix-updater-tray";
  };
}
