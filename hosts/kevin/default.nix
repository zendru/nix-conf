{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/eac.nix
    ../../modules/gaming.nix
    ../../modules/kde.nix
    inputs.nix-cachyos-eac.nixosModules.default
  ];

  nixpkgs = {
    overlays = [ inputs.nix-cachyos-eac.overlays.default ];
    config.allowUnfree = true;
  };

  # Nix
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    auto-optimise-store = true;
    fallback = true;
  };

  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      dates = "weekly";
      extraArgs = "--keep-since 7d --keep 5";
    };
  };

  # Bootloader
  boot = {
    loader = {
      systemd-boot = {
        enable = true;
        configurationLimit = 5;
      };
      efi.canTouchEfiVariables = true;
    };
    tmp.useTmpfs = true;
  };

  # Network
  networking = {
    hostName = "kevin";
    modemmanager.enable = lib.mkForce false;
    networkmanager = {
      enable = true;
      wifi = {
        powersave = false;
        scanRandMacAddress = true;
      };
    };
  };

  # Locale & TimeZone (adjust if needed)
  time.timeZone = "America/Sao_Paulo";
  i18n.defaultLocale = "pt_BR.UTF-8";
  console.keyMap = "br-abnt2";

  # Hardware: Ryzen 5 2600 + 16GB RAM + RX 7600
  hardware = {
    enableRedistributableFirmware = true;
    cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
    graphics = {
      enable = true;
      enable32Bit = true;
    };
    bluetooth = {
      enable = true;
      powerOnBoot = true;
    };
  };

  zramSwap = {
    enable = true;
    memoryPercent = 100;
    algorithm = "zstd";
  };

  environment.sessionVariables.AMD_VULKAN_ICD = "RADV";

  # Audio
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa = {
      enable = true;
      support32Bit = true;
    };
  };

  # User
  users.users.Yuhw = {
    isNormalUser = true;
    description = "Yuhw";
    extraGroups = [
      "wheel"
      "networkmanager"
      "gamemode"
    ];
  };

  # Basic system packages
  environment.systemPackages = with pkgs; [
    btop
    fastfetch
    firefox
    vscode
    equibop
    git
    opencode-desktop
    wget
    fluxer-bin
    geany
    haruna
    protonplus
    protontricks
    kitty
    goverlay
    google-chrome
    gearlever
    millennium
  ];
  
  system.stateVersion = "26.11";
}
