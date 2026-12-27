{
  lib,
  stdenvNoCC,
  writeShellApplication,
  wildos-rdp,
  winboat-picker,
  bash,
  coreutils,
  curl,
  dbus,
  gawk,
  gnugrep,
  gnused,
  jq,
  docker,
  kdePackages,
  libnotify,
}:

let
  launcher = writeShellApplication {
    name = "winboat-rdp";
    runtimeInputs = [
      bash
      coreutils
      curl
      dbus
      gawk
      gnugrep
      gnused
      jq
      docker
      kdePackages.kdialog
      libnotify
    ];
    text =
      builtins.replaceStrings
        [ "@RDP@" "@PICKER@" ]
        [
          "${wildos-rdp}/libexec/wildos/wildos-rdp"
          "${winboat-picker}/bin/winboat-picker"
        ]
        (builtins.readFile ./winboat-rdp.sh);
  };
in
stdenvNoCC.mkDerivation {
  pname = "winboat-rdp";
  version = "1.0.0";

  dontUnpack = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/share/applications" "$out/share/kwin/scripts"
    ln -s ${launcher}/bin/winboat-rdp "$out/bin/winboat-rdp"

    # O cliente wildos-rdp instala o script do KWin que devolve cada app ao
    # lugar onde estava; replica aqui para o profile do sistema o encontrar.
    cp -r ${wildos-rdp}/share/kwin/scripts/org.wildos.rdp.place \
      "$out/share/kwin/scripts/"

    cat > "$out/share/applications/winboat-rdp.desktop" <<'EOF'
    [Desktop Entry]
    Type=Application
    Name=Apps do Windows (WinBoat)
    Comment=Abrir apps do Windows em janelas nativas do KDE (Wild OS RemoteApp)
    Exec=winboat-rdp
    Icon=preferences-system-windows
    Terminal=false
    Categories=Utility;Network;RemoteAccess;
    StartupNotify=false
    EOF

    cat > "$out/share/applications/winboat-rdp-desktop.desktop" <<'EOF'
    [Desktop Entry]
    Type=Application
    Name=Área de trabalho do Windows (WinBoat)
    Comment=A área de trabalho inteira do Windows do WinBoat em uma janela
    Exec=winboat-rdp --desktop
    Icon=computer
    Terminal=false
    Categories=Utility;Network;RemoteAccess;
    StartupNotify=false
    EOF

    # O wildos-rdp se identifica como "wildos-winmode" nos portais XDG
    # (arquivo, captura de tela); sem este .desktop o xdg-desktop-portal
    # recusa o registro e loga "App info not found".
    cat > "$out/share/applications/wildos-winmode.desktop" <<EOF
    [Desktop Entry]
    Type=Application
    Name=Windows mode
    Comment=Cliente RemoteApp do Wild OS
    Exec=${wildos-rdp}/libexec/wildos/wildos-rdp
    NoDisplay=true
    StartupNotify=false
    EOF

    runHook postInstall
  '';

  meta = {
    description = "Launch Windows apps from WinBoat as native KDE windows with Wild OS's wildos-rdp client";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
    mainProgram = "winboat-rdp";
  };
}
