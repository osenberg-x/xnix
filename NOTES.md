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
- 未验证：真实图形会话（VM 缺 3D，见 §9）；`nix build .#iso` 未在本机构建。

