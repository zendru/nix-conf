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
  # Progresso na bandeja do KDE via org.kde.JobViewServer.
  trayPython = python3.withPackages (ps: [ ps.dbus-python ]);
in
stdenv.mkDerivation {
  pname = "dolphin-convert-to";
  version = "1.0.0";

  # https://github.com/alan-pv/dolphin-convert-to
  src = fetchzip {
    url = "https://github.com/alan-pv/dolphin-convert-to/archive/d2441c66aed15c9a3a8874819e4681a7c4e809d1.tar.gz";
    hash = "sha256-daYipvYQw/uatkXLY/H096V5pQav1HjFZBWezwpCIZI=";
  };

  patches = [
    ./dolphin-convert-to-mov.patch
    ./dolphin-convert-to-gpu-tray.patch
  ];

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

        # Conversões usando a GPU (VAAPI): entradas separadas no submenu próprio.
        cat > "$out/share/kio/servicemenus/dolphin-convert-to-gpu.desktop" <<'EOF'
    [Desktop Entry]
    Type=Service
    MimeType=video/*;
    Actions=convertto-54-gpu-av1;convertto-54-gpu-mp4;convertto-54-gpu-mov;
    X-KDE-Protocols=file,desktop,recentlyused,baloosearch,timeline
    X-KDE-Submenu=Convert to (GPU)
    X-KDE-Submenu[pt_BR]=Converter para (GPU)

    [Desktop Action convertto-54-gpu-av1]
    Name=AV1 - GPU (.mp4)
    Icon=video-mp4
    Exec=@BIN@ av1 %F

    [Desktop Action convertto-54-gpu-mp4]
    Name=MP4 - GPU (H.264) (.mp4)
    Icon=video-mp4
    Exec=@BIN@ mp4-gpu %F

    [Desktop Action convertto-54-gpu-mov]
    Name=MOV - DaVinci Resolve (GPU) (.mov)
    Icon=video-mp4
    Exec=@BIN@ mov-gpu %F
    EOF
        chmod 644 "$out/share/kio/servicemenus/dolphin-convert-to-gpu.desktop"

        install -Dm755 ${./dolphin-convert-to-tray.py} "$out/libexec/dolphin-convert-to-tray"
        substituteInPlace "$out/libexec/dolphin-convert-to-tray" \
          --replace-fail '#!/usr/bin/env python3' "#!${trayPython}/bin/python3"

        substituteInPlace "$out/share/kio/servicemenus"/*.desktop \
          --replace-fail '@BIN@' "$out/bin/dolphin-convert-to"

        # No Dolphin, o Reimage já cuida das conversões de fotos/imagens.
        # O "Convert to" fica apenas para documentos/PDF (e vídeo/áudio), para
        # não aparecerem duas opções fazendo a mesma coisa nas fotos.
        rm -f "$out/share/kio/servicemenus/dolphin-convert-to-webp.desktop" \
          "$out/share/kio/servicemenus/dolphin-convert-to-ico.desktop" \
          "$out/share/kio/servicemenus/dolphin-convert-to-pdf-merge.desktop"

        substituteInPlace "$out/share/kio/servicemenus/dolphin-convert-to-pdf.desktop" \
          --replace-fail 'MimeType=application/msword;application/vnd.openxmlformats-officedocument.wordprocessingml.document;application/vnd.oasis.opendocument.text;application/rtf;text/rtf;application/vnd.ms-excel;application/vnd.openxmlformats-officedocument.spreadsheetml.sheet;application/vnd.oasis.opendocument.spreadsheet;text/csv;application/vnd.ms-powerpoint;application/vnd.openxmlformats-officedocument.presentationml.presentation;application/vnd.oasis.opendocument.presentation;image/png;image/jpeg;image/webp;image/bmp;image/tiff;image/gif;image/jxl;image/svg+xml;image/vnd.microsoft.icon;image/x-icon;' \
          'MimeType=application/msword;application/vnd.openxmlformats-officedocument.wordprocessingml.document;application/vnd.oasis.opendocument.text;application/rtf;text/rtf;application/vnd.ms-excel;application/vnd.openxmlformats-officedocument.spreadsheetml.sheet;application/vnd.oasis.opendocument.spreadsheet;text/csv;application/vnd.ms-powerpoint;application/vnd.openxmlformats-officedocument.presentationml.presentation;application/vnd.oasis.opendocument.presentation;'

        substituteInPlace "$out/share/kio/servicemenus/dolphin-convert-to-jpg.desktop" \
          "$out/share/kio/servicemenus/dolphin-convert-to-png.desktop" \
          --replace-fail 'MimeType=application/pdf;image/png;image/jpeg;image/webp;image/bmp;image/tiff;image/gif;image/jxl;image/svg+xml;image/vnd.microsoft.icon;image/x-icon;' \
          'MimeType=application/pdf;'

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
          --set PDF2DOCX_PY "${pdf2docxPython}/bin/python" \
          --set DOLPHIN_CONVERT_TO_TRAY "$out/libexec/dolphin-convert-to-tray"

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
