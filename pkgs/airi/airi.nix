{
  lib,
  fetchurl,
  appimageTools,
  runCommand,
  python3,
}:

let
  pname = "airi";
  version = "0.17.2";

  src = fetchurl {
    url = "https://github.com/moeru-ai/airi/releases/download/v${version}/AIRI-${version}-linux-x86_64.AppImage";
    hash = "sha256-8JBIZqqINLoVB35aFCS4dq1VmaLIeoM/JV3lTsR5SmM=";
  };

  appimageContents = appimageTools.extract { inherit pname version src; };
  customized = runCommand "airi-wildos-${version}" { } ''
    mkdir -p "$out/resources"
    for item in ${appimageContents}/*; do
      if [ "''${item##*/}" != resources ]; then cp -a "$item" "$out/"; fi
    done
    for item in ${appimageContents}/resources/*; do
      if [ "''${item##*/}" != app.asar ]; then cp -a "$item" "$out/resources/"; fi
    done
    ${python3}/bin/python3 ${./customize.py} ${appimageContents}/resources/app.asar "$out/resources/app.asar" ${./palco.js} ${./karaoke.js}
  '';
in
appimageTools.wrapAppImage {
  inherit pname version src;
  contents = customized;

  extraPkgs =
    pkgs: with pkgs; [
      alsa-lib
      glib-networking
      gtk3
      libGL
      libgbm
      libpulseaudio
      libsoup_3
      libva
      libxkbcommon
      pipewire
      vulkan-loader
      wayland
    ];

  extraInstallCommands = ''
    desktop_file="$(find ${appimageContents} -maxdepth 2 -name '*.desktop' | head -n 1)"
    if [ -n "$desktop_file" ]; then
      install -Dm644 "$desktop_file" "$out/share/applications/${pname}.desktop"
      substituteInPlace "$out/share/applications/${pname}.desktop" \
        --replace-warn 'Exec=AppRun' 'Exec=${pname} --ozone-platform-hint=auto'
    fi
    if [ -d "${appimageContents}/usr/share/icons" ]; then
      mkdir -p "$out/share/icons"
      cp -r "${appimageContents}/usr/share/icons/"* "$out/share/icons/"
    fi
  '';

  meta = {
    description = "Project AIRI — self-hosted AI companion with VRM/Live2D, voice, and chat";
    homepage = "https://github.com/moeru-ai/airi";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "airi";
  };
}
