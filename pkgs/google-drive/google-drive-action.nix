{
  lib,
  stdenv,
  pkg-config,
  qt6,
  kdePackages,
}:

stdenv.mkDerivation {
  pname = "wildos-google-drive-action";
  version = "1.0.0";

  dontUnpack = true;
  dontWrapQtApps = true;

  nativeBuildInputs = [
    pkg-config
    qt6.qtbase
  ];
  buildInputs = [
    qt6.qtbase
    kdePackages.kio
    kdePackages.kcoreaddons
  ];

  buildPhase = ''
    runHook preBuild
    mkdir -p build
    cp ${./google-drive-action.cpp} build/google-drive-action.cpp
    cp ${./google-drive-action.json} build/google-drive-action.json
    cd build
    ${qt6.qtbase}/libexec/moc \
      -I${kdePackages.kio.dev}/include/KF6/KIOWidgets \
      -I${kdePackages.kio.dev}/include/KF6/KIOCore \
      -I${kdePackages.kcoreaddons.dev}/include/KF6/KCoreAddons \
      google-drive-action.cpp -o google-drive-action.moc
    $CXX -std=c++20 -O2 -fPIC -shared \
      -DQT_NO_KEYWORDS \
      $(pkg-config --cflags Qt6Widgets Qt6Core) \
      -I${kdePackages.kio.dev}/include/KF6/KIO \
      -I${kdePackages.kio.dev}/include/KF6/KIOCore \
      -I${kdePackages.kio.dev}/include/KF6/KIOWidgets \
      -I${kdePackages.kcoreaddons.dev}/include/KF6/KCoreAddons \
      google-drive-action.cpp -o google-drive-action.so \
      $(pkg-config --libs Qt6Widgets Qt6Core) \
      -L${kdePackages.kio}/lib -lKF6KIOWidgets -lKF6KIOCore \
      -L${kdePackages.kcoreaddons}/lib -lKF6CoreAddons
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 google-drive-action.so \
      "$out/lib/qt-6/plugins/kf6/kfileitemaction/google-drive-action.so"
    runHook postInstall
  '';

  meta = {
    description = "KFileItemAction plugin: Google Drive share action only inside ~/GoogleDrive";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
}
