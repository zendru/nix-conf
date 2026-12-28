# Kernel CachyOS padrão (não-EAC), usado apenas na especialização
# `windows-vfio` do systemd-boot.
#
# O kernel EAC desliga CONFIG_PCI_ACS_OVERRIDE no build (e o kernel padrão
# do nixpkgs nem traz esse patch), então `pcie_acs_override=...` só funciona
# neste kernel. O pacote é o binário pronto do repositório CachyOS
# (x86_64_v3); como ele vem sem assinatura Secure Boot, a especialização o
# assina no /boot com a chave local do sbctl durante a instalação do boot.
{
  stdenv,
  stdenvNoCC,
  lib,
  zstd,
  kmod,
  linux,
  fetchurl,
  ...
}:

let
  version = "7.4.0-6";
  modDirVersionSuffix = "-cachyos";
  modDirVersion = "${version}${modDirVersionSuffix}";

  src = fetchurl {
    urls = [
      "https://cdn77.cachyos.org/repo/x86_64_v3/cachyos-v3/linux-cachyos-${version}-x86_64_v3.pkg.tar.zst"
      "https://mirror.cachyos.org/repo/x86_64_v3/cachyos-v3/linux-cachyos-${version}-x86_64_v3.pkg.tar.zst"
    ];
    hash = "sha256-IVBdm6g09OPV8wFmKkwWVvWecPBGattyIC66riEmf8c=";
  };

  headerSrc = fetchurl {
    urls = [
      "https://cdn77.cachyos.org/repo/x86_64_v3/cachyos-v3/linux-cachyos-headers-${version}-x86_64_v3.pkg.tar.zst"
      "https://mirror.cachyos.org/repo/x86_64_v3/cachyos-v3/linux-cachyos-headers-${version}-x86_64_v3.pkg.tar.zst"
    ];
    hash = "sha256-JIGAXz0/T98BjxXAciHbEMw0Ic7XPPEW1SuMSjBEy7c=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "linux-cachyos";
  inherit version src;

  outputs = [
    "out"
    "dev"
    "modules"
  ];

  nativeBuildInputs = [
    zstd
    kmod
  ];

  # Preserva assinaturas de kernel/módulos como no pacote CachyOS EAC.
  dontUnpack = true;
  dontFixup = true;
  dontStrip = true;
  dontPatchELF = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out" "$modules/lib" "$dev/lib"
    tar --zstd -xf "$src" -C "$modules/lib" --strip-components=2 usr/lib/modules
    rm -f "$modules/lib/modules/${modDirVersion}/pkgbase"
    mv "$modules/lib/modules/${modDirVersion}/vmlinuz" "$out/bzImage"

    tar --zstd -xf "${headerSrc}" -C "$dev/lib" --strip-components=2 usr/lib/modules
    if [ -e "$dev/lib/modules/${modDirVersion}/build/vmlinux" ]; then
      ln -sf "$dev/lib/modules/${modDirVersion}/build/vmlinux" "$dev/vmlinux"
    fi

    depmod -b "$modules" "${modDirVersion}"

    runHook postInstall
  '';

  passthru = rec {
    inherit version modDirVersion stdenv;
    inherit (linux)
      config
      configfile
      commonStructuredConfig
      structuredExtraConfig
      ;

    kernelPatches = [ ];
    target = "bzImage";
    buildDTBs = false;
    moduleBuildDependencies = [ ];
    commonMakeFlags = [ ];
    extraMakeFlags = [ ];
    withRust = false;
    isLTS = false;
    isZen = false;
    installTargetFor = "install";

    baseVersion = lib.head (lib.splitString "-" version);
    kernelOlder = lib.versionOlder baseVersion;
    kernelAtLeast = lib.versionAtLeast baseVersion;

    features = {
      efiBootStub = true;
      netfilterRPFilter = true;
      ia32Emulation = true;
    };
  };

  meta = {
    description = "CachyOS standard kernel (x86_64-v3), with CONFIG_PCI_ACS_OVERRIDE enabled";
    homepage = "https://github.com/CachyOS/linux-cachyos";
    license = lib.licenses.gpl2Only;
    platforms = [ "x86_64-linux" ];
  };
}
