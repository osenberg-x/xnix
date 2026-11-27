{ lib, pkgs, ferrinixProfile, config, ... }:
let
  on = ferrinixProfile.desktop.compositor == "hyprland" && config.ferrinix.enable;
in
{
  config = lib.mkIf on {
    programs.hyprland = {
      enable = true;
      xwayland.enable = true;          # 默认即 true；写出来是为了"物化可见"
      withUWSM = false;                # P0 用 start-hyprland
      # package 保持默认 pkgs.hyprland（26.05 = 0.55.4）
      # portalPackage 保持默认 xdg-desktop-portal-hyprland
      # systemd.setPath.enable 保持默认（0.55.4 上为 false，别开）
    };

    # 上游 module 已自动做，重复写只会制造冲突，不要碰：
    #   environment.systemPackages = [ package ]
    #   environment.pathsToLink = [ "/share/hypr" ]（lua stub）
    #   security.wrappers.Hyprland（cap_sys_nice+ep）
    #   xdg.portal.{enable, extraPortals=[xdph], configPackages}
    #   services.displayManager.sessionPackages = [ package ]（DM 能列出 Hyprland 会话）

    programs.hyprlock.enable = true;   # 锁屏。闲置触发锁定用 services.hypridle（P1，见 §7 第 2 条）

    # live ISO：没有 HM，所以会话件必须放系统层（§12.3 依赖这一段）
    # 单个赋值搞定：同一个 attrset 里重复写同名键是 Nix 解析错误（不是合并冲突）
    environment.systemPackages = with pkgs; [
      hyprpicker hyprshot wayshot satty wf-recorder
      cliphist wl-clipboard xdg-user-dirs
    ]
    ++ lib.optionals config.ferrinix.desktop.live [ waybar fuzzel mako hyprpaper foot ]
    ++ map (n: pkgs.${n} or (builtins.throw "ferrinix: 包名不存在: ${n}")) ferrinixProfile.apps;
  };
}
