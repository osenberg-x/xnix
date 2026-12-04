{ config, lib, pkgs, ... }:
{
  imports = [
    ./options.nix
    ./machine.nix
    ./desktop/hyprland.nix
    ./theming.nix
    ./login.nix
    ./autodetect.nix
  ];

  networking.networkmanager.enable = true;
  systemd.services.NetworkManager-wait-online.enable = false;

  i18n.defaultLocale = "zh_CN.UTF-8";

  # SSH 维护入口：只开服务；密码登录由 xnix.machine.sshPasswordLogin 决定（R1-40）
  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "no";
  };

  # 音频：Wayland 桌面硬依赖
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };

  # 中文输入：26.05 起 `i18n.inputMethod.enabled` 已标记 deprecated（26.11 仍可用但会告警），
  # 改用新写法 type + enable = true。
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
  };

  # GTK 主题要靠 dconf 才被应用读到；Stylix 会写 GTK 主题
  programs.dconf.enable = true;

  # home-manager 的 dconf 激活步骤在 systemd 服务环境里执行 `dconf load`，
  # 该环境没有登录 shell 的 XDG_DATA_DIRS，dbus 找不到
  # /run/current-system/sw/share/dbus-1/services/ca.desrt.dconf.service，
  # 报 "GDBus.Error ... The name is not activatable"，整个 HM 激活因此失败。
  # 实测补上这一条后 HM 激活通过。
  systemd.services.home-manager-nixos.environment.XDG_DATA_DIRS =
    "/run/current-system/sw/share";

  # 第一阶段固定用户名 nixos（D11）；装完第一件事是 `passwd`
  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" "video" "render" ];
    initialPassword = "nixos";
  };

  environment.systemPackages = with pkgs; [
    git curl neovim fastfetch tmux htop rsync unzip file wget vim
    nixos-facter
    (pkgs.writeShellScriptBin "xnix-check" ''
      set -e
      hyprctl version | head -3
      hyprctl getoption general:gaps_out
      systemctl --user is-active --quiet mako waybar swaybg hypridle cliphist-store-text && echo "user services OK"
      test -s ''${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.conf && echo "hyprland.conf OK"
      grep -q 'col.active_border' ''${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.conf && echo "Stylix OK"
    '')
  ];

  # 字体（属性名已在 26.11 包库核对：noto-fonts-cjk 已改名）
  fonts.packages = with pkgs; [
    noto-fonts noto-fonts-cjk-sans noto-fonts-cjk-serif noto-fonts-color-emoji
  ];

  # 国内 binary cache（系统级，比 flake nixConfig 更早生效）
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
    auto-optimise-store = true;
  };
  nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 14d"; };
  nixpkgs.config.allowUnfree = true;

  # Xnix 身份：改用原生选项生成 os-release，
  # 避免 environment.etc."os-release" 与 NixOS 自己的 source 定义打架。
  system.nixos.distroName = "Xnix";
  system.nixos.distroId = "xnix";

  # 每台主机的兼容基线：station 在 host 文件里写 26.11；首次真实安装后锁定。
  system.stateVersion = config.xnix.machine.stateVersion;
}
