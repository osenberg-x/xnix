{ lib, config, pkgs, xnixProfile, ... }:
let
  p = xnixProfile;
  on = p.desktop.compositor == "hyprland";
  preset = import ./keybinds/${p.desktop.keymap}.nix { inherit lib pkgs; };
  useHyprpaper = p.desktop.wallpaper == "hyprpaper";
  makoOn = p.desktop.notifications == "mako";
  # hyprlock 0.9.5 在 Hyprland 0.55.4 + vmwgfx 上 screencopy 被拒会直接 abort，
  # 锁屏改用 swaylock（ext-session-lock-v1）；键位与 hypridle 都指向这个 wrapper。
  lock = pkgs.writeShellScriptBin "xnix-lock" ''
    exec ${pkgs.swaylock}/bin/swaylock -f -i ${p.theming.wallpaper} --scaling fill
  '';
in
{
  config = lib.mkIf on {
    wayland.windowManager.hyprland = {
      enable = true;
      package = null;                      # 系统层已装；HM 用 mkIf (package != null) 守卫，安全
      # HM 的 Hyprland 模块在 portalPackage != null 时会再开一份 xdg.portal；
      # 但 package=null 让它的 configPackages 为空，HM 26.11 因此报
      # “xdg-desktop-portal 1.17 ... configPackages” 警告，且与系统层
      # programs.hyprland 的 portal 配置重复。portal 统一交给系统层。
      portalPackage = null;
      configType = p.desktop.configType;   # 显式 pin，见 §2.2
      settings = lib.recursiveUpdate preset {
        # 本 VM 的 vmwgfx 报 physical size 0x0，Hyprland 自动推断成 scale 2.0
        # （1280x800 逻辑只剩 640x400）；显式钉 1.0。
        monitor = [ { output = ""; mode = "preferred"; position = "auto"; scale = 1; } ];
      };                                   # 一个 col.* 都不写，颜色全归 Stylix
      systemd.enable = true;               # hyprland-session.target + dbus-activation-env
      # 不设 plugins：上游模块自己会 plugins = lib.optional wf-shell...，用户层再传会重复
    };

    # 当前 HM（26.11）的 waybar 默认 systemd.enable = false，且没有任何默认 settings；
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
            # 不给 persistent-workspaces：那个选项是“按输出预占 N 个空格子”，
            # 写 "*" = 9 就是开机先在顶栏摆出 1..9 九个桌面，而 Hyprland 自己
            # 启动时只建 1 个。去掉后只列合成器里真实存在的工作区：开机一个 "1"，
            # 按 SUPER+4 才多出 4。
            # 代价是 Hyprland 的默认规则：空 且 非当前 的工作区会被销毁
            # （workspace rule 的 persistent 才保留），所以空着切走的那格会消失。
            # 想把 "1" 永远钉住：另加 "persistent-workspaces" = { "*" = 1; }。
            "sort-by" = "number";   # 动态新增按数字排，10 不会排到 1 后面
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

    # hyprlock 0.9.5 在本栈上 screencopy 被拒（crash report 见 NOTES §12），
    # 所以这里不再配置 hyprlock，改用上面的 xnix-lock（swaylock）。

    # 壁纸 daemon 可替换：hyprpaper 在没显式 DRM modifier 的机器（本 VM）上传
    # dmabuf 会被 Hyprland 拒掉（wl_surface#N: invalid arguments for .attach），
    # 这时用 swaybg（shm 上传）替代，见 NOTES §9。
    # stylix 的 hyprpaper target 会硬写 enable = true，所以这里必须 mkForce。
    services.hyprpaper.enable = lib.mkForce useHyprpaper;

    # hypridle 0.1.7 找不到配置会直接 std::runtime_error 崩掉，这里补一份最小配置；
    # 锁定命令走 xnix-lock（swaylock），不用 hyprlock（见上）。
    xdg.configFile."hypr/hypridle.conf".text = ''
      general {
          lock_cmd = pidof swaylock || ${lock}/bin/xnix-lock
          before_sleep_cmd = loginctl lock-session
          after_sleep_cmd = hyprctl dispatch dpms on
      }

      listener {
          timeout = 300
          on-timeout = ${lock}/bin/xnix-lock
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

      # 当前 HM（26.11）的 mako 模块只写配置、不建服务，得自己拉起来。
      mako = lib.mkIf makoOn {
        Unit.Description = "mako 通知守护";
        Service.ExecStart = "${pkgs.mako}/bin/mako";
        Service.Restart = "on-failure";
        Install.WantedBy = [ "hyprland-session.target" ];
      };

      # waybar 在 Hyprland 完全就绪前启动会 exit-code；关掉启动频率限制并自动重试，
      # 否则会积攒到 start-limit-hit（登录后顶栏不出现）。
      waybar = {
        Unit.StartLimitIntervalSec = "0";
        Service.Restart = "on-failure";
        Service.RestartSec = 2;
      };

      swaybg = lib.mkIf (!useHyprpaper) {
        Unit.Description = "swaybg 壁纸";
        Service.ExecStart = "${pkgs.swaybg}/bin/swaybg -m fill -i ${p.theming.wallpaper}";
        Service.Restart = "on-failure";
        Install.WantedBy = [ "hyprland-session.target" ];
      };
    };

    home.packages = with pkgs; [
      foot fuzzel waybar mako wlsunset lock
    ] ++ lib.optional (p.desktop.wallpaper == "swaybg") swaybg;
  };
}
