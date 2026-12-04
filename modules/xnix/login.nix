{ config, lib, pkgs, xnixProfile, ... }:
let
  p = xnixProfile;
  loginOn = p.desktop.loginManager != "none" && config.xnix.enable;
  useRegreet = p.desktop.loginManager == "regreet";

  # vmwgfx 没有显式 DRM modifier：GTK4 的 GL/dmabuf 路径会被合成器断开，
  # 需要强制软件渲染；实体机保持默认 GL（R1-21）。
  vmwgfx = config.virtualisation.vmware.guest.enable;
  vmwgfxGtkEnv = lib.optionalString vmwgfx "GSK_RENDERER=cairo GDK_DEBUG=no-gl ";
  vmwgfxCursorEnv = lib.optionalString vmwgfx "WLR_NO_HARDWARE_CURSORS=1; ";

  # ReGreet 的默认会话缓存里要写用户名；取第一个普通用户（本机就是 nixos），
  # 不再把用户名硬编码第二遍。
  primaryUser =
    builtins.head (builtins.filter
      (n: config.users.users.${n}.isNormalUser or false)
      (builtins.attrNames config.users.users));


  # Stylix 的 regreet target 已经负责：壁纸、GTK 命名色（它的 gtk.css 模板）、
  # 字体、光标、图标、深浅色。这里只加几条排版微调，别再自己写颜色，
  # 否则会和 stylix 的 services.displayManager.regreet.extraCss 冲突。
  cardCss = ''
    /* R3-25：ReGreet 0.5.0 把 background.path 当循环媒体加载，静态图也会
       持续重开文件；fd 涨到 1024 后 GTK 建 shm cursor 失败、SIGTRAP。
       改用 CSS 画壁纸，避开 background.path。 */
    window, window.background {
      background-image: url("file://${p.theming.wallpaper}");
      background-size: cover;
      background-position: center;
      background-repeat: no-repeat;
    }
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

    # 让 greeter 的会话菜单列出 Hyprland（hyprland.desktop 的 Exec 是 start-hyprland）。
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
      home = "/var/lib/greeter";
      extraGroups = [ "video" "render" "seat" ];
    };
    services.seatd.enable = true;
    systemd.services.greetd = {
      serviceConfig.ExecStartPre = "${pkgs.coreutils}/bin/install -d -m 0700 -o greeter -g greeter /run/user/993 /var/lib/greeter";
      # seatd 就绪后再起 greeter，避免第一个 greeter 撞上 socket 还没建好
      after = [ "seatd.service" ];
      wants = [ "seatd.service" ];
    };

    services.displayManager.regreet = lib.mkIf useRegreet {
      # stylix 的 target 会按 stylix.targets.regreet.enable 给这个选项写 false，
      # 所以这里必须 mkForce。
      enable = lib.mkForce true;
      settings = {
        # R3-25：见 cardCss；不要给 background.path，否则 ReGreet 0.5.0
        # 在 GTK 4.24 上会泄漏图片 fd 并最终 SIGTRAP。
        background = lib.mkForce { fit = "Cover"; };
        appearance.greeting_msg = "Xnix";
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

    # 覆盖 services.displayManager.regreet 生成的 default_session.command，只为在 cage 前面
    # 补几句 export（原因见上面注释）。
    #
    # 下面两句只在 virtualisation.vmware.guest.enable 时拼进去（实体机走默认 GL）。
    # GSK_RENDERER=cairo / GDK_DEBUG=no-gl：vmwgfx 的 GEM handle 不能 close
    # （cage 日志 drmCloseBufferHandle / wlr_linux_dmabuf_v1 close handle 报
    # Invalid argument），GTK4 默认的 GL 渲染走 dmabuf 就会被合成器断开
    # （regreet 报 "Error 71 (协议错误)"）。强制软件渲染走 wl_shm 绕开这条路。
    # HOME 给一个可写目录，否则 GTK 连 shader cache / dconf 都写不了。
    #
    # XCURSOR_*：greeter 环境里没有主题名，wlroots 于是按默认名 "default" 找
    # 光标主题——系统里没有这个目录（只有 Adwaita/hicolor/locolor），光标图
    # 片加载失败就完全不画指针（鼠标移到登录界面看不到箭头）。显式指定
    # Adwaita，并把主题目录放进 XCURSOR_PATH（cage 自己也用它画指针）。
    environment.systemPackages = [ pkgs.adwaita-icon-theme ];
    services.greetd.settings.default_session = lib.mkIf useRegreet {
      user = "greeter";
      command = lib.mkForce (
        "sh -c 'export XDG_RUNTIME_DIR=/run/user/993 HOME=/var/lib/greeter "
        + vmwgfxGtkEnv
        + "XCURSOR_THEME=Adwaita XCURSOR_SIZE=24 "
        + "XCURSOR_PATH=${pkgs.adwaita-icon-theme}/share/icons:/run/current-system/sw/share/icons "
        + vmwgfxCursorEnv
        + "exec "
        + "${pkgs.dbus}/bin/dbus-run-session ${pkgs.cage}/bin/cage -s -d -- "
        + "${config.services.displayManager.regreet.package}/bin/regreet'"
      );
    };

    stylix.targets.regreet = lib.mkIf (useRegreet && p.theming.enable) {
      enable = lib.mkForce true;
      extraCss = cardCss;
    };

    # ReGreet（0.5.0）只按“上次会话”缓存预选会话（model.rs 里 active_session_id
    # 初值是 None），首次登录下拉框是空的；直接点 Login 会退化成用登录 shell
    # 启动会话。这里把缓存预置成第一次正常登录后的样子：默认用户 + Hyprland。
    systemd.services.regreet-default-session = lib.mkIf useRegreet {
      description = "Seed ReGreet cache with the default user/session";
      wantedBy = [ "greetd.service" ];
      before = [ "greetd.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        install -d -m 0755 /var/lib/regreet
        if [ ! -e /var/lib/regreet/state.toml ]; then
          cat > /var/lib/regreet/state.toml <<'EOF'
        last_user = "${primaryUser}"
        [user_to_last_sess]
        ${primaryUser} = "Hyprland"
        EOF
          chown greeter:greeter /var/lib/regreet/state.toml
          chmod 0644 /var/lib/regreet/state.toml
        fi
      '';
    };
  };
}
