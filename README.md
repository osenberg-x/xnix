# Ferrinix · P0（VM 版）

NixOS 26.05 + Hyprland + Stylix 的声明式配置集，按 `nixos-impl.md`（v1.7）实现，
并针对这台 VMware 虚机的真实事实做了适配（差异见 [NOTES.md](NOTES.md)）。

## 目录

```
flake.nix                  # 入口：station / off / installer 三个配置
hosts/
  station.nix              # 这台机器的事实（引导、账号、服务、国内源）
  hardware-station.nix     # nixos-generate-config 产出的硬件事实
  profiles/station.nix     # ★ 唯一意图面：换主题/换键位/加软件只改这里
modules/ferrinix/
  options.nix              # ferrinix.enable / ferrinix.desktop.live
  desktop/hyprland.nix     # 系统层 Hyprland
  theming.nix              # Stylix 编排
  autodetect.nix           # P0 占位
home/
  hyprland.nix             # 用户层（Home Manager）
  keybinds/*.nix           # 键位预设
iso/
  installer.nix            # 通用 live ISO（P2）
  ferrinix-install.sh      # 装机脚本骨架（不分区、不格式化）
assets/wallpaper.jpg
```

## 常用命令

```bash
cd ~/ferrinix

nix flake update            # 更新 flake.lock（换源或升级时）
git add -A && git commit -m "..."   # flake 在 git 仓库里只打包已跟踪文件

# 只求值，不构建（改 option 名后先跑这个）
nix eval .#nixosConfigurations.station.config.networking.hostName
nix eval .#nixosConfigurations.off.config.programs.hyprland.enable   # 期望 false

# 切换
sudo nixos-rebuild switch --flake .#station --dry-activate
sudo nixos-rebuild switch --flake .#station

# 回滚（系统 + HM 都要回）
sudo nixos-rebuild switch --flake .#station --rollback
home-manager generations

# 进桌面（无显示管理器，P0 用 start-hyprland）
start-hyprland
```

## 复刻到另一台机器

1. 装好基础 NixOS（或从 `nix build .#iso` 的 live 盘启动）。
2. `git clone <repo> ~/ferrinix`。
3. 用自己的 `nixos-generate-config` 结果替换 `hosts/hardware-station.nix`；
   非 EFI 机器保留 GRUB，EFI 机器改成 `boot.loader.systemd-boot`。
4. `sudo nixos-rebuild switch --flake ~/ferrinix#station`。
