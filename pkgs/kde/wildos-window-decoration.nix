{
  lib,
  stdenvNoCC,
}:

# Decoração de janela QML do KWin ("Wild OS Glass") com barra escura
# translúcida, cantos arredondados e botões redondos (chevron baixo/cima/X)
# no estilo da janela de loading do Wild OS. As cores vêm do esquema de
# cores do KDE (Material You do wallpaper).
stdenvNoCC.mkDerivation {
  pname = "wildos-window-decoration";
  version = "1.0.0";

  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/share/kwin/decorations"
    cp -r ${./wildos-window-decoration} "$out/share/kwin/decorations/wildosglass"
    runHook postInstall
  '';

  meta = {
    description = "Wild OS Glass KWin window decoration";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
}
