{ config, lib, pkgs, ferrinixProfile, ... }:
let
  p = ferrinixProfile;
  c = config.lib.stylix.colors;
  hex = name: "#" + c.${name};

  loginOn = p.desktop.loginManager != "none";
  useRegreet = p.desktop.loginManager == "regreet";

  # ReGreet 是 GTK4/libadwaita；libadwaita 用一组「命名色」画所有控件，
  # 覆盖这些命名色就等于给整个登录界面换肤，和桌面共用 stylix 的 gruvbox 调色板。
  regreetCss = ''
    @define-color window_bg_color ${hex "base00"};
    @define-color window_fg_color ${hex "base05"};
    @define-color view_bg_color ${hex "base00"};
    @define-color view_fg_color ${hex "base05"};
    @define-color headerbar_bg_color ${hex "base01"};
    @define-color headerbar_fg_color ${hex "base05"};
    @define-color card_bg_color ${hex "base01"};
    @define-color card_fg_color ${hex "base05"};
    @define-color dialog_bg_color ${hex "base00"};
    @define-color popover_bg_color ${hex "base01"};
    @define-color accent_color ${hex "base0D"};
    @define-color accent_bg_color ${hex "base0D"};
    @define-color accent_fg_color ${hex "base00"};
    @define-color destructive_color ${hex "base08"};
    @define-color success_color ${hex "base0B"};
    @define-color warning_color ${hex "base0A"};
    @define-color error_color ${hex "base08"};

    /* 登录卡片：半透明底 + 圆角，壁纸还能透出来 */
    .login-box, list.user-list, entry, button, .card {
      border-radius: 12px;
    }
    entry {
      background-color: alpha(${hex "base01"}, 0.85);
      color: ${hex "base05"};
    }
    button.suggested-action {
      background-color: ${hex "base0D"};
      color: ${hex "base00"};
    }
  '';
in
{
  config = lib.mkIf loginOn {
    # greetd（Rust）+ ReGreet（Rust，GTK4）在 cage（极简 kiosk 合成器）里跑。
    # 没有用全套 GDM/SDDM：它们更重，而且 ReGreet 直接复用 GTK4，启动更快。
    services.greetd = {
      enable = true;
      settings.terminal.vt = 1;
    };

    # 让 greeter 的会话菜单能列出 Hyprland（hyprland.desktop 的 Exec 是 start-hyprland）
    services.displayManager.sessionPackages = [ config.programs.hyprland.package ];

    programs.regreet = lib.mkIf useRegreet {
      enable = true;
      settings = {
        background = {
          path = toString p.theming.wallpaper;
          fit = "Cover";
        };
        appearance.greeting_msg = "Ferrinix";
        widget.clock = {
          format = "%A, %e %B  %H:%M";
          label_width = 220;
        };
        GTK = {
          application_prefer_dark_theme = true;
          cursor_theme_name = "Adwaita";
          cursor_blink = true;
        };
        commands = {
          reboot = [ "systemctl" "reboot" ];
          poweroff = [ "systemctl" "poweroff" ];
        };
      };
      extraCss = lib.mkIf p.theming.enable regreetCss;
    };
  };
}
