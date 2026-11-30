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

    # greetd 的 greeter 会话是 class=greeter，pam_systemd（和 greetd 自己）
    # 都不会给 greeter 留 XDG_RUNTIME_DIR；而 cage 没有这个变量会立刻退出
    # （实测日志："XDG_RUNTIME_DIR is not set in the environment"），随后
    # greetd 反复报 "greeter exited without creating a session" 直到
    # start-limit-hit。服务级 environment 也会被 PAM 清掉，所以在 greeter
    # 命令里显式 export 一次。
    #
    # 另外 greeter 会话拿不到 seat（libseat 的 logind 后端直接失败，builtin
    # 后端又因为不是 root 打不开 tty0），所以改走 seatd：seatd 以 root 打开
    # VT/DRM，再把 fd 发给 seat 组里的 greeter。
    users.users.greeter = {
      uid = 993;
      extraGroups = [ "video" "render" "seat" ];
    };
    services.seatd.enable = true;
    systemd.services.greetd = {
      serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/install -d -m 0700 -o greeter -g greeter /run/user/993";
      # seatd 就绪后再起 greeter，避免第一个 greeter 撞上 socket 还没建好
      after = [ "seatd.service" ];
      wants = [ "seatd.service" ];
    };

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

    # 覆盖 programs.regreet 生成的 default_session.command，只为在 cage 前面
    # 补一句 export（原因见上面注释）。
    services.greetd.settings.default_session = lib.mkIf useRegreet {
      user = "greeter";
      command = lib.mkForce (
        "sh -c 'export XDG_RUNTIME_DIR=/run/user/993; exec "
        + "${pkgs.dbus}/bin/dbus-run-session ${pkgs.cage}/bin/cage -s -d -- "
        + "${config.programs.regreet.package}/bin/regreet'"
      );
    };

    stylix.targets.regreet = lib.mkIf (useRegreet && p.theming.enable) {
      enable = lib.mkForce true;
      extraCss = cardCss;
    };
  };
}
