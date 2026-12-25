{
  lib,
  stdenv,
  fetchzip,
  makeWrapper,
  bash,
  coreutils,
  gnugrep,
  gnused,
  file,
  ffmpeg,
  imagemagick,
  img2pdf,
  poppler-utils,
  libreoffice-qt,
  libnotify,
  kdePackages,
  python3,
}:

let
  # PDF -> Word usa pdf2docx (com fallback para LibreOffice no próprio script).
  pdf2docxPython = python3.withPackages (ps: [ ps.pdf2docx ]);
in
stdenv.mkDerivation {
  pname = "dolphin-convert-to";
  version = "1.0.0";

  # https://github.com/alan-pv/dolphin-convert-to
  src = fetchzip {
    url = "https://github.com/alan-pv/dolphin-convert-to/archive/d2441c66aed15c9a3a8874819e4681a7c4e809d1.tar.gz";
    hash = "sha256-daYipvYQw/uatkXLY/H096V5pQav1HjFZBWezwpCIZI=";
  };

  patches = [ ./dolphin-convert-to-mov.patch ];

  nativeBuildInputs = [ makeWrapper ];

  dontBuild = true;

  # O instalador original cria um virtualenv em ~/.local/share; no Nix usamos
  # o Python empacotado, informado por PDF2DOCX_PY via wrapper.
  postPatch = ''
    substituteInPlace bin/dolphin-convert-to \
      --replace-fail 'PDF2DOCX_PY="$DATA/venv/bin/python"' \
        'PDF2DOCX_PY="''${PDF2DOCX_PY:-$DATA/venv/bin/python}"'
  '';

  installPhase = ''
        runHook preInstall

        install -Dm755 bin/dolphin-convert-to "$out/bin/dolphin-convert-to"
        install -d "$out/share/kio/servicemenus" "$out/share/icons/hicolor/scalable/apps"
        install -m644 servicemenus/*.desktop "$out/share/kio/servicemenus/"
        install -m644 icons/*.svg "$out/share/icons/hicolor/scalable/apps/"

        # MOV para edição no DaVinci Resolve: vídeo H.264 + áudio PCM 16-bit LE.
        cat > "$out/share/kio/servicemenus/dolphin-convert-to-mov.desktop" <<'EOF'
    [Desktop Entry]
    Type=Service
    MimeType=video/*;
    ExcludeServiceTypes=video/quicktime,video/x-quicktime,video/vnd.mpegurl,video/mlt-playlist
    Actions=convertto-54-mov;
    X-KDE-Protocols=file,desktop,recentlyused,baloosearch,timeline
    X-KDE-Submenu=Convert to
    X-KDE-Submenu[es]=Convertir a

    [Desktop Action convertto-54-mov]
    Name=MOV - DaVinci Resolve (.mov)
    Name[es]=MOV - DaVinci Resolve (.mov)
    Icon=video-mp4
    Exec=@BIN@ mov %F
    EOF
        chmod 644 "$out/share/kio/servicemenus/dolphin-convert-to-mov.desktop"

        substituteInPlace "$out/share/kio/servicemenus"/*.desktop \
          --replace-fail '@BIN@' "$out/bin/dolphin-convert-to"

        wrapProgram "$out/bin/dolphin-convert-to" \
          --prefix PATH : ${
            lib.makeBinPath [
              bash
              coreutils
              gnugrep
              gnused
              file
              ffmpeg
              imagemagick
              img2pdf
              poppler-utils
              libreoffice-qt
              libnotify
              kdePackages.kdialog
            ]
          } \
          --set PDF2DOCX_PY "${pdf2docxPython}/bin/python"

        runHook postInstall
  '';

  meta = {
    description = "KDE service menus to convert documents, images, video and audio from Dolphin";
    homepage = "https://github.com/alan-pv/dolphin-convert-to";
    license = lib.licenses.gpl3Plus;
    mainProgram = "dolphin-convert-to";
    platforms = lib.platforms.linux;
  };
}
