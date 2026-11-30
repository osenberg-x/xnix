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
    "SUPER CONTROL, L, exec, xnix-lock"
    "SUPER, LEFT, movefocus, l"
    "SUPER, RIGHT, movefocus, r"
    "SUPER, U, movefocus, u"
    "SUPER, I, movefocus, d"
    # Hyprland 的工作区是动态的、没有数量上限；这里只是把 1..10 绑到键上。
    # 方案 §2.8 只写了 1..3，按 SUPER+4 没反应不是上限，是没绑。
    "SUPER, 1, workspace, 1"
    "SUPER, 2, workspace, 2"
    "SUPER, 3, workspace, 3"
    "SUPER, 4, workspace, 4"
    "SUPER, 5, workspace, 5"
    "SUPER, 6, workspace, 6"
    "SUPER, 7, workspace, 7"
    "SUPER, 8, workspace, 8"
    "SUPER, 9, workspace, 9"
    "SUPER, 0, workspace, 10"
    "SUPER SHIFT, 1, movetoworkspace, 1"
    "SUPER SHIFT, 2, movetoworkspace, 2"
    "SUPER SHIFT, 3, movetoworkspace, 3"
    "SUPER SHIFT, 4, movetoworkspace, 4"
    "SUPER SHIFT, 5, movetoworkspace, 5"
    "SUPER SHIFT, 6, movetoworkspace, 6"
    "SUPER SHIFT, 7, movetoworkspace, 7"
    "SUPER SHIFT, 8, movetoworkspace, 8"
    "SUPER SHIFT, 9, movetoworkspace, 9"
    "SUPER SHIFT, 0, movetoworkspace, 10"
    # 滚轮翻工作区（e+1 / e-1 = 相对当前，跳过空工作区）
    "SUPER, mouse_down, workspace, e+1"
    "SUPER, mouse_up, workspace, e-1"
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
