{
  lib,
  stdenv,
  fetchzip,
  cmake,
  qt6,
  kdePackages,
  kdeEcm ? kdePackages.extra-cmake-modules,
  kcgroups-dmemcg,
}:

stdenv.mkDerivation {
  pname = "plasma-foreground-booster";
  version = "0.2-unstable-2026-12-10";

  # KDE Plasma companion that moves the focused window into the dmem-boosted
  # cgroup (SteamOS/Valve VRAM priority work).
  src = fetchzip {
    url = "https://github.com/pixelcluster/kcgroups/archive/295961729f8eccbbbd2b81af12f04291318225fa.tar.gz";
    hash = "sha256-WnljWeYjcPBF9wJL6SY6ZBTVmIQkBakHCs4xkmAxx+E=";
  };

  postPatch = ''
    substituteInPlace plasma-foreground-booster.service.in \
      --replace-fail '/usr/bin/kde-systemd-start-condition' '${kdePackages.plasma-workspace}/bin/kde-systemd-start-condition'
  '';

  postInstall = ''
    # Started by the NixOS systemd user unit instead.
    rm -f $out/etc/xdg/autostart/org.kde.foreground-booster.desktop
  '';

  nativeBuildInputs = [
    cmake
    kdeEcm
    qt6.wrapQtAppsHook
  ];

  buildInputs = [
    qt6.qtbase
    qt6.qtdeclarative
    qt6.qtwayland
    kdePackages.kconfig
    kdePackages.kdbusaddons
    kdePackages.ki18n
    kdePackages.kio
    kdePackages.kjobwidgets
    kdePackages.kservice
    kdePackages.kwindowsystem
    kdePackages.kitemmodels
    kdePackages.plasma-activities
    kdePackages.plasma-workspace
    kdePackages.plasma-workspace.dev
    kcgroups-dmemcg
  ];

  cmakeFlags = [
    "-DBUILD_TESTING=OFF"
  ];

  meta = {
    description = "KDE Plasma utility that prioritizes VRAM for the foreground application via the dmem cgroup";
    homepage = "https://github.com/pixelcluster/kcgroups";
    license = lib.licenses.lgpl21Plus;
    mainProgram = "foreground_booster";
    platforms = lib.platforms.linux;
  };
}
