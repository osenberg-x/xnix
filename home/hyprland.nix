{ lib, config, pkgs, ferrinixProfile, ... }:
let
  p = ferrinixProfile;
  on = p.desktop.compositor == "hyprland";
  preset = import ./keybinds/${p.desktop.keymap}.nix { inherit lib pkgs; };
  useHyprpaper = p.desktop.wallpaper == "hyprpaper";
  makoOn = p.desktop.notifications == "mako";
in
{
  config = lib.mkIf on {
    home.stateVersion = "26.05";

    wayland.windowManager.hyprland = {
      enable = true;
      package = null;                      # 系统层已装；HM 用 mkIf (package != null) 守卫，安全
      configType = p.desktop.configType;   # 显式 pin，见 §2.2
      settings = lib.recursiveUpdate preset {
        # 本 VM 的 vmwgfx 报 physical size 0x0，Hyprland 自动推断成 scale 2.0
        # （1280x800 逻辑只剩 640x400）；显式钉 1.0。
        monitor = [ ", preferred, auto, 1" ];
      };                                   # 一个 col.* 都不写，颜色全归 Stylix
      systemd.enable = true;               # hyprland-session.target + dbus-activation-env
      # 不设 plugins：上游模块自己会 plugins = lib.optional wf-shell...，用户层再传会重复
    };

    # HM 26.05 的 waybar 默认 systemd.enable = false，且没有任何默认 settings；
    # 不显式给这两项，装出来只有一个 style.css，waybar 根本起不来。
    programs.waybar = {
      enable = true;
      systemd.enable = true;
      settings = [
        {
          layer = "top";
          position = "top";
          height = 30;
          spacing = 4;
          modules-left = [ "hyprland/workspaces" "hyprland/window" ];
          modules-center = [ "clock" ];
          modules-right = [ "pulseaudio" "network" "cpu" "memory" "tray" ];

          "hyprland/workspaces" = {
            format = "{name}";
            on-click = "activate";
          };
          "hyprland/window" = {
            max-length = 40;
            separate-outputs = true;
          };
          clock = {
            format = "{:%Y-%m-%d %H:%M}";
            tooltip-format = "<tt>{calendar}</tt>";
          };
          pulseaudio = {
            format = "{icon} {volume}%";
            format-muted = "muted";
            "format-icons" = {
              default = [ "" "" "" ];
            };
            scroll-step = 5;
          };
          network = {
            format-wifi = " {essid}";
            format-ethernet = " {ipaddr}";
            format-disconnected = "offline";
          };
          cpu = {
            format = " {usage}%";
          };
          memory = {
            format = " {percentage}%";
          };
          tray = {
            spacing = 8;
          };
        }
      ];
    };
    programs.foot.enable = true;
    programs.fuzzel.enable = p.desktop.launcher == "fuzzel";
    services.mako.enable = makoOn;

    # HM 的 hyprlock 模块才会写 ~/.config/hypr/hyprlock.conf；
    # NixOS 侧 programs.hyprlock 只装包 + PAM + 拉 hypridle。
    programs.hyprlock = {
      enable = true;
      settings = {
        general = {
          hide_cursor = true;
          ignore_empty_input = true;
        };
        animations = {
          enabled = true;
          fade_in = {
            duration = 300;
            bezier = "easeOutQuint";
          };
          fade_out = {
            duration = 300;
            bezier = "easeOutQuint";
          };
        };
        # stylix 会往同名的 background/input-field 段里合颜色与壁纸路径，
        # 所以这里必须用 attrset（单段）而不是 list，否则类型冲突。
        input-field = {
          monitor = "";
          size = "240, 44";
          outline_thickness = 2;
          rounding = 10;
          dots_size = 0.2;
          dots_spacing = 0.4;
          dots_center = true;
          placeholder_text = "<i>输入密码</i>";
        };
        label = {
          monitor = "";
          text = "$TIME";
          font_size = 42;
          position = "0, 160";
          halign = "center";
          valign = "center";
        };
      };
    };

    # 壁纸 daemon 可替换：hyprpaper 在没显式 DRM modifier 的机器（本 VM）上传
    # dmabuf 会被 Hyprland 拒掉（wl_surface#N: invalid arguments for .attach），
    # 这时用 swaybg（shm 上传）替代，见 NOTES §9。
    # stylix 的 hyprpaper target 会硬写 enable = true，所以这里必须 mkForce。
    services.hyprpaper.enable = lib.mkForce useHyprpaper;

    # NixOS 的 programs.hyprlock 会拉开 services.hypridle，而 hypridle 0.1.7
    # 找不到配置会直接 std::runtime_error 崩掉，这里补一份最小配置。
    xdg.configFile."hypr/hypridle.conf".text = ''
      general {
          lock_cmd = pidof hyprlock || hyprlock
          before_sleep_cmd = loginctl lock-session
          after_sleep_cmd = hyprctl dispatch dpms on
      }

      listener {
          timeout = 300
          on-timeout = loginctl lock-session
      }

      listener {
          timeout = 330
          on-timeout = hyprctl dispatch dpms off
          on-resume = hyprctl dispatch dpms on
      }
    '';

    # Stylix 的 Home Manager 侧 target：这些选项在 NixOS 层并不存在。
    stylix = lib.mkIf p.theming.enable {
      targets = {
        hyprland.enable = true;
        waybar.enable = true;
        foot.enable = true;
        fuzzel.enable = p.desktop.launcher == "fuzzel";
        mako.enable = makoOn;
        hyprpaper.enable = lib.mkForce useHyprpaper;   # stylix 硬写 true，必须 mkForce
        hyprlock.enable = true;
        gtk.enable = true;
      };
    };

    # 常驻进程优先 systemd（有 Restart / 退出清理 / 可观测性），而不是 exec-once。
    systemd.user.services = {
      cliphist-store-text = {
        Unit.Description = "cliphist: watch CLIPBOARD (text)";
        Service.ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --type text --watch ${pkgs.cliphist}/bin/cliphist store";
        Service.Restart = "on-failure";
        Install.WantedBy = [ "hyprland-session.target" ];
      };

      wlsunset = {
        Unit.Description = "色温随日落变化";
        Service.ExecStart = "${pkgs.wlsunset}/bin/wlsunset -l 30.0 -L 120.0";   # ⚠️ 换成你的经纬度
        Service.Restart = "on-failure";
        Install.WantedBy = [ "hyprland-session.target" ];
      };

      # HM 26.05 的 mako 模块只写配置、不建服务，得自己拉起来。
      mako = lib.mkIf makoOn {
        Unit.Description = "mako 通知守护";
        Service.ExecStart = "${pkgs.mako}/bin/mako";
        Service.Restart = "on-failure";
        Install.WantedBy = [ "hyprland-session.target" ];
      };

      swaybg = lib.mkIf (!useHyprpaper) {
        Unit.Description = "swaybg 壁纸";
        Service.ExecStart = "${pkgs.swaybg}/bin/swaybg -m fill -i ${p.theming.wallpaper}";
        Service.Restart = "on-failure";
        Install.WantedBy = [ "hyprland-session.target" ];
      };
    };

    home.packages = with pkgs; [
      foot fuzzel waybar mako wlsunset
    ] ++ lib.optional (p.desktop.wallpaper == "swaybg") swaybg;
  };
}
