{ lib, ... }:
{
  options.xnix.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Xnix 总开关：false 时所有 xnix.* opinion 失效。";
  };

  options.xnix.desktop.live = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "live ISO 模式：会话件装到系统层，且不依赖 Home Manager（见 §12.3）。";
  };
}
