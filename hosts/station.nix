{ lib, config, pkgs, ferrinixProfile, ... }:
{
  imports = [
    ../modules/ferrinix/options.nix
    ../modules/ferrinix/desktop/hyprland.nix
    ../modules/ferrinix/theming.nix
    ../modules/ferrinix/login.nix
    ../modules/ferrinix/autodetect.nix
    ./hardware-station.nix
  ];

  networking.hostName = ferrinixProfile.hostname;
  networking.networkmanager.enable = true;
  systemd.services.NetworkManager-wait-online.enable = false;
  time.timeZone = ferrinixProfile.timezone;
  i18n.defaultLocale = ferrinixProfile.locale;

  # 这台机器是 BIOS 固件（非 EFI），所以用 GRUB 而不是 systemd-boot。
  # 方案 §2.3 的两行 systemd-boot 已按 §8 第 15 条改成下面两行。
  boot.loader.grub.enable = true;
  boot.loader.grub.device = "/dev/sda";

  # 本机额外需求：无头 SSH 维护入口（方案原文没有这一段）。
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = true;
      PermitRootLogin = "no";
    };
  };

  # 音频：Wayland 桌面硬依赖
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };

  # 中文输入：26.05 里 `i18n.inputMethod.enabled` 已标记 deprecated（仍可用但会告警），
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

  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" "video" "render" ];
    initialPassword = "nixos";            # 装完立刻 `passwd`
  };

  environment.systemPackages = with pkgs; [
    git curl neovim fastfetch tmux htop rsync unzip file wget vim
    (pkgs.writeShellScriptBin "ferrinix-check" ''
      set -e
      hyprctl version | head -3
      hyprctl getoption general:gaps_out
      systemctl --user is-active --quiet mako waybar swaybg hypridle cliphist-store-text && echo "user services OK"
      test -s ''${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.conf && echo "hyprland.conf OK"
      grep -q 'col.active_border' ''${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.conf && echo "Stylix OK"
    '')
  ];

  # 字体（属性名已在 26.05 包库核对：noto-fonts-cjk 已改名）
  fonts.packages = with pkgs; [
    noto-fonts noto-fonts-cjk-sans noto-fonts-cjk-serif noto-fonts-color-emoji
  ];

  # 注意：只写 services.pipewire.enable 就够——
  # services.pipewire.wireplumber.enable 的默认值就是 config.services.pipewire.enable，
  # 而 26.05 里根本没有 services.wireplumber 这个命名空间。

  # VMware 虚机事实
  virtualisation.vmware.guest.enable = true;
  zramSwap.enable = true;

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

  # Ferrinix 身份（方案 §13 第 1 件）：改用原生选项生成 os-release，
  # 避免 environment.etc."os-release" 与 NixOS 自己的 source 定义打架。
  system.nixos.distroName = "Ferrinix";
  system.nixos.distroId = "ferrinix";

  system.stateVersion = "26.05";
}
