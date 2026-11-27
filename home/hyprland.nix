{ lib, config, pkgs, ferrinixProfile, ... }:
let
  p = ferrinixProfile;
  on = p.desktop.compositor == "hyprland";
  preset = import ./keybinds/${p.desktop.keymap}.nix { inherit lib pkgs; };
in
{
  config = lib.mkIf on {
    home.stateVersion = "26.05";

    wayland.windowManager.hyprland = {
      enable = true;
      package = null;                      # 系统层已装；HM 用 mkIf (package != null) 守卫，安全
      configType = p.desktop.configType;   # 显式 pin，见 §2.2
      settings = preset;                   # 一个 col.* 都不写，颜色全归 Stylix
      systemd.enable = true;               # hyprland-session.target + dbus-activation-env
      # 不设 plugins：上游模块自己会 plugins = lib.optional wf-shell...，用户层再传会重复
    };

    programs.waybar.enable = true;
    programs.foot.enable = true;
    programs.fuzzel.enable = p.desktop.launcher == "fuzzel";
    services.mako.enable = p.desktop.notifications == "mako";
    services.hyprpaper.enable = lib.mkDefault true;   # Stylix 也会开它；mkDefault 让 profile 可推翻

    # Stylix 的 Home Manager 侧 target：这些选项在 NixOS 层并不存在。
    stylix = lib.mkIf p.theming.enable {
      targets = {
        hyprland.enable = true;
        waybar.enable = true;
        foot.enable = true;
        fuzzel.enable = p.desktop.launcher == "fuzzel";
        mako.enable = p.desktop.notifications == "mako";
        hyprpaper.enable = true;
        hyprlock.enable = true;
        gtk.enable = true;
      };
    };

    # 常驻进程优先 systemd（有 Restart / 退出清理 / 可观测性），而不是 exec-once。
    systemd.user.services.cliphist-store-text = {
      Unit.Description = "cliphist: watch CLIPBOARD (text)";
      Service.ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --type text --watch ${pkgs.cliphist}/bin/cliphist store";
      Service.Restart = "on-failure";
      Install.WantedBy = [ "hyprland-session.target" ];
    };
    systemd.user.services.wlsunset = {
      Unit.Description = "色温随日落变化";
      Service.ExecStart = "${pkgs.wlsunset}/bin/wlsunset -l 30.0 -L 120.0";   # ⚠️ 换成你的经纬度
      Service.Restart = "on-failure";
      Install.WantedBy = [ "hyprland-session.target" ];
    };

    home.packages = with pkgs; [
      foot fuzzel waybar mako hyprpaper wlsunset
    ];
  };
}
