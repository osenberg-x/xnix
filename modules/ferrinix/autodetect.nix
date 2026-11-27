{ lib, config, ... }:
{
  config = lib.mkIf config.ferrinix.enable {
    # P0 不做自动推导。P1 起由 facter crate 解析 nixos-facter 的 hw.json，
    # 结论物化成 host 文件里的显式行（可读、可改、可推翻）。
    environment.etc."ferrinix/autodetect.enabled".text = "false\n";
  };
}
