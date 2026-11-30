# 与 `nixos-impl.md` 的差异（以及为什么）

方案 v1.7 是按"真机、EFI、systemd-boot、用户 alice"写的；这台机器是
VMware 虚机、BIOS 固件、已有一个 `nixos` 账号。下面每条都是**照抄会坏**或
**照抄会丢访问**的地方，已在本仓库里改掉。

## 1. 引导：systemd-boot → GRUB（BIOS）

- 方案 §2.3 写 `boot.loader.systemd-boot.enable = true;` 和
  `boot.loader.efi.canTouchEfiVariables = true;`，前提是 EFI。
- 本机 `ls /sys/firmware/efi` 不存在（方案 §8 第 15 条自己要求现场核）。
- 改为 `boot.loader.grub.enable = true; boot.loader.grub.device = "/dev/sda";`
  写在 `hosts/station.nix`。

## 2. `lib.nixosSystem` 的来源

- 方案 flake 里 `inherit (nixpkgs) lib;` 然后 `lib.nixosSystem`。
- 实测：`pkgs.lib` **没有** `nixosSystem`（`builtins.hasAttr "nixosSystem" p.lib` = false）。
  它只存在于 nixpkgs **flake 输出**的 `lib` 上（`flake.nix` 里
  `lib = lib.extend (final: prev: { nixosSystem = ...; })`）。
- 本仓库同样是 `inherit (nixpkgs) lib;`，但 `nixpkgs` 是 flake input，
  所以拿到的是扩展后的 lib，`lib.nixosSystem` 可用——已用 `nix eval` 验证。

## 3. 用户：alice → nixos

- 方案用 `alice`（`initialPassword = "changeme"`）。
- 本机安装时已创建 `nixos`，SSH 维护入口也用它。改名会同时丢 SSH 口令与
  现有 home 目录，收益为零。flake 里用 `userName = "nixos"` 统一替换；
  新装机器想用 alice 只改这一处 + `hosts/station.nix`。

## 4. 补上 sshd / VMware 工具 / zram（方案没有）

- 这台 VM 只能通过 SSH 维护；切换后如果 sshd 不在配置里，会直接失去入口。
  已把 `services.openssh`（密码登录、禁 root）写进 `hosts/station.nix`。
- `virtualisation.vmware.guest.enable`、`zramSwap.enable` 来自原
  `/etc/nixos/configuration.nix`，保留。

## 5. `theming.nix` 缺 `stylix.enable`

- 方案 §2.6 只写 `stylix = { image; base16Scheme; targets; };`。
- stylix 的 `enable` 默认是 false；不显式打开，整段主题配置不会生效。
  已改为 `stylix.enable = true;`（同一个 attrset 里，不重复写键）。

## 6. 发行版身份：`environment.etc."os-release"` → 原生选项

- 方案 §13 第 1 件用 `environment.etc."os-release".text = lib.mkForce ...`。
- NixOS 自己用 `environment.etc."os-release".source` 定义同名文件，硬覆盖会
  和上游定义打架。26.05 有 `system.nixos.distroName` / `system.nixos.distroId`
  （`nixos/modules/misc/version.nix:122-135`，已核），生成 os-release 时直接用。
- 已设 `distroName = "Ferrinix"`、`distroId = "ferrinix"`。副作用只有
  os-release 里的 HOME_URL/VENDOR_URL 等字段（`isNixos` 只在这几行用）。

## 7. `installation-cd-minimal.nix` 的路径

- 方案用 `"${nixpkgsPaths.nixpkgs.outPath}/nixos/modules/installer/cd-dvd/..."`。
- channel tarball 里路径是 `<store>/nixos/nixos/modules/installer/...`，
  但 `nixpkgsPaths.nixpkgs.outPath` 指向 `<store>/nixos`（flake 根），
  拼出来正好是 `<store>/nixos/nixos/modules/...`，成立。

## 8. 其它照抄提示

- `nix flake update` 之后必须 `git add flake.lock && git commit`：
  `nixexprs.tar.xz` 是移动靶，复现性只由 lock 的 narHash 保证。
- flake 在 git 仓库里只打包**已跟踪**文件；新增文件先 `git add` 再 eval。
- 本机 ISO 仍挂载在虚拟光驱上（install 脚本里的 `eject /dev/sr0` 因
  live 的 `/nix` 就在 ISO 上而失败）；BIOS 从硬盘引导，不影响使用，
  建议在 VMware 里手动断开 CD/DVD。
- 方案 §2.7 的 `wlsunset -l 30.0 -L 120.0` 是上海附近的经纬度，按需改。
- 方案 §2.2 里 `wallpaper = ../../assets/wallpaper.jpg` 的相对路径基准是
  `hosts/profiles/station.nix` 自己，不是 flake 根——本仓库按此放置。

## 9. 虚机跑 Hyprland 的现实边界（方案 §11.5 的实测版）

- 本机有 `/dev/dri/card0` + `renderD128`（vmwgfx），但 vmx 里**没有**
  `mks.enable3d`，也就是 VMware 的 3D 加速是关的。vmwgfx 这时不提供 EGL/GBM。
- 实测启动 `Hyprland` 会崩在 aquamarine 初始化：
  `CDRMRenderer(drm): Using device /dev/dri/card0` →
  `[EGL] Command eglInitialize errored out with EGL_NOT_INITIALIZED (0x12289): DRI2: failed to create screen`
  → `CDRMRenderer: fail, eglInitialize failed` → 崩溃，crash report 在
  `~/.cache/hyprland/hyprlandCrashReport*.txt`。
- 这不是配置问题：配置本身已被 `Hyprland --verify-config` 判为 `config ok`；
  缺的是 VM 的 3D。开法：虚机关机 → Settings → Display →
  勾选 “Accelerate 3D graphics”（或在 vmx 里加 `mks.enable3d = "TRUE"`）→
  开机；在控制台以 nixos 登录后跑 `start-hyprland`。
- 开 3D 后动画掉帧、blur 开销大仍是虚机现象，不能反推上游质量；
  HDR/ICC、NVIDIA、HiDPI、合盖休眠、输入法候选框位置在虚机里验不了。

## 10. Home Manager 激活停在 dconfSettings（首次 switch 会踩）

- 现象：`nixos-rebuild switch` 末尾 `home-manager-nixos.service` 失败：
  `Activating dconfSettings` →
  `error: GDBus.Error:org.freedesktop.DBus.Error.ServiceUnknown: The name is not activatable`，
  HM 半途退出，`~/.config` 一个文件都没生成。
- 根因：`hm-setup-env` 会从 `systemctl --user show-environment` 导入
  `DBUS_SESSION_BUS_ADDRESS`；激活脚本看到该变量就把 `DCONF_DBUS_RUN_SESSION`
  置空、直接连**用户总线**。如果用户总线启动得比 `programs.dconf.enable`
  生效更早（首次 switch 正是如此），它的 servicedir 里还没有
  `ca.desrt.dconf.service`，于是 “not activatable”。
- 处理：给该 unit 补 `XDG_DATA_DIRS`：
  `systemd.services.home-manager-nixos.environment.XDG_DATA_DIRS = "/run/current-system/sw/share";`
  这样开机时没有用户总线、走 `dbus-run-session` 也能找到 dconf 的 service 文件；
  有用户总线并且该总线已知道 dconf 时照常直连。
- 验证：重启后 `systemctl is-active home-manager-nixos` = `active`，
  `~/.config/hypr/`、`~/.config/foot/` 等生成，`systemctl --failed` 为空。

## 11. Hyprland 0.55.4 的键位语法（方案 §2.8 原样会报错）

`Hyprland --verify-config` 抓出 4 类错误，已全部改掉：

1. `bind=SUPER TAB, workspace, +1` 只有 3 段，被解析成 key=workspace、
   dispatcher=+1（`Invalid dispatcher: +1`）。改成 4 段
   `SUPER, TAB, workspace, +1`。
2. `togglesplit` 在 0.55 里不是顶层 dispatcher（`Invalid dispatcher: togglesplit`），
   改成 `layoutmsg, togglesplit`。
3. `bindm=SUPER, mouse2, M, movewindow` 多了一个标志位（`bind: too many args`），
   改成 `bindm = SUPER, mouse:273, movewindow` / `mouse:274`（273=BTN_RIGHT，
   274=BTN_MIDDLE）。
4. `general.borders`、`decoration.animate_windows` 两个选项不存在，分别改成
   `general.border_size`、删掉 `animate_windows`（动画总开关是 `animations.enabled`）。

修完后 `Hyprland --verify-config` 输出 `config ok`。

## 12. 本机验证记录（2026-11-27）

- `nix eval`：station / off / installer 三个配置都能求值；
  station 上 hyprland 0.55.4、distroName=Ferrinix、inputMethod=fcitx5。
- `nixos-rebuild switch --flake .#station` 成功两次；重启后
  `/run/current-system` 指向新系统，`systemctl --failed` 为空。
- `home-manager-nixos.service` = active，`~/.config/hypr/hyprland.conf` 存在。
- `Hyprland --verify-config` = `config ok`。
- 当时未验证：真实图形会话（VM 缺 3D，见 §9）——2026-11-30 开 3D 后已补验，
  见 §13；`nix build .#iso` 仍未在本机构建。

## 13. 图形会话 bring-up（2026-11-30，开 3D 之后）

3D 打开后真实会话能跑，但 WM 之外的组件逐个踩坑，全部已修。

### 13.1 会话必须由 logind 的 active session 拉起

- 直接 `systemd-run --uid=nixos --property=StandardInput=tty ...` 跑 `Hyprland`
  会崩在 `CBackend::create() failed!`；crash report 里是 libseat 的
  `Session is not active, waiting for 5s` → `DRM Backend failed`。
- 解决：同一条 systemd-run 再加 `--property=PAMName=login`，并 `sudo chvt 3`
  把 VT 切到该会话（`chvt` 必须 root，否则报 "Couldn't get a file descriptor
  referring to the console"）。日常在控制台登录后直接 `start-hyprland` 即可，
  它自己走 PAM。

### 13.2 monitor 的 scale 被自动判成 2.0

- vmwgfx 报 physical size 0x0，Hyprland 自动把 scale 判成 2.0，1280x800 只剩
  640x400 逻辑空间。已在 HM settings 里显式写
  `monitor = [ ", preferred, auto, 1" ];`（`lib.recursiveUpdate` 合进 preset）。
- `hyprctl reload` 不会重算 scale；重开会话，或
  `hyprctl keyword monitor 'Virtual-1,1280x800@60,0x0,1'`。

### 13.3 waybar：HM 26.05 既不给配置也不给服务

- `programs.waybar.settings` 默认 `[]`、`systemd.enable` 默认 false，装完只有
  一个 `style.css`，没有 config 也没有 waybar.service。
- 已在 `home/hyprland.nix` 显式给 `settings`（hyprland/workspaces、
  hyprland/window、clock、pulseaudio、network、cpu、memory、tray）并
  `systemd.enable = true`。

### 13.4 mako：HM 模块只写配置，不建服务

- HM 26.05 的 `services.mako` 只写 `~/.config/mako/config` 和 dbus 包，不生成
  systemd user unit；不自己拉就永远不启动。
- 已加 `systemd.user.services.mako`（WantedBy `hyprland-session.target`）。

### 13.5 hypridle：被 hyprlock 隐式拉起，但没配置就崩

- `programs.hyprlock.enable` 会 `services.hypridle.enable = true`
  （`nixos/modules/programs/wayland/hyprlock.nix:23`）；hypridle 0.1.7 找不到配置
  直接 `std::runtime_error: Could not find config in HOME, XDG_CONFIG_HOME,
  XDG_CONFIG_DIRS or /etc/hypr.` 崩掉。
- 已用 HM 的 `xdg.configFile."hypr/hypridle.conf"` 给一份最小配置
  （300 s 锁屏、330 s 关屏）。

### 13.6 hyprpaper 在本 VM 不可用 → swaybg

- hyprpaper 0.8.4 日志：`GBM: Using modifier-less allocation` →
  `wl_display#1: error 1: invalid arguments for wl_surface#16.attach` →
  `ASSERTION FAILED! ... Backend.cpp`。vmwgfx 不给显式 DRM modifier，
  Hyprland 0.55.4 拒绝这种 dmabuf attach。
- 已加 profile 字段 `desktop.wallpaper = "swaybg"`；`home/hyprland.nix` 在该分支
  起 `swaybg -m fill -i <wallpaper>`，并把 `services.hyprpaper.enable` 与
  `stylix.targets.hyprpaper.enable` 都 `lib.mkForce useHyprpaper`——stylix 的
  `modules/hyprland/hm.nix` 会硬设 true，不 mkForce 直接报 conflicting definition。

### 13.7 hyprlock 在本栈不可用 → swaylock

- hyprlock 0.9.5：`eglQueryDmaBufModifiersEXT failed` →
  `invalid arguments for zwlr_screencopy_frame_v1#7.copy` →
  `ASSERTION FAILED! ... hyprlock.cpp:412`；只留 `background { color }` 也崩，
  它对 screencopy 是无条件的。
- 改用 swaylock（ext-session-lock-v1）：`security.pam.services.swaylock = {};`，
  HM 里 `ferrinix-lock` wrapper 跑 `swaylock -f -i <wallpaper> --scaling fill`；
  hypridle 与 `SUPER CONTROL, L` 都指向它。

### 13.8 实测状态（2026-11-30）

- `systemctl --failed` 空；`hyprland-session.target`、waybar、mako、swaybg、
  hypridle 全 active。
- 实测可用：Hyprland 0.55.4 会话、waybar（workspace/窗口标题/时钟/音量/网络/
  CPU/内存）、foot、fuzzel、mako 通知、swaybg 壁纸、swaylock 锁屏。
- 未验证：HiDPI 多屏、休眠唤醒、真机 GPU、fcitx5 实际输入（只在 fuzzel 列表里
  看到 entry；P0 没自动启动 fcitx5）。

