{ lib, pkgs, ... }:
{
  general = {
    gaps_in = 5;
    gaps_out = 10;
    borders = true;
    layout = "dwindle";
  };

  decoration = {
    rounding = 10;
    blur.enabled = true;
    animate_windows = true;
  };

  input = {
    kb_layout = "us";
    follow_mouse = 1;
    repeat_rate = 25;
    repeat_delay = 600;
  };

  animations.enabled = true;

  # 不用 $mainMod 变量：settings 是 attrset，生成的行序由 key 排序决定，
  # 变量定义与使用的前后顺序不可依赖（hyprlang 要求变量在使用前定义）。
  bind = [
    "SUPER, RETURN, exec, foot"
    "SUPER, D, exec, fuzzel"
    "SUPER, Q, killactive,"
    "SUPER SHIFT, Q, exit,"
    "SUPER CONTROL, L, exec, hyprlock"
    "SUPER, LEFT, movefocus, l"
    "SUPER, RIGHT, movefocus, r"
    "SUPER, U, movefocus, u"
    "SUPER, I, movefocus, d"
    "SUPER, 1, workspace, 1"
    "SUPER, 2, workspace, 2"
    "SUPER, 3, workspace, 3"
    "SUPER SHIFT, 1, movetoworkspace, 1"
    "SUPER TAB, workspace, +1"
  ];

  binde = [
    "SUPER CONTROL, RIGHT, resizeactive, 10 0"
    "SUPER CONTROL, LEFT, resizeactive, -10 0"
    "SUPER CONTROL, U, resizeactive, 0 10"
    "SUPER CONTROL, I, resizeactive, 0 -10"
  ];

  bindm = [
    "SUPER, mouse2, M, movewindow"
    "SUPER, mouse3, R, resizewindow"
  ];
}
