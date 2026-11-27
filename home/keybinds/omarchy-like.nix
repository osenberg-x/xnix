# 只写与 default 的差异
{ lib, pkgs, ... }:
let base = import ./hyprland-default.nix { inherit lib pkgs; };
in
lib.recursiveUpdate base {
  general.gaps_out = 14;
  bind = base.bind ++ [
    "SUPER, W, togglesplit,"
    "SUPER, F, fullscreen,"
    "SUPER SHIFT, RETURN, togglesplit,"
  ];
}
