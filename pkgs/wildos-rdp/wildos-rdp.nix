{
  lib,
  stdenv,
  fetchgit,
  cmake,
  pkg-config,
  wayland-scanner,
  qt6,
  kdePackages,
  wayland,
  wayland-protocols,
  freerdp,
  libxkbcommon,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "wildos-rdp";
  version = "0.1.0";

  # https://github.com/wildorigins/wildos — só o cliente RemoteApp do
  # Windows mode (o resto do Wild OS é acoplado ao Debian e ao shell dele).
  src = fetchgit {
    url = "https://github.com/wildorigins/wildos.git";
    rev = "e92658aefa9cb1e88a6e44a2e1bb9335835a2514";
    sparseCheckout = [ "packages/wildos-rdp" ];
    hash = "sha256-lsw7cfeZfy7GO5QoP4enZ1RDTiZCmsXkdYAatUy6Z24=";
  };

  sourceRoot = "${finalAttrs.src.name}/packages/wildos-rdp";

  nativeBuildInputs = [
    cmake
    pkg-config
    wayland-scanner
    qt6.qttools
    qt6.wrapQtAppsHook
  ];

  buildInputs = [
    qt6.qtbase
    qt6.qtwayland
    kdePackages.kconfig
    kdePackages.kwindowsystem
    kdePackages.plasma-wayland-protocols
    wayland
    wayland-protocols
    freerdp
    libxkbcommon
  ];

  cmakeFlags = [
    "-DBUILD_TESTING=OFF"
    # O CMakeLists usa Qt6::GuiPrivate (QPlatformNativeInterface) mas não
    # pede os módulos privados ao find_package; sem isso o configure falha.
    "-DQT_FIND_PRIVATE_MODULES=ON"
  ];

  # Inicializa o WaylandExtras antes das janelas (evita deadlock no primeiro
  # expose com --icon no Qt 6.12) e adiciona --exit-when-idle, usado pelo
  # wrapper para encerrar a conexão quando a última janela do Windows fecha.
  patches = [ ./wildos-rdp-nixos.patch ];

  # As traduções são procuradas em /usr/share/wildos/translations (caminho
  # do pacote Debian). Aponta para a saída do Nix para o pt_BR funcionar.
  postPatch = ''
    substituteInPlace src/main.cpp \
      --replace-fail '"/usr/share/wildos/translations"' '"${placeholder "out"}/share/wildos/translations"'
  '';

  meta = {
    description = "Wild OS Windows mode RemoteApp client: Windows apps as native Wayland/KDE windows";
    homepage = "https://github.com/wildorigins/wildos";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
})
