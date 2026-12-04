{ lib, pkgs, xnixProfile, config, ... }:
let
  on = xnixProfile.desktop.compositor == "hyprland" && config.xnix.enable;
in
{
  config = lib.mkIf on {
    programs.hyprland = {
      enable = true;
      xwayland.enable = true;          # 默认即 true；写出来是为了"物化可见"
      withUWSM = false;                # P0 用 start-hyprland
      # package 保持默认 pkgs.hyprland（26.11 = 0.57.2）
      # portalPackage 保持默认 xdg-desktop-portal-hyprland
      # systemd.setPath.enable 保持默认（0.57.2 上为 false，别开）
    };

    # 上游 module 已自动做，重复写只会制造冲突，不要碰：
    #   environment.systemPackages = [ package ]
    #   environment.pathsToLink = [ "/share/hypr" ]（lua stub）
    #   26.11 起上游不再装 cap_sys_nice wrapper，改由 rtkit 处理实时调度；base 已开 security.rtkit
    #   xdg.portal.{enable, extraPortals=[xdph], configPackages}
    #   services.displayManager.sessionPackages = [ package ]（DM 能列出 Hyprland 会话）

    # 锁屏用 swaylock + hypridle。原方案用 hyprlock，但 hyprlock 0.9.5 在
    # Hyprland 0.57.2 + vmwgfx（无显式 dmabuf modifier）上做 screencopy 时
    # 被拒：`wl_display: error 1: invalid arguments for
    # zwlr_screencopy_frame_v1#N.copy` → hyprlock.cpp:412 ASSERTION FAILED。
    # 这不是配置问题，换有 ext-session-lock-v1 的 swaylock。
    services.hypridle.enable = true;
    security.pam.services.swaylock = { };

    # live ISO：没有 HM，所以会话件必须放系统层（§12.3 依赖这一段）
    # 单个赋值搞定：同一个 attrset 里重复写同名键是 Nix 解析错误（不是合并冲突）
    environment.systemPackages = with pkgs; [
      hyprpicker hyprshot wayshot satty wf-recorder
      cliphist wl-clipboard xdg-user-dirs swaylock
    ]
    ++ lib.optionals config.xnix.desktop.live [ waybar fuzzel mako hyprpaper foot ]
    ++ map (n: pkgs.${n} or (builtins.throw "xnix: 包名不存在: ${n}")) xnixProfile.apps;
  };
}
