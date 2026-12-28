{
  lib,
  rustPlatform,
  fetchzip,
  pkg-config,
  dbus,
}:

rustPlatform.buildRustPackage {
  pname = "dmemcg-booster";
  version = "0.1.3";

  # Valve/SteamOS: https://gitlab.steamos.cloud/holo/dmemcg-booster
  # Archive endpoint used directly because the web archive URL returns 403.
  src = fetchzip {
    url = "https://gitlab.steamos.cloud/api/v4/projects/1438/repository/archive.tar.gz?sha=0.1.3";
    hash = "sha256-JDT+JKxgaETinIHiP0Pqb7fPNrvcI6AQu90nmoA/YuI=";
  };

  cargoHash = "sha256-NHK4734Jvi4RJieGn0RjYU0PzQFqaE4exHG77dmukig=";

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ dbus ];

  meta = {
    description = "Service for enabling and controlling dmem cgroup VRAM limits for foreground games";
    homepage = "https://gitlab.steamos.cloud/holo/dmemcg-booster";
    license = lib.licenses.mit;
    mainProgram = "dmemcg-booster";
    platforms = lib.platforms.linux;
  };
}
