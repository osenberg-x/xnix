{ lib, config, pkgs, nixpkgsPaths, xnixRepo, ... }:
{
  # 三个模块文件在 nixos-26.11 基线上使用；路径由 flake 的 nixpkgsPaths 传入
  imports = [
    "${nixpkgsPaths.nixpkgs.outPath}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
    ../modules/xnix/options.nix
    ../modules/xnix/desktop/hyprland.nix
  ];

  # live 用同一份 profile，但关主题、开 live 分支（见 §2.5 的 live 段）
  _module.args.xnixProfile =
    (import ../hosts/profiles/default.nix)
    // { theming = (import ../hosts/profiles/default.nix).theming // { enable = false; }; };
  xnix.desktop.live = true;

  # live 环境：getty 自动登录用户 nixos；root empty password；nixos 可免密 sudo。
  services.getty.helpLine = lib.mkForce ''
    Xnix live: 用户 nixos 已自动登录（空密码），root 空密码。
    要 SSH 请先执行 sudo passwd nixos。装机命令：xnix-install --root /mnt --host station
  '';

  isoImage.volumeID = "XNIX";          # 模块里有断言：≤32 字符
  isoImage.edition = "xnix";           # base 用 mkOverride 500 设 "minimal"；普通赋值优先级更高

  hardware.enableRedistributableFirmware = lib.mkDefault true;

  # live 环境基线；目标系统的 stateVersion 由 host 的 base.nix 决定。
  system.stateVersion = "26.11";

  # §12：live 环境默认不开 flakes；5.5 的 nix eval 和 nixos-install 都依赖它。
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    substituters = [
      "https://mirrors.ustc.edu.cn/nix-channels/store"
      "https://mirror.nju.edu.cn/nix-channels/store"
      "https://mirror.sjtu.edu.cn/nix-channels/store"
      "https://cache.nixos.org"
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    ];
  };

  # ISO 内仓库固定放 /etc/xnix/repo；/etc 项是符号链接，CLI 复制时必须解引用。
  environment.etc."xnix/repo".source = xnixRepo;
  environment.etc."xnix/live".text = "";

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "xnix-install" (builtins.readFile ./xnix-install.sh))
    pkgs.nixos-facter
    pkgs.dosfstools
    pkgs.e2fsprogs
    pkgs.btrfs-progs
    pkgs.curl
  ];
}
