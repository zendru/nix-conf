{ pkgs, ... }:

{
  # KDE Plasma 6 (Wayland)
  services = {
    displayManager = {
      sddm = {
        enable = true;
        wayland.enable = true;
      };
      autoLogin = {
        enable = true;
        user = "Yuhw";
      };
    };
    desktopManager.plasma6.enable = true;
    flatpak.enable = true;
  };

  # Ensure Flathub is configured on first boot
  systemd.services.flatpak-flathub = {
    description = "Ensure Flathub remote is configured";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.flatpak}/bin/flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    '';
  };
}
