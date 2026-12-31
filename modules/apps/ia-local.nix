{ pkgs, ... }:

let
  bionic = pkgs.symlinkJoin {
    name = "lmstudio-bionic-rx5500xt";
    paths = [ pkgs.lmstudio-bionic ];
    nativeBuildInputs = [ pkgs.makeWrapper ];

    # AMD Radeon RX 5500 XT. O ! oculta as outras GPUs para o Vulkan.
    postBuild = ''
      for executable in bionic lms; do
        wrapProgram "$out/bin/$executable" \
          --set MESA_VK_DEVICE_SELECT '1002:7340!'
      done
    '';
  };
in
{
  environment.systemPackages = [ bionic ];
}
