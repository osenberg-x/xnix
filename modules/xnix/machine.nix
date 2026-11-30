{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.xnix.machine;

  report =
    if cfg.facterReport != null
    then builtins.fromJSON (builtins.readFile cfg.facterReport)
    else null;

  # 厂商判定只在 Nix 侧做一次；CLI 只展示 driver_modules 原文（R1-67）。
  driverSets =
    if report == null then [ ]
    else map (c: c.driver_modules or [ ]) (report.hardware.graphics_card or [ ]);
  drivers = lib.concatMap (x: x) driverSets;
  hasNvidia = lib.any (d: d == "nvidia" || d == "nouveau") drivers;
  hasAmd = lib.elem "amdgpu" drivers;
  hasIntel = lib.any (d: d == "i915" || d == "xe") drivers;

  # 两个以上厂商 = 混合显卡；第一阶段不做 PRIME，交给人手选（D19/C4-A）
  hybrid = lib.count (x: x) [ hasNvidia hasAmd hasIntel ] > 1;

  autoGpu =
    if report == null then "none"
    else if hybrid then "none"
    else if hasNvidia then "nvidia"
    else if hasAmd then "amd"
    else if hasIntel then "intel"
    else "none";

  gpuResolved = if cfg.gpu == "auto" then autoGpu else cfg.gpu;

  # 手选 none 一律生效；auto 只在“混合卡解析成 none”时关。
  # 报告里只有未知驱动（VM 的 vmwgfx）时不能关，否则会把它踢出 initrd（R2-23）。
  disableFacterGraphics = cfg.gpu == "none" || (cfg.gpu == "auto" && hybrid);
in
{
  options.xnix.machine = {
    hostName = mkOption {
      type = types.str;
      description = "主机名；必须匹配 ^[a-z0-9][a-z0-9-]{0,31}$。";
    };

    timeZone = mkOption {
      type = types.str;
      default = "UTC";
      description = "time.timeZone 的取值。";
    };

    consoleKeyMap = mkOption {
      type = types.str;
      default = "us";
      description = "console.keyMap（仅控制台；桌面布局由 Home Manager 键位预设固定）。";
    };

    firmwareType = mkOption {
      type = types.enum [ "efi" "bios" ];
      description = "固件类型，由安装器探测后写入。";
    };

    loader = mkOption {
      type = types.enum [ "systemd-boot" "grub" ];
      description = "引导器。systemd-boot 只支持 EFI；BIOS 只能用 grub。";
    };

    grubDevice = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "GRUB 安装设备（BIOS 必填，建议 /dev/disk/by-id/... 或 by-path）；EFI 下自动写 nodev，忽略此值。";
    };

    gpu = mkOption {
      type = types.enum [ "auto" "nvidia" "amd" "intel" "none" ];
      default = "auto";
      description = "显卡驱动策略；auto 读 facter 报告，无报告/混合卡/无法识别时为 none。";
    };

    swap = mkOption {
      type = types.enum [ "none" "zram" ];
      default = "zram";
      description = "交换策略；第一阶段只支持 none 与 zram（memoryPercent 固定 50）。";
    };

    firmware = mkOption {
      type = types.bool;
      default = true;
      description = "hardware.enableRedistributableFirmware；同时决定 nixos-generate-config 写入的微码默认值。";
    };

    sshPasswordLogin = mkOption {
      type = types.bool;
      default = false;
      description = "是否允许密码 SSH（sshd 本身由 base.nix 打开，root 登录始终禁止）。";
    };

    facterReport = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "nixos-facter 报告路径；null 表示不启用 facter。";
    };
  };

  config = {
    networking.hostName = cfg.hostName;
    time.timeZone = cfg.timeZone;
    console.keyMap = cfg.consoleKeyMap;

    # R1-59：只写 device/efiSupport 不会打开 loader，必须显式 enable
    boot.loader.grub.enable = cfg.loader == "grub";
    boot.loader.systemd-boot.enable = cfg.loader == "systemd-boot";

    boot.loader.efi.canTouchEfiVariables = lib.mkIf (cfg.firmwareType == "efi") true;

    # EFI + GRUB：device 必须写 nodev，否则触发 mirroredBoots 断言（R1-58/C5-A）。
    # 同一 attrset 里不能写两次同名键，所以 EFI/BIOS 在这里合流。
    boot.loader.grub.efiSupport =
      lib.mkIf (cfg.loader == "grub" && cfg.firmwareType == "efi") true;
    boot.loader.grub.device =
      lib.mkIf (cfg.loader == "grub")
        (if cfg.firmwareType == "efi" then "nodev" else cfg.grubDevice);

    services.xserver.videoDrivers =
      lib.mkIf (gpuResolved != "none")
        (if gpuResolved == "nvidia" then [ "nvidia" ] else [ "modesetting" ]);
    hardware.nvidia.modesetting.enable = lib.mkIf (gpuResolved == "nvidia") true;
    hardware.graphics.extraPackages =
      lib.mkIf (gpuResolved == "intel") [ pkgs.intel-media-driver ];

    zramSwap.enable = lib.mkIf (cfg.swap == "zram") true;
    hardware.enableRedistributableFirmware = cfg.firmware;

    hardware.facter.reportPath = lib.mkIf (cfg.facterReport != null) cfg.facterReport;
    hardware.facter.detected.graphics.enable = lib.mkIf disableFacterGraphics false;

    # base.nix 只负责开 sshd；密码开关的唯一来源在这里（R1-40）
    services.openssh.settings.PasswordAuthentication = cfg.sshPasswordLogin;

    assertions = [
      {
        assertion = cfg.loader != "systemd-boot" || cfg.firmwareType == "efi";
        message = "xnix.machine: systemd-boot 只支持 EFI，请把 firmwareType 设为 efi 或改用 grub";
      }
      {
        assertion = cfg.loader != "grub" || cfg.firmwareType != "bios" || cfg.grubDevice != null;
        message = "xnix.machine: BIOS + GRUB 必须给 grubDevice（建议 /dev/disk/by-id/...）";
      }
      {
        assertion = cfg.gpu != "nvidia" || !config.virtualisation.vmware.guest.enable;
        message = "xnix.machine: VMware 虚机上不能选 gpu = nvidia，请用 auto 或 none";
      }
      {
        assertion = cfg.swap != "none" || !config.zramSwap.enable;
        message = "xnix.machine: swap = none 时不能再有其他模块打开 zramSwap";
      }
      {
        assertion = builtins.match "^[a-z0-9][a-z0-9-]{0,31}$" cfg.hostName != null;
        message = "xnix.machine: hostName 必须匹配 ^[a-z0-9][a-z0-9-]{0,31}$";
      }
    ];
  };
}
