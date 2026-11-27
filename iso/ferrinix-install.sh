#!/usr/bin/env bash
set -euo pipefail
# 用法：ferrinix-install --root /mnt --host station [--flake .#station]
#   * 不分区、不格式化、不加密：这些一律由你手工做完再调用本脚本
#     （"通用安装盘"最容易毁数据的就是替用户自动清盘，我不把它写进默认路径）
root=""; host="station"; flake=""
while [[ $# -gt 0 ]]; do case "$1" in
  --root) root="$2"; shift 2;; --host) host="$2"; shift 2;; --flake) flake="$2"; shift 2;;
  *) echo "unknown arg: $1" >&2; exit 2;; esac; done
[[ -n $root && -d $root ]] || { echo "必须给 --root，且已挂载好（含 /mnt/boot 若 EFI）"; exit 1; }

src=$(readlink -f "$(dirname "$0")/../../")            # live 里的仓库位置
cp -r "$src" "$root/etc/nixos/ferrinix"
[[ -e "$root/etc/nixos/ferrinix/hosts/$host.nix" ]] || { echo "没有 host: $host"; exit 1; }

# 硬件事实：让 nixos-generate-config 产出的 hardware-configuration 被 host 引入
mkdir -p "$root/etc/nixos/hosts"
cp -f /etc/nixos/hardware-configuration.nix "$root/etc/nixos/ferrinix/hosts/hardware-$host.nix" 2>/dev/null || \
  echo "提醒：没有 hardware-configuration.nix，请在 host 里手工补 boot/filesystems"

nixos-install --flake "$root/etc/nixos/ferrinix#$host" --no-root-passwd
echo "!! 下一步必须设用户密码：sudo chroot $root passwd nixos"
