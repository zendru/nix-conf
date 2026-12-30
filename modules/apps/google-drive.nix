{ config, pkgs, ... }:

let
  homeDirectory = config.users.users.Yuhw.home;
  mountDir = "${homeDirectory}/GoogleDrive";
  rcloneConfig = "${homeDirectory}/.config/rclone/rclone.conf";
  backupFilter = ../../pkgs/google-drive/backup-filter.txt;

  googleDriveShare = pkgs.writeScriptBin "google-drive-share" (
    builtins.replaceStrings
      [
        "@PYTHON@"
        "@RCLONE@"
        "@WL_COPY@"
        "@NOTIFY_SEND@"
      ]
      [
        "${pkgs.python3}/bin/python3"
        "${pkgs.rclone}/bin/rclone"
        "${pkgs.wl-clipboard}/bin/wl-copy"
        "${pkgs.libnotify}/bin/notify-send"
      ]
      (builtins.readFile ../../pkgs/google-drive/google-drive-share.py)
  );

  googleDriveShareMenu = pkgs.writeTextFile {
    name = "google-drive-share.desktop";
    destination = "/share/kio/servicemenus/google-drive-share.desktop";
    text = ''
      [Desktop Entry]
      Type=Service
      MimeType=all/allfiles;inode/directory;
      Actions=googleDriveShare;
      X-KDE-Protocols=file
      X-KDE-Submenu=Google Drive

      [Desktop Action googleDriveShare]
      Name=Copiar link público (expira em 1 dia)
      Name[pt_BR]=Copiar link público (expira em 1 dia)
      Icon=insert-link
      Exec=${googleDriveShare}/bin/google-drive-share share %F
    '';
  };

  googleDriveBackup = pkgs.writeShellApplication {
    name = "google-drive-backup";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      libnotify
      rclone
    ];
    text = ''
      set -euo pipefail

      remote="gdrive:Backup-yuhw-pc/home"
      config="''${XDG_CONFIG_HOME:-$HOME/.config}/rclone/rclone.conf"

      if [ ! -r "$config" ] || ! grep -q '^\[gdrive\]' "$config"; then
        echo "Google Drive não configurado: rode 'rclone config' e crie o remote 'gdrive'." >&2
        exit 1
      fi

      notify() {
        notify-send -a "Google Drive" -i "$1" -t 10000 "$2" "$3" >/dev/null 2>&1 || true
      }

      mkdir -p "$HOME/GoogleDrive"

      started="$(date +%s)"
      notify folder-cloud "Backup iniciado" "Enviando alterações da home para o Google Drive..."
      set +e
      rclone copy "$HOME/" "$remote" \
        --filter-from "${backupFilter}" \
        --create-empty-src-dirs \
        --fast-list \
        --transfers 4 \
        --checkers 8 \
        --tpslimit 10 \
        --drive-chunk-size 64M \
        --log-level INFO \
        --stats 1m \
        --stats-one-line
      rc=$?
      set -e
      elapsed=$(( $(date +%s) - started ))
      duration="$(printf '%dm%02ds' $((elapsed / 60)) $((elapsed % 60)))"
      if [ "$rc" -eq 0 ]; then
        notify folder-cloud "Backup finalizado" "Backup da home concluído com sucesso em $duration."
      else
        notify dialog-error "Backup falhou" "rclone copy saiu com código $rc após $duration. Veja: journalctl --user -u google-drive-backup.service"
      fi
      exit "$rc"
    '';
  };
in
{
  environment.systemPackages = [
    pkgs.rclone
    googleDriveBackup
    googleDriveShare
    googleDriveShareMenu
  ];

  # Monta o Google Drive em ~/GoogleDrive (aparece no Dolphin como "Google Drive").
  # Só inicia depois que o remote `gdrive` existir em ~/.config/rclone/rclone.conf.
  systemd.user.services.google-drive-mount = {
    description = "Google Drive (rclone mount em ~/GoogleDrive)";
    wantedBy = [ "default.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig = {
      ConditionPathExists = rcloneConfig;
      StartLimitIntervalSec = 0;
    };
    path = [
      "/run/wrappers"
      "/run/current-system/sw"
      pkgs.rclone
      pkgs.coreutils
    ];
    serviceConfig = {
      Type = "simple";
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${mountDir}";
      ExecStart = "${pkgs.rclone}/bin/rclone mount gdrive: ${mountDir} --vfs-cache-mode full --vfs-cache-max-size 8G --vfs-cache-max-age 72h --dir-cache-time 1h --poll-interval 15s --log-level INFO";
      Restart = "on-failure";
      RestartSec = 15;
      TimeoutStopSec = 30;
    };
  };

  # Backup incremental da home para gdrive:Backup-yuhw-pc/home (rclone copy,
  # não apaga no Drive arquivos removidos localmente).
  systemd.user.services.google-drive-backup = {
    description = "Backup da home para o Google Drive (rclone)";
    unitConfig.ConditionPathExists = rcloneConfig;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${googleDriveBackup}/bin/google-drive-backup";
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };

  systemd.user.timers.google-drive-backup = {
    description = "Backup semanal da home para o Google Drive (domingo 03:00)";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun *-*-* 03:00:00";
      Persistent = true;
      RandomizedDelaySec = "15m";
    };
  };

  # O Google Drive não aceita expirationTime em permissão "anyone" (link
  # público); o script registra a permissão criada e este timer a revoga
  # depois de 24 h (ou no próximo boot, se o PC estiver desligado).
  systemd.user.services.google-drive-unshare = {
    description = "Revoga links públicos expirados do Google Drive";
    unitConfig.ConditionPathExists = rcloneConfig;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${googleDriveShare}/bin/google-drive-share cleanup";
    };
  };

  systemd.user.timers.google-drive-unshare = {
    description = "Verifica links públicos expirados do Google Drive (a cada 15 min)";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* *:00/15:00";
      Persistent = true;
      AccuracySec = "1min";
    };
  };
}
