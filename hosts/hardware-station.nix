# 来自安装时 nixos-generate-config 的输出（/etc/nixos/hardware-configuration.nix）。
# 只保留这台 VMware 虚机的硬件事实；换硬件时重跑 nixos-generate-config 再合并。
{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [ ];

  boot.initrd.availableKernelModules = [ "ata_piix" "mptspi" "uhci_hcd" "ehci_pci" "ahci" "sd_mod" "sr_mod" ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ ];
  boot.extraModulePackages = [ ];

  fileSystems."/" =
    { device = "/dev/disk/by-uuid/d31fdf1d-ff05-4a88-8238-1ab279098ad2";
      fsType = "ext4";
    };

  swapDevices = [ ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
