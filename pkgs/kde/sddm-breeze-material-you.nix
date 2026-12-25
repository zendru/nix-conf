{
  stdenv,
  kdePackages,
}:

stdenv.mkDerivation {
  pname = "sddm-breeze-material-you";
  version = "1";

  dontUnpack = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/share/sddm/themes/breeze-material-you"
    cp -r ${kdePackages.plasma-desktop}/share/sddm/themes/breeze/. \
      "$out/share/sddm/themes/breeze-material-you/"
    chmod -R u+w "$out"

    # O wallpaper é copiado pro /var/lib/sddm no activation do sistema
    # (o home do usuário não é legível pelo usuário sddm).
    sed -i 's|^background=.*|background=/var/lib/sddm/wallpaper.png|' \
      "$out/share/sddm/themes/breeze-material-you/theme.conf"

    runHook postInstall
  '';

  meta = {
    description = "Breeze SDDM theme using the desktop wallpaper";
    platforms = [ "x86_64-linux" ];
  };
}
