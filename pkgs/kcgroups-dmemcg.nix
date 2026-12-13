{
  lib,
  stdenv,
  fetchzip,
  cmake,
  qt6,
  kdePackages,
  kdeEcm ? kdePackages.extra-cmake-modules,
}:

stdenv.mkDerivation {
  pname = "kcgroups-dmemcg";
  version = "5.73.0-unstable-2026-12-10";

  # Fork of KDE's KCGroups with dmem cgroup support (used by
  # plasma-foreground-booster from SteamOS).
  src = fetchzip {
    url = "https://github.com/pixelcluster/kcgroups/archive/d106f1c8f44c1f231a9050b2bf82a34bb7d5db32.tar.gz";
    hash = "sha256-7AzIoGlcOx5TQAHSpK8Fwlj4EMWvm42NfO3sVwAH00A=";
  };

  # Upstream targets Qt5/KF5. Fedora builds this fork against Qt6/KF6, which
  # only needs a few adjustments.
  postPatch = ''
    substituteInPlace CMakeLists.txt \
      --replace-fail 'find_package(ECM 5.73.0 NO_MODULE)' 'find_package(ECM 6.0 NO_MODULE)' \
      --replace-fail 'include(KDEInstallDirs)' 'set(QT_MAJOR_VERSION 6)
    include(KDEInstallDirs)' \
      --replace-fail 'include(KDEFrameworkCompilerSettings NO_POLICY_SCOPE)' "" \
      --replace-fail 'set(REQUIRED_QT_VERSION 5.11.0)' 'set(REQUIRED_QT_VERSION 6.0.0)'

    # qmake .pri files are Qt5-only and not useful here
    sed -i '/include(ECMGeneratePriFile)/,/DESTINATION ''${ECM_MKSPECS_INSTALL_DIR})/d' CMakeLists.txt

    # VERSION_STRING compatibility variable was dropped in ECM >= 5.83
    substituteInPlace src/CMakeLists.txt \
      --replace-fail 'VERSION ''${KCGROUPS_VERSION_STRING}' 'VERSION ''${KCGROUPS_VERSION}'
  '';

  nativeBuildInputs = [
    cmake
    kdeEcm
    qt6.wrapQtAppsHook
  ];

  buildInputs = [
    qt6.qtbase
  ];

  cmakeFlags = [
    "-DBUILD_TESTING=OFF"
    "-DBUILD_QCH=OFF"
  ];

  meta = {
    description = "KDE library for controlling application cgroups, with dmem (VRAM) controller support";
    homepage = "https://github.com/pixelcluster/kcgroups";
    license = lib.licenses.lgpl21Plus;
    platforms = lib.platforms.linux;
  };
}
