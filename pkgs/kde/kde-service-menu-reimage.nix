{
  lib,
  stdenv,
  fetchzip,
  makeWrapper,
  imagemagick,
  jhead,
  libwebp,
  kdePackages,
  qt6,
}:

stdenv.mkDerivation {
  pname = "kde-service-menu-reimage";
  version = "26.01.04";

  # BigLinux: https://github.com/biglinux/kde-service-menu-reimage
  src = fetchzip {
    url = "https://github.com/biglinux/kde-service-menu-reimage/archive/48251f0ac3ffa3867bb4d0de3a3224d6c8bf884b.tar.gz";
    hash = "sha256-ti4kacvm0LXBJpjPjo8LWvcXppAcgAgIOHd8sIOKfOk=";
  };

  nativeBuildInputs = [ makeWrapper ];

  dontBuild = true;

  # O menu de wallpaper foi escrito para Plasma 5; aponta para os
  # binários do Plasma 6.
  postPatch = ''
    substituteInPlace kde-service-menu-reimage/usr/share/kio/servicemenus/SetAsWallpaperAndLockScreen.desktop \
      --replace-fail 'qdbus ' '${qt6.qttools}/bin/qdbus ' \
      --replace-fail 'kwriteconfig5' '${kdePackages.kconfig}/bin/kwriteconfig6'
  '';

  installPhase = ''
    runHook preInstall

    install -Dm755 kde-service-menu-reimage/usr/bin/reimage-kdialog "$out/bin/reimage-kdialog"
    install -d "$out/share/kio/servicemenus"
    install -m644 kde-service-menu-reimage/usr/share/kio/servicemenus/*.desktop \
      "$out/share/kio/servicemenus/"

    wrapProgram "$out/bin/reimage-kdialog" \
      --prefix PATH : ${
        lib.makeBinPath [
          imagemagick
          jhead
          libwebp
          kdePackages.kdialog
          qt6.qttools
        ]
      }

    runHook postInstall
  '';

  meta = {
    description = "KDE service menus to manipulate images and their metadata from Dolphin";
    homepage = "https://github.com/biglinux/kde-service-menu-reimage";
    license = lib.licenses.gpl3Plus;
    mainProgram = "reimage-kdialog";
    platforms = lib.platforms.linux;
  };
}
