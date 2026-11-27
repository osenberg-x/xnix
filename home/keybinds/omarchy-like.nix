# 只写与 default 的差异
{ lib, pkgs, ... }:
let base = import ./hyprland-default.nix { inherit lib pkgs; };
in
lib.recursiveUpdate base {
  general.gaps_out = 14;
  # togglesplit 在 0.55 里是 dwindle 的 layoutmsg，不是顶层 dispatcher
  # （--verify-config 会报 Invalid dispatcher: togglesplit）。
  bind = base.bind ++ [
    "SUPER, W, layoutmsg, togglesplit"
    "SUPER, F, fullscreen,"
    "SUPER SHIFT, RETURN, layoutmsg, togglesplit"
  ];
}
