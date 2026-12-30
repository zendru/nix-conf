{
  stdenv,
  cmake,
  ninja,
  qt6,
  kdePackages,
}:

stdenv.mkDerivation {
  pname = "umbriel-qt-platformtheme";
  version = "1.0.0";
  src = ./.;

  dontWrapQtApps = true;

  nativeBuildInputs = [
    cmake
    ninja
  ];

  buildInputs = [
    qt6.qtbase
    kdePackages.kcolorscheme
    kdePackages.kconfig
    kdePackages.kiconthemes
  ];
}