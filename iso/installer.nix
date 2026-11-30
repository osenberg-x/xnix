{ lib, config, pkgs, nixpkgsPaths, ... }:
{
  # 三个模块文件在 nixos-26.05 已核过；路径由 flake 的 nixpkgsPaths 传入
  imports = [
    "${nixpkgsPaths.nixpkgs.outPath}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
    ../modules/xnix/options.nix
    ../modules/xnix/desktop/hyprland.nix
  ];

  # live 用同一份 profile，但关主题、开 live 分支（见 §2.5 的 live 段）
  _module.args.xnixProfile =
    (import ../hosts/profiles/station.nix)
    // { theming = (import ../hosts/profiles/station.nix).theming // { enable = false; }; };
  xnix.desktop.live = true;

  # live 环境：getty 自动登录用户 nixos；root empty password；nixos 可免密 sudo。
  services.getty.helpLine = lib.mkForce ''
    Xnix live: 用户 nixos 已自动登录（空密码），root 空密码。
    要 SSH 请先执行 sudo passwd nixos。装机命令：xnix-install --root /mnt --host station
  '';

  isoImage.volumeID = "XNIX";          # 模块里有断言：≤32 字符
  isoImage.edition = "xnix";           # base 用 mkOverride 500 设 "minimal"；普通赋值优先级更高

  hardware.enableRedistributableFirmware = lib.mkDefault true;

  system.stateVersion = "26.05";

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "xnix-install" (builtins.readFile ./xnix-install.sh))
  ];
}
