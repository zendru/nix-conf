{
  lib,
  stdenvNoCC,
  adw-gtk3,
}:

# Tema GTK "Wild OS Glass": usa a base estrutural do adw-gtk3 (widgets,
# métricas, libadwaita.css) e ganha a camada translúcida/azulada do Wild OS
# via CSS gerado pelo kde-material-you-gtk em ~/.config/gtk-*/colors.css.
# O nome do tema aparece no KDE como Wild OS Glass (claro/escuro).
stdenvNoCC.mkDerivation {
  pname = "wildos-glass-gtk-theme";
  version = "1.0.0";

  dontUnpack = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/share/themes" "$out/share/wildos-glass"
    cp -r ${adw-gtk3}/share/themes/adw-gtk3 "$out/share/themes/wildos-glass"
    cp -r ${adw-gtk3}/share/themes/adw-gtk3-dark "$out/share/themes/wildos-glass-dark"

    substituteInPlace "$out/share/themes/wildos-glass/index.theme" \
      --replace-fail 'Name=adw-gtk3' 'Name=Wild OS Glass' \
      --replace-fail 'GtkTheme=adw-gtk3' 'GtkTheme=wildos-glass' \
      --replace-fail 'Comment=adw-gtk3 theme' 'Comment=Wild OS Glass (base adw-gtk3 + Material You)'
    substituteInPlace "$out/share/themes/wildos-glass-dark/index.theme" \
      --replace-fail 'Name=adw-gtk3-dark' 'Name=Wild OS Glass Dark' \
      --replace-fail 'GtkTheme=adw-gtk3-dark' 'GtkTheme=wildos-glass-dark' \
      --replace-fail 'Comment=adw-gtk3-dark theme' 'Comment=Wild OS Glass Dark (base adw-gtk3 + Material You)'

    cp ${./wildos-glass-gtk3.css} "$out/share/wildos-glass/gtk3.css"
    cp ${./wildos-glass-gtk4.css} "$out/share/wildos-glass/gtk4.css"

    runHook postInstall
  '';

  meta = {
    description = "Wild OS Glass GTK theme (adw-gtk3 base with translucent Material You glass layer)";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
}
