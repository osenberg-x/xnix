{ lib, pkgs, ... }:
{
  general = {
    gaps_in = 5;
    gaps_out = 10;
    # 方案原文写的是 `borders = true`，Hyprland 0.55.4 没有这个选项
    # （`Hyprland --verify-config` 报 config option <general:borders> does not exist）。
    # 边框宽度用 border_size 表达，颜色由 stylix 写 col.active_border / col.inactive_border。
    border_size = 2;
    layout = "dwindle";
  };

  decoration = {
    rounding = 10;
    blur.enabled = true;
    # 方案原文的 decoration.animate_windows 不存在，动画由 animations.enabled 统一开关，
    # 具体曲线用 animation = ... 定义；这里只保留开关。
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
  # 0.55.4 的 bind 行必须是 4 段（MODS, KEY, DISPATCHER, ARGS），
  # 把 "SUPER TAB" 写在一段里会被解析成 key=workspace、dispatcher=+1 而报错。
  bind = [
    "SUPER, RETURN, exec, foot"
    "SUPER, D, exec, fuzzel"
    "SUPER, Q, killactive,"
    "SUPER SHIFT, Q, exit,"
    "SUPER CONTROL, L, exec, ferrinix-lock"
    "SUPER, LEFT, movefocus, l"
    "SUPER, RIGHT, movefocus, r"
    "SUPER, U, movefocus, u"
    "SUPER, I, movefocus, d"
    "SUPER, 1, workspace, 1"
    "SUPER, 2, workspace, 2"
    "SUPER, 3, workspace, 3"
    "SUPER SHIFT, 1, movetoworkspace, 1"
    "SUPER, TAB, workspace, +1"
  ];

  binde = [
    "SUPER CONTROL, RIGHT, resizeactive, 10 0"
    "SUPER CONTROL, LEFT, resizeactive, -10 0"
    "SUPER CONTROL, U, resizeactive, 0 10"
    "SUPER CONTROL, I, resizeactive, 0 -10"
  ];

  # 0.55.4 的 bindm 不接受旧写法里的 M/R 标志位（报 bind: too many args），
  # 鼠标键改用 evdev 编码：273 = BTN_RIGHT，274 = BTN_MIDDLE。
  bindm = [
    "SUPER, mouse:273, movewindow"
    "SUPER, mouse:274, resizewindow"
  ];
}
