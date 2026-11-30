{ lib, config, pkgs, ferrinixProfile, ... }:
let p = ferrinixProfile;
in
{
  config = lib.mkIf (p.theming.enable && config.ferrinix.enable) {
    stylix = {
      # stylix.enable 默认是 false；方案 §2.6 没写这一行，补上才真的生效。
      enable = true;
      image = p.theming.wallpaper;
      base16Scheme = "${pkgs.base16-schemes}/share/themes/${p.theming.scheme}.yaml";

      # 只在这里写 NixOS 层存在的 target（实测集合见 stylix release-26.05：
      # chromium console feh fish font-packages fontconfig glance gnome
      # gnome-text-editor grub gtk gtksourceview kmscon lightdm limine
      # nixos-icons nixvim nvf plymouth qt regreet spicetify）。
      # foot/fuzzel/mako/waybar/hyprpaper/hyprlock/hyprland 是 Home Manager 侧
      # target，写在 home/hyprland.nix 里；写在 NixOS 层会报
      # "The option `stylix.targets.foot' does not exist"。
      targets = {
        gtk.enable = true;
        qt.enable = true;
      };
      # gruvbox-dark-hard 是暗色方案；显式写死 polarity，否则 stylix 的
      # regreet target 拿到 "either"、把 GTK 深色偏好算成 false（登录界面变亮色）。
      polarity = "dark";
    };
  };
}
