{
  lib,
  stdenv,
  pkg-config,
  qt6,
  python3,
  kdePackages,
  nixConfDir ? "/home/Yuhw/nix-conf",
}:

stdenv.mkDerivation {
  pname = "nix-package-browser";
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
      -DNIX_PACKAGE_BROWSER_INDEXER="\"$out/libexec/nix-package-browser-index\"" \
      $(pkg-config --cflags Qt6Widgets) \
      -I${kdePackages.kcolorscheme.dev}/include/KF6/KColorScheme \
      -I${kdePackages.kconfig.dev}/include/KF6/KConfigCore \
      -I${kdePackages.kconfig.dev}/include/KF6/KConfigGui \
      -I${kdePackages.kconfig.dev}/include/KF6/KConfig \
      ${./nix-package-browser.cpp} -o nix-package-browser \
      $(pkg-config --libs Qt6Widgets) \
      -L${kdePackages.kcolorscheme}/lib -lKF6ColorScheme \
      -L${kdePackages.kconfig}/lib -lKF6ConfigCore -lKF6ConfigGui
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 nix-package-browser "$out/bin/nix-package-browser"
    install -Dm755 ${./nix-package-browser-index.py} "$out/libexec/nix-package-browser-index"
    substituteInPlace "$out/libexec/nix-package-browser-index" \
      --replace-fail '#!/usr/bin/env python3' "#!${python3}/bin/python3"
    install -Dm644 ${./nix-package-browser.desktop} "$out/share/applications/nix-package-browser.desktop"
    install -Dm644 ${./nix-package-browser.svg} "$out/share/icons/hicolor/scalable/apps/nix-package-browser.svg"
    runHook postInstall
  '';

  meta = {
    description = "Search nixpkgs, chaotic and flake packages with copyable install commands";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "nix-package-browser";
  };
}
