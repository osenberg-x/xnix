# 只写与 default 的差异（Lua 版）。
{ lib, pkgs, ... }:
let
  base = import ./hyprland-default.nix { inherit lib pkgs; };
  bind = keys: dispatcher: {
    _args = [ keys (lib.generators.mkLuaInline dispatcher) ];
  };
in
lib.recursiveUpdate base {
  config.general.gaps_out = 14;
  bind = base.bind ++ [
    (bind "SUPER + W" ''hl.dsp.layout("togglesplit")'')
    (bind "SUPER + F" "hl.dsp.window.fullscreen()")
    (bind "SUPER + SHIFT + RETURN" ''hl.dsp.layout("togglesplit")'')
  ];
}