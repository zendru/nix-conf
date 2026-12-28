{
  description = "NixOS configuration for Kevin (Yuhw)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    chaotic = {
      url = "github:chaotic-cx/nyx/nyxpkgs-unstable";
      # Reaproveita o nixpkgs da raiz em vez de fixar um segundo: evita
      # um nixpkgs duplicado no flake.lock e no store.
      # Trade-off: quando o nixpkgs daqui andar na frente do que o chaotic
      # fixa, os pacotes do chaotic (ex.: mesa-git) deixam de bater com o
      # cache binário deles e passam a compilar localmente até eles
      # alcançarem. Para voltar ao comportamento antigo, remova o follows.
      inputs.nixpkgs.follows = "nixpkgs";
      # O chaotic declara home-manager só para o módulo de HM dele, que
      # não usamos; assim o node home-manager sai do lock.
      inputs.home-manager.follows = "nixpkgs";
    };
    nix-cachyos-eac = {
      url = "github:TXG0Fk3/nix-cachyos-eac";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    twintaillauncher = {
      url = "github:axioncs/twintaillauncher-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, chaotic, ... }@inputs:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      formatter.${system} = pkgs.nixfmt;

      packages.${system} =
        let
          p = nixpkgs.legacyPackages.${system};
          wildos-rdp = p.callPackage ./pkgs/wildos-rdp/wildos-rdp.nix { };
          winboat-picker = p.callPackage ./pkgs/winboat/winboat-picker.nix { };
        in
        {
          inherit wildos-rdp winboat-picker;
          winboat-rdp = p.callPackage ./pkgs/winboat/winboat-rdp.nix {
            inherit wildos-rdp winboat-picker;
          };
          nix-updater-tray = p.callPackage ./pkgs/nix-updater/nix-updater-tray.nix { };
          nix-package-browser = p.callPackage ./pkgs/nix-package-browser/nix-package-browser.nix { };
          gpu-launcher = p.callPackage ./pkgs/gpu-launcher/gpu-launcher.nix { };
        };

      nixosConfigurations.yuhw-pc = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/yuhw-pc
          chaotic.nixosModules.default
        ];
      };
    };
}
