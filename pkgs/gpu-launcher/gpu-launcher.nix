{
  lib,
  stdenv,
  pkg-config,
  qt6,
}:

stdenv.mkDerivation {
  pname = "gpu-launcher";
  version = "1.0.0";

  dontUnpack = true;

  nativeBuildInputs = [
    pkg-config
    qt6.wrapQtAppsHook
  ];
  buildInputs = [
    qt6.qtbase
    qt6.qtwayland
  ];

  buildPhase = ''
    runHook preBuild
    $CXX -std=c++20 -O2 -fPIC \
      $(pkg-config --cflags Qt6Widgets) \
      ${./gpu-launcher.cpp} -o gpu-launcher \
      $(pkg-config --libs Qt6Widgets)
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 gpu-launcher "$out/bin/gpu-launcher"
    install -Dm644 ${./gpu-launcher.desktop} "$out/share/applications/gpu-launcher.desktop"
    install -Dm644 ${./gpu-launcher.svg} "$out/share/icons/hicolor/scalable/apps/gpu-launcher.svg"
    runHook postInstall
  '';

  meta = {
    description = "Mini launcher Qt para abrir aplicativos escolhendo entre RX 5500 XT e RX 7600";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "gpu-launcher";
  };
}
