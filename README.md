# Xnix · P0（VM 版）

NixOS 26.11 + Hyprland + Stylix 的声明式配置集，按 `nixos-impl.md`（v1.7）实现，
并针对这台 VMware 虚机的真实事实做了适配（差异见 [NOTES.md](NOTES.md)）。

## 关于名字

**Xnix**（读 "X-nix"）：X = 任意，nix = 血统 —— 任意形态的 *nix，都能按自己的
意图定型。对外统一写 **Xnix Linux**：`xnix` 在旧词典里同时是 `*nix` 的通名
（Unix/Linux 的统称），GitHub/Gitee 上也各有一个同名的 hobby kernel，加 "Linux"
后搜索与发布不混淆。系统标识见 `/etc/os-release`：`NAME="Xnix"`、`ID=xnix`、
`PRETTY_NAME="Xnix 26.11 (Zokor)"`（26.11 基线待实体机验证）。

## 当前状态（26.11 VM 已切换并重启；实体机待验证）

- 当前系统：NixOS 26.11 + Hyprland 0.57.2（Lua 配置）+ ReGreet 0.5.0，hostname `station`。`nix flake check`、`nixos-rebuild build`、`nix build .#iso` 均通过；VM 已 `switch` + reboot，greetd PAM 登录和桌面实测通过，`systemctl --failed` 为空。
- 26.05 是上一版实测记录（Hyprland 0.55.4）；26.05→26.11 的差异与坑见 NOTES §19。
- **图形桌面已跑通**：`start-hyprland` 进 Hyprland 0.57.2；waybar、mako、
  fuzzel、foot、swaybg 壁纸、swaylock 锁屏均实测可用，坑与结论见 NOTES §13。
- **图形登录已跑通**：tty1 上是 greetd + ReGreet（Rust）+ cage 的登录界面，
  选 `nixos` 输密码即进 Hyprland；跨版本 switch 后必须重启 greetd 或重启系统，
  否则旧 greetd 进程会撞新 PAM 模块的 glibc，见 NOTES §19。
- **登录界面的鼠标已修好**：Mesa/vmwgfx 默认不画指针（缺 `XCURSOR_THEME`），
  现在显式给 Adwaita 主题 + `WLR_NO_HARDWARE_CURSORS=1`，见 NOTES §15。
- **ReGreet 背景改用 CSS**：0.5.0 的 `background.path` 会持续泄漏图片 fd，
  约 1–2 分钟后 GTK 建 cursor shm 失败并 SIGTRAP；改用 `extraCss` 画壁纸，见 NOTES §19。
- 与方案不同的替代：hyprpaper → swaybg（vmwgfx 的 dmabuf modifier 问题）、
  hyprlock → swaylock（screencopy 在本栈崩）、Hyprland 0.57 的 hyprlang → Lua。
- 背景是**常用命令速查壁纸**（`assets/commands.jpg`）：右下角一块约 1/4 屏的
  两栏面板（系统/重建 + Hyprland 键位），其余留白；生成脚本
  `assets/make-commands-wallpaper.py`；想换回纯字标版把
  `hosts/profiles/default.nix` 里 `theming.wallpaper` 指向 `../../assets/wallpaper.jpg`。
- 维护入口：`ssh nixos@192.168.98.184`（密码 `nixos`，sudo 同密码）。


## 目录

```
flake.nix                  # 入口：station / off / installer 三个配置
hosts/
  station.nix              # 这台机器的事实（引导、账号、服务、国内源）
  hardware-station.nix     # nixos-generate-config 产出的硬件事实
  profiles/default.nix     # ★ 唯一意图面：换主题/换键位/加软件只改这里
modules/xnix/
  options.nix              # xnix.enable / xnix.desktop.live
  desktop/hyprland.nix     # 系统层 Hyprland
  login.nix                # 登录管理：greetd + ReGreet（Rust）+ cage + seatd
  theming.nix              # Stylix 编排
  autodetect.nix           # P0 占位
home/
  hyprland.nix             # 用户层（Home Manager）
  keybinds/*.nix           # 键位预设
iso/
  installer.nix            # 通用 live ISO（P2）
  xnix-install.sh          # 装机脚本骨架（不分区、不格式化）
assets/wallpaper.jpg    # 纯字标壁纸
assets/commands.jpg     # 常用命令速查壁纸（当前使用）
assets/make-commands-wallpaper.py  # 生成 commands.jpg（Pillow）
```

## 常用命令

```bash
cd ~/xnix

nix flake update            # 更新 flake.lock（换源或升级时）
git add -A && git commit -m "..."   # flake 在 git 仓库里只打包已跟踪文件

# 只求值，不构建（改 option 名后先跑这个）
nix eval .#nixosConfigurations.station.config.networking.hostName
nix eval .#nixosConfigurations.off.config.programs.hyprland.enable   # 期望 false

# 切换
sudo nixos-rebuild switch --flake .#station --dry-activate
sudo nixos-rebuild switch --flake .#station

# 登录（图形登录界面在 tty1；改完 login.nix 后）
sudo systemctl restart greetd

# 首次部署后给 ReGreet 预置默认会话（switch 不会补跑已 active 的依赖单元）
sudo systemctl start regreet-default-session && sudo systemctl restart greetd

# 回滚（系统 + HM 都要回）
sudo nixos-rebuild switch --flake .#station --rollback
home-manager generations

# 桌面（没开 3D 时的手动退路；正常走登录界面）
start-hyprland
```

## 桌面怎么用

开机后 tty1 就是图形登录界面（greetd + ReGreet）：选用户 `nixos`、Session
`Hyprland`，输密码回车即进桌面。没开 3D 时登录会退回 tty，用
`start-hyprland` 或在 tty 上登录后手动起。

| 按键 | 动作 |
| --- | --- |
| `SUPER + Return` | foot 终端 |
| `SUPER + D` | fuzzel 启动器 |
| `SUPER + Q` | 关窗口 |
| `SUPER + 1…9 / 0` | 切到 workspace 1…10（Hyprland 工作区动态，没有数量上限） |
| `SUPER + SHIFT + 1…9 / 0` | 把当前窗口移到 workspace 1…10 |
| `SUPER + 滚轮` | 上一个 / 下一个 workspace |
| `SUPER + 方向键` | 焦点移动 |
| `SUPER + 左键拖动` | 移动窗口 |
| `SUPER + 右键拖动` | 缩放窗口 |
| `SUPER + CTRL + L` | 锁屏（swaylock） |

wallpaper 由 swaybg 提供，通知走 mako，顶栏是 waybar。

## 复刻到另一台机器

1. 装好基础 NixOS（或从 `nix build .#iso` 的 live 盘启动）。
2. `git clone <repo> ~/xnix`。
3. 用自己的 `nixos-generate-config` 结果替换 `hosts/hardware-station.nix`；
   非 EFI 机器保留 GRUB，EFI 机器改成 `boot.loader.systemd-boot`。
4. 在 VMware 里勾上 “Accelerate 3D graphics”（Hyprland 要 EGL），否则只能
   跑 TTY，进不了桌面。
5. `sudo nixos-rebuild switch --flake ~/xnix#station`。
