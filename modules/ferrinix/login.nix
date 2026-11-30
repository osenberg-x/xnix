{ config, lib, pkgs, ferrinixProfile, ... }:
let
  p = ferrinixProfile;
  loginOn = p.desktop.loginManager != "none";
  useRegreet = p.desktop.loginManager == "regreet";

  # Stylix 的 regreet target 已经负责：壁纸、GTK 命名色（它的 gtk.css 模板）、
  # 字体、光标、图标、深浅色。这里只加几条排版微调，别再自己写颜色，
  # 否则会和 stylix 的 programs.regreet.extraCss 冲突。
  cardCss = ''
    .login-box, list.user-list, entry, button, .card {
      border-radius: 12px;
    }
    entry {
      min-height: 38px;
    }
  '';
in
{
  config = lib.mkIf loginOn {
    # greetd（Rust）+ ReGreet（Rust/GTK4）跑在 cage（极简 kiosk 合成器）里。
    # 选它而不是 GDM/SDDM：cage 只有几百 KB，ReGreet 直接复用 GTK4 + stylix 配色。
    services.greetd = {
      enable = true;
      settings.terminal.vt = 1;
    };

    # 让 greeter 的会话菜单列出 Hyprland（hyprland.desktop 的 Exec 是 start-hyprland）
    services.displayManager.sessionPackages = [ config.programs.hyprland.package ];

    programs.regreet = lib.mkIf useRegreet {
      # stylix 的 target 会按 stylix.targets.regreet.enable 给这个选项写 false，
      # 所以这里必须 mkForce。
      enable = lib.mkForce true;
      settings = {
        appearance.greeting_msg = "Ferrinix";
        widget.clock = {
          format = "%A, %e %B  %H:%M";
          label_width = 220;
        };
        GTK.cursor_blink = true;
        commands = {
          reboot = [ "systemctl" "reboot" ];
          poweroff = [ "systemctl" "poweroff" ];
        };
      };
    };

    stylix.targets.regreet = lib.mkIf (useRegreet && p.theming.enable) {
      enable = lib.mkForce true;
      extraCss = cardCss;
    };
  };
}
