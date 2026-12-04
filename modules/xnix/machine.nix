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

    efiCanTouchVariables = mkOption {
      type = types.bool;
      default = true;
      description = "EFI 下是否允许写 NVRAM 启动项；efivars 只读时安装器应写 false。";
    };

    grubEfiInstallAsRemovable = mkOption {
      type = types.bool;
      default = false;
      description = "EFI + GRUB 时是否安装到 removable 路径；为 true 时 efiCanTouchVariables 必须为 false。";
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

    stateVersion = mkOption {
      type = types.str;
      default = "26.11";
      description = "该主机的 system.stateVersion；首次真实安装时写入，之后不再随 NixOS 升级修改。";
    };

    homeStateVersion = mkOption {
      type = types.str;
      default = "26.11";
      description = "该主机的 home.stateVersion；首次真实安装时写入，之后不再随 NixOS 升级修改。";
    };
  };

  config = {
    networking.hostName = cfg.hostName;
    time.timeZone = cfg.timeZone;
    console.keyMap = cfg.consoleKeyMap;

    # R1-59：只写 device/efiSupport 不会打开 loader，必须显式 enable
    boot.loader.grub.enable = cfg.loader == "grub";
    boot.loader.systemd-boot.enable = cfg.loader == "systemd-boot";

    boot.loader.efi.canTouchEfiVariables =
      lib.mkIf (cfg.firmwareType == "efi") cfg.efiCanTouchVariables;

    # efivars 只读时走 removable 路径；nixpkgs 要求它与 canTouch 互斥。
    boot.loader.grub.efiInstallAsRemovable =
      lib.mkIf (cfg.loader == "grub" && cfg.firmwareType == "efi")
        cfg.grubEfiInstallAsRemovable;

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
    # 26.11 的 nvidia 驱动（>=560）仍把 open 默认设为 null，NixOS 在
    # services.xserver.videoDrivers 含 nvidia 时断言 open != null；必须显式选一个。
    hardware.nvidia.open = lib.mkIf (gpuResolved == "nvidia") false;
    hardware.graphics.extraPackages =
      lib.mkIf (gpuResolved == "intel") [ pkgs.intel-media-driver ];

    zramSwap.enable = lib.mkIf (cfg.swap == "zram") true;
    # swap = none 的语义是“没有 swap”，包括 hardware 文件里检测到的 swap 分区。
    swapDevices = lib.mkIf (cfg.swap == "none") (lib.mkForce [ ]);
    hardware.enableRedistributableFirmware = cfg.firmware;

    hardware.facter.reportPath = lib.mkIf (cfg.facterReport != null) cfg.facterReport;
    hardware.facter.detected.graphics.enable = lib.mkIf disableFacterGraphics false;
    # facter 的 AMD 子模块不检查父 graphics.enable，会独立写
    # services.xserver.videoDrivers = [ "modesetting" ]。只有选中 amd 时才让它生效，
    # 否则 gpu=none / 混合卡解析 none / 手选 nvidia/intel 都会被它偷偷加回 modesetting。
    hardware.facter.detected.graphics.amd.enable =
      lib.mkIf (gpuResolved != "amd") false;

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
      {
        assertion =
          !(lib.hasPrefix "hardware-" cfg.hostName)
          && cfg.hostName != "off"
          && cfg.hostName != "installer";
        message = "xnix.machine: hostName 不能以 hardware- 开头，也不能是 off/installer（会与 flake 的 hardware 过滤或字面量配置冲突）";
      }
      {
        assertion = !(cfg.grubEfiInstallAsRemovable && cfg.efiCanTouchVariables);
        message = "xnix.machine: grubEfiInstallAsRemovable = true 时 efiCanTouchVariables 必须为 false";
      }
    ];
  };
}
