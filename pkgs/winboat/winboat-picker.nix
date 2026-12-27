{
  lib,
  stdenv,
  pkg-config,
  qt6,
}:

# Seletor gráfico de apps do Windows: barra de pesquisa + grade de ícones.
# Lê do stdin um JSON (nome, caminho, ícone em base64 ou nome de ícone do
# tema) e imprime no stdout o índice escolhido; usado pelo winboat-rdp.
stdenv.mkDerivation {
  pname = "winboat-picker";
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
      ${./winboat-picker.cpp} -o winboat-picker \
      $(pkg-config --libs Qt6Widgets)
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 winboat-picker "$out/bin/winboat-picker"
    runHook postInstall
  '';

  meta = {
    description = "Searchable icon picker for Windows apps launched through WinBoat and Wild OS wildos-rdp";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "winboat-picker";
  };
}
