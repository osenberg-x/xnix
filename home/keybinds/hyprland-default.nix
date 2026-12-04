# Hyprland 0.57 的 Lua 配置（HM 26.11 的 Lua generator 会把它转成 hl.* 调用）。
# 旧 hyprlang 版本只保留在 git 历史里；0.57 起 .conf 不再被加载。
{ lib, ... }:
let
  # hl.bind(keys, dispatcher, opts?)；dispatcher 用 mkLuaInline 原样嵌入。
  bind = keys: dispatcher: opts: {
    _args = [ keys (lib.generators.mkLuaInline dispatcher) ] ++ lib.optional (opts != null) opts;
  };
  bind' = keys: dispatcher: bind keys dispatcher null;
in
{
  config = {
    general = {
      gaps_in = 5;
      gaps_out = 10;
      border_size = 2;
      layout = "dwindle";
    };

    decoration = {
      rounding = 10;
      blur.enabled = true;
    };

    input = {
      kb_layout = "us";
      follow_mouse = 1;
      repeat_rate = 25;
      repeat_delay = 600;
    };

    animations.enabled = true;
  };

  bind = [
    (bind' "SUPER + RETURN" ''hl.dsp.exec_cmd("foot")'')
    (bind' "SUPER + D" ''hl.dsp.exec_cmd("fuzzel")'')
    (bind' "SUPER + Q" "hl.dsp.window.close()")
    (bind' "SUPER + SHIFT + Q" "hl.dsp.exit()")
    (bind' "SUPER + CONTROL + L" ''hl.dsp.exec_cmd("xnix-lock")'')

    (bind' "SUPER + LEFT" ''hl.dsp.focus({ direction = "left" })'')
    (bind' "SUPER + RIGHT" ''hl.dsp.focus({ direction = "right" })'')
    (bind' "SUPER + U" ''hl.dsp.focus({ direction = "up" })'')
    (bind' "SUPER + I" ''hl.dsp.focus({ direction = "down" })'')

    (bind' "SUPER + mouse_down" ''hl.dsp.focus({ workspace = "e+1" })'')
    (bind' "SUPER + mouse_up" ''hl.dsp.focus({ workspace = "e-1" })'')
    (bind' "SUPER + TAB" ''hl.dsp.focus({ workspace = "e+1" })'')

    (bind "SUPER + mouse:273" "hl.dsp.window.drag()" { mouse = true; })
    (bind "SUPER + mouse:274" "hl.dsp.window.resize()" { mouse = true; })

    (bind "SUPER + CONTROL + RIGHT" "hl.dsp.window.resize({ x = 10, y = 0 })" { repeating = true; })
    (bind "SUPER + CONTROL + LEFT" "hl.dsp.window.resize({ x = -10, y = 0 })" { repeating = true; })
    (bind "SUPER + CONTROL + U" "hl.dsp.window.resize({ x = 0, y = 10 })" { repeating = true; })
    (bind "SUPER + CONTROL + I" "hl.dsp.window.resize({ x = 0, y = -10 })" { repeating = true; })
  ] ++ lib.concatMap
    (i: [
      (bind' "SUPER + ${toString (if i == 10 then 0 else i)}" "hl.dsp.focus({ workspace = ${toString i} })")
      (bind' "SUPER + SHIFT + ${toString (if i == 10 then 0 else i)}" "hl.dsp.window.move({ workspace = ${toString i} })")
    ])
    (lib.range 1 10);
}