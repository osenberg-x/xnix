# 机器身份与硬件事实分开：
#   xnix.machine.*    由安装器/手工选择写入（跨机器可读）
#   hardware-station.nix  由 nixos-generate-config 生成（这台机器的 fileSystems 等）
{ ... }: {
  imports = [ ./hardware-station.nix ];

  xnix.machine = {
    hostName         = "station";
    timeZone         = "Asia/Shanghai";
    consoleKeyMap    = "us";
    firmwareType     = "bios";
    loader           = "grub";
    # VM 实测没有 /dev/disk/by-id 的硬盘条目，只有 by-path（R1-56/D15）
    grubDevice       = "/dev/disk/by-path/pci-0000:00:10.0-scsi-0:0:0:0";
    gpu              = "auto";
    swap             = "zram";
    firmware         = false;            # 迁移前 enableRedistributableFirmware 为 false，保持闭包不变
    sshPasswordLogin = true;             # 保留现有 SSH 维护入口（D16）
    facterReport     = null;             # VM 不用 facter
    stateVersion     = "26.11";          # 首次真实安装后锁定，不再随 NixOS 升级修改
    homeStateVersion = "26.11";          # 同上
  };

  # VMware 虚机事实（实体机装时删掉这两行）
  virtualisation.vmware.guest.enable = true;
}
