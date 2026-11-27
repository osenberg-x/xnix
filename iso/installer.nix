{ lib, config, pkgs, nixpkgsPaths, ... }:
{
  # 三个模块文件在 nixos-26.05 已核过；路径由 flake 的 nixpkgsPaths 传入
  imports = [
    "${nixpkgsPaths.nixpkgs.outPath}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
    ../modules/ferrinix/options.nix
    ../modules/ferrinix/desktop/hyprland.nix
  ];

  # live 用同一份 profile，但关主题、开 live 分支（见 §2.5 的 live 段）
  _module.args.ferrinixProfile =
    (import ../hosts/profiles/station.nix)
    // { theming = (import ../hosts/profiles/station.nix).theming // { enable = false; }; };
  ferrinix.desktop.live = true;

  # live 环境：getty 自动登录用户 nixos；root empty password；nixos 可免密 sudo。
  services.getty.helpLine = lib.mkForce ''
    Ferrinix live: 用户 nixos 已自动登录（空密码），root 空密码。
    要 SSH 请先执行 sudo passwd nixos。装机命令：ferrinix-install --root /mnt --host station
  '';

  isoImage.volumeID = "FERRINIX";          # 模块里有断言：≤32 字符
  isoImage.edition = "ferrinix";           # base 用 mkOverride 500 设 "minimal"；普通赋值优先级更高

  hardware.enableRedistributableFirmware = lib.mkDefault true;

  system.stateVersion = "26.05";

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "ferrinix-install" (builtins.readFile ./ferrinix-install.sh))
  ];
}
