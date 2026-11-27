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
      targets = {
        waybar.enable = true;
        hyprland.enable = true;    # 写 decoration.shadow.color / general.col.*_border /
                                   # group.col.border_* / group.groupbar.* / misc.background_color
        mako.enable = (p.desktop.notifications == "mako");
        fuzzel.enable = (p.desktop.launcher == "fuzzel");
        hyprpaper.enable = true;   # 联动 services.hyprpaper + misc.disable_hyprland_logo
        hyprlock.enable = true;
        foot.enable = true;
        gtk.enable = true;
        # fcitx5：stylix release-26.05 里没有 stylix.targets.fcitx5 这个选项（阶段实测报错），
        # 输入法主题不在 P0 范围内，先不启用。
      };
      # polarity / opacity 等顶层选项名不在本文档写死（§8 项 3）；默认值不影响跑通
    };
  };
}
