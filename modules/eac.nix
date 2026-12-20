{ lib, pkgs, ... }:

let
  cachyos = pkgs.cachyosEac;
  eacCaDer = "${cachyos.cachyos-eac-signing-key}/cachyos-eac-ca.der";
  eacCaCrt = "${cachyos.cachyos-eac-signing-key}/cachyos-eac-ca.crt";
  sbctlCustomDbDer = "/var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der";

  eacEnroll = pkgs.writeShellApplication {
    name = "eac-enroll";
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      gnugrep
      sbctl
    ];
    text = ''
      if [ "$(id -u)" -ne 0 ]; then
        echo "Error: run eac-enroll as root (sudo eac-enroll)." >&2
        exit 1
      fi

      install -Dm644 "${eacCaDer}" "${sbctlCustomDbDer}"

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      check_enrolled() {
        rm -rf "$tmp/keys"
        if ! sbctl --disable-landlock --quiet export-enrolled-keys --dir "$tmp/keys" >/dev/null 2>&1; then
          return 1
        fi
        local der
        for der in "$tmp"/keys/DB/*.der; do
          [ -f "$der" ] || continue
          if cmp -s "$der" "${eacCaDer}"; then
            return 0
          fi
        done
        return 1
      }

      if check_enrolled; then
        echo "[ OK ] CachyOS EAC CA is already enrolled in UEFI db."
        exit 0
      fi

      if [ ! -f /var/lib/sbctl/keys/PK/PK.key ] || [ ! -f /var/lib/sbctl/keys/KEK/KEK.key ] || [ ! -f /var/lib/sbctl/keys/db/db.key ]; then
        echo "==> Creating local sbctl keys..."
        sbctl create-keys
      fi

      status=$(sbctl status 2>/dev/null || true)
      if grep -q 'Setup Mode:.*Enabled' <<< "$status"; then
        echo "==> Setup Mode detected: enrolling Microsoft + CachyOS EAC CA keys..."
        sbctl enroll-keys --microsoft --custom --ignore-immutable
      else
        echo "==> Appending CachyOS EAC CA to UEFI Secure Boot db..."
        if ! sbctl enroll-keys --append --partial db --custom --ignore-immutable; then
          echo "Error: firmware rejected live db append. Put Secure Boot into Setup Mode in BIOS and run sudo eac-enroll again." >&2
          exit 1
        fi
      fi

      if check_enrolled; then
        echo "[ OK ] CachyOS EAC CA successfully enrolled. Enable Secure Boot in BIOS if it is still disabled."
      else
        echo "Error: CachyOS EAC CA not found in UEFI db after enrollment." >&2
        exit 1
      fi
    '';
  };

  eacStatus = pkgs.writeShellApplication {
    name = "eac-status";
    bashOptions = [
      "nounset"
      "pipefail"
    ];
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      gnugrep
      gnused
      openssl
      sbctl
      sbsigntool
      systemd
    ];
    text = ''
      if [ "$(id -u)" -ne 0 ]; then
        echo "Error: run eac-status as root (sudo eac-status)." >&2
        exit 1
      fi

      failed=0
      ok()   { echo "[ OK ] $*"; }
      fail() { echo "[FAIL] $*"; failed=$((failed + 1)); }
      hint() { echo "       $*"; }

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      status=$(sbctl status 2>/dev/null || true)
      if grep -q 'Secure Boot:.*Enabled' <<< "$status"; then
        ok "Secure Boot is enabled"
      else
        fail "Secure Boot is disabled"
        hint "Put BIOS in Setup Mode, run: sudo eac-enroll, then enable Secure Boot"
      fi

      if grep -q 'Setup Mode:.*Disabled' <<< "$status"; then
        ok "Setup Mode is disabled"
      else
        fail "Firmware is in Setup Mode"
        hint "Run: sudo eac-enroll"
      fi

      if [ "$(cat /sys/class/tpm/tpm0/tpm_version_major 2>/dev/null || true)" = 2 ]; then
        ok "TPM 2.0 found"
        if [ -d /sys/class/tpm/tpm0/pcr-sha256 ]; then
          ok "SHA-256 PCR bank is active"
        else
          fail "SHA-256 PCR bank is not active"
        fi
      else
        fail "No TPM 2.0 found (enable fTPM/TPM 2.0 in BIOS)"
      fi

      db_ok=0
      if sbctl --disable-landlock --quiet export-enrolled-keys --dir "$tmp/keys" >/dev/null 2>&1; then
        for der in "$tmp"/keys/DB/*.der; do
          [ -f "$der" ] || continue
          if cmp -s "$der" "${eacCaDer}"; then
            db_ok=1
            break
          fi
        done
      fi
      if [ "$db_ok" -eq 1 ]; then
        ok "CachyOS EAC CA is enrolled in UEFI db"
      else
        fail "CachyOS EAC CA is not enrolled in UEFI db"
        hint "Run: sudo eac-enroll"
      fi

      check_sig() {
        local file="$1"
        if [ ! -f "$file" ]; then
          fail "$file is missing"
          return
        fi
        local sigs
        sigs=$(sbverify --list "$file" 2>/dev/null | grep -c '^signature' || true)
        if sbverify --cert "${eacCaCrt}" "$file" >/dev/null 2>&1 && [ "$sigs" -eq 1 ]; then
          ok "$file is signed only by CachyOS"
        else
          fail "$file is not signed cleanly by CachyOS (signatures=$sigs)"
        fi
      }

      check_sig /boot/EFI/systemd/systemd-bootx64.efi
      check_sig /boot/EFI/BOOT/BOOTX64.EFI

      if grep -qw 'lockdown=integrity' /proc/cmdline; then
        ok "lockdown=integrity active"
      else
        fail "lockdown=integrity missing from /proc/cmdline"
      fi

      if grep -qw 'module.sig_enforce=1' /proc/cmdline; then
        ok "module.sig_enforce=1 active"
      else
        fail "module.sig_enforce=1 missing from /proc/cmdline"
      fi

      if [ "$(cat /proc/sys/kernel/kexec_load_disabled 2>/dev/null || true)" = 1 ]; then
        ok "kexec_load_disabled=1 active"
      else
        fail "kexec_load_disabled is not 1"
      fi

      if systemctl is-active --quiet easyanticheat_eos.socket; then
        ok "easyanticheat_eos.socket is active"
      else
        fail "easyanticheat_eos.socket is not active"
      fi

      echo
      if [ "$failed" -eq 0 ]; then
        echo "All EAC checks passed."
      else
        echo "$failed check(s) failed."
        exit 1
      fi
    '';
  };
in
{
  # Single-kernel Easy Anti-Cheat (Linux v2) using CachyOS pre-signed kernel + bootloader
  boot = {
    kernelPackages = cachyos.linuxPackages-cachyos-eac;
    kernelParams = [
      "lockdown=integrity"
      "iommu.passthrough=0"
      "module.sig_enforce=1"
      "sysctl.kernel.kexec_load_disabled=1"
      "intel_iommu=on"
      # Ryzen 5 3500X (Zen 2) tem CPPC; cai para acpi-cpufreq sozinho se a BIOS não expuser
      "amd_pstate=active"

    ];
    loader.systemd-boot.extraInstallCommands = ''
      ${pkgs.coreutils}/bin/install -Dm644 "${cachyos.systemd-boot-cachyos-signed}/systemd-bootx64.efi" \
        /boot/EFI/systemd/systemd-bootx64.efi
      ${pkgs.coreutils}/bin/install -Dm644 "${cachyos.systemd-boot-cachyos-signed}/systemd-bootx64.efi" \
        /boot/EFI/BOOT/BOOTX64.EFI
    '';
  };

  security.lsm = lib.mkForce [
    "landlock"
    "lockdown"
    "yama"
    "integrity"
    "bpf"
  ];

  services.easyanticheat-eos = {
    enable = true;
    package = cachyos.easyanticheat-eos-service;
    authorizedUsers = [ 1000 ];
    requireLockdown = true;
  };

  environment.systemPackages = with pkgs; [
    eacEnroll
    eacStatus
    efibootmgr
    sbctl
    sbsigntool
    tpm2-tools
  ];
}
