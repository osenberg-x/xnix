# 与 `nixos-impl.md` 的差异（以及为什么）

方案 v1.7 是按"真机、EFI、systemd-boot、用户 alice"写的；这台机器是
VMware 虚机、BIOS 固件、已有一个 `nixos` 账号。下面每条都是**照抄会坏**或
**照抄会丢访问**的地方，已在本仓库里改掉。

> 2026-12-04：flake 输入与 `system.stateVersion`/`home.stateVersion` 已切到 26.11 临时基线；下方 26.05 的实测记录保留为历史，不代表当前版本。首次实体机安装后应锁定 stateVersion，不再随 NixOS 升级修改。
>
> 26.11 VM 实测：`flake.lock` 已按 26.11 重新生成；26.05 VM 已 `switch` 到 26.11 并重启，`nix flake check`、`nixos-rebuild build`、`nix build .#iso` 均通过，PAM 登录与 Hyprland 0.57.2 桌面实测通过。跨版本 switch 后要重启 greetd（或重启系统），否则旧 greetd 进程会撞新 PAM 模块的 glibc。Hyprland 0.57 只支持 Lua，配置已迁移；ReGreet 0.5.0 的 `background.path` fd 泄漏已用 CSS 背景规避。详见 §19。
>
> stateVersion 从 26.05 切到 26.11 会激活 26.11 默认值/迁移；station VM 首次切换前应重建或快照。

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
- 已设 `distroName = "Xnix"`、`distroId = "xnix"`。副作用只有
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
  `hosts/profiles/default.nix` 自己，不是 flake 根——本仓库按此放置。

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
  station 上 hyprland 0.55.4、distroName=Xnix、inputMethod=fcitx5。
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
  HM 里 `xnix-lock` wrapper 跑 `swaylock -f -i <wallpaper> --scaling fill`；
  hypridle 与 `SUPER CONTROL, L` 都指向它。

### 13.8 实测状态（2026-11-30）

- `systemctl --failed` 空；`hyprland-session.target`、waybar、mako、swaybg、
  hypridle 全 active。
- 实测可用：Hyprland 0.55.4 会话、waybar（workspace/窗口标题/时钟/音量/网络/
  CPU/内存）、foot、fuzzel、mako 通知、swaybg 壁纸、swaylock 锁屏。
- 未验证：HiDPI 多屏、休眠唤醒、真机 GPU、fcitx5 实际输入（只在 fuzzel 列表里
  看到 entry；P0 没自动启动 fcitx5）。

## 14. 登录管理：greetd + ReGreet（Rust）+ cage（2026-11-30）

选型按「Rust 优先」：**greetd**（Rust 会话管理器）+ **ReGreet**（Rust/GTK4 登录界面），
跑在 **cage**（几百 KB 的 kiosk 合成器）上。没选 ly（C + TUI）和 lemurs（Rust 但自管
会话、PAM/logind 集成不如 greetd 直接）；tuigreet（纯 Rust TUI）留作 3D 失效时的退路。

登录链：`greetd` → PAM → session worker → `dbus-run-session cage -s -d -- regreet`
→ 认证成功后 greetd 在同一个 VT 起 `start-hyprland`（session 来自
`hyprland.desktop`，用 `services.displayManager.sessionPackages` 注册）。

以下四条都是本机实测踩出来的，照方案直觉写不会碰到：

### 14.1 greeter 没有 `XDG_RUNTIME_DIR`

cage 直接报 `XDG_RUNTIME_DIR is not set in the environment` 退出。给
`greetd.service` 加 `Environment=` 不行（PAM 会重写会话环境），用 tmpfiles 建
`/run/user/993` 也不行（`user@993` 停止时被删）。做法：在 `default_session.command`
里显式 export（`lib.mkForce` 覆盖 `services.displayManager.regreet` 生成的命令），`ExecStartPre`
用 `install -d -m 0700 -o greeter -g greeter /run/user/993 /var/lib/greeter` 建目录。

### 14.2 greeter 拿不到 seat

cage 里 libseat 报 `Backend 'logind' failed to open seat, skipping`，退回 builtin
后端又打不开 `/dev/tty0`（greeter 不是 root），最终 `Unable to create the wlroots
backend`。做法：`services.seatd.enable = true;`，greeter 加 `video`/`render`/`seat`
组，greetd `after/wants = [ "seatd.service" ]`。seatd 日志出现
`New client connected … uid=993`、`Opened client 1 on seat0`，cage 用
`Seat opened with backend 'seatd'`。

### 14.3 GTK4 客户端被 wlroots 断开（dmabuf）

cage 已能初始化 vmwgfx 的 DRM/EGL（`Using EGL 1.5`、`GL renderer: SVGA3D`），
ReGreet 一连接就断：cage 侧 `drmCloseBufferHandle failed: Invalid argument`、
`Failed to close buffer handle for plane 0: Invalid argument`、
`[wayland] error in client communication`；客户端 `Gdk-Message: Error 71 (协议错误)`。
和 hyprpaper（§13.6）同一家族：vmwgfx 不给显式 DRM modifier。
做法：greeter 命令里 `GSK_RENDERER=cairo GDK_DEBUG=no-gl`（GTK4 走 cairo 软件渲染、
wl_shm），`HOME=/var/lib/greeter`（`/var/empty` 不可写，shader cache/dconf 写不进去）。

### 14.4 首次登录 Session 下拉框是空的

ReGreet 0.3.0 只在缓存里有 last session 时才预选（`src/gui/model.rs` 的
`active_session_id` 初值 None，`src/cache/mod.rs` 读 `/var/lib/regreet/state.toml`）。
做法：oneshot `regreet-default-session.service`（`wantedBy`/`before` greetd）预置
`last_user = "nixos"` + `[user_to_last_sess] nixos = "Hyprland"`。
两个坑：`nixos-rebuild switch` 不会为已 active 的 greetd 补跑该单元，首次部署要
`systemctl start regreet-default-session` 再 `systemctl restart greetd`；下拉框里还有
`Hyprland (uwsm-managed)`，uwsm 没装、选了会失败，默认必须是 `Hyprland`。

### 14.5 验证记录（2026-11-30）

- 截图：`.xnix-stage/login5.png`（登录界面，Session=Hyprland）、`login6.png`
  （密码框）、`desk_login.png`（登录后的 Hyprland 桌面 + waybar）。
- 注入工具：`wtype`（`zwp_virtual_keyboard_v1`，`nix build nixpkgs#wtype`）敲键盘、
  `wlrctl`（`zwlr_virtual_pointer_v1`，`nix build nixpkgs#wlrctl`）点鼠标、
  `wayshot`（以 greeter 身份）截图。
- 端到端：输入密码后 journal 出现
  `pam_unix(greetd:session): session opened for user nixos(uid=1000)`，
  `loginctl show-session` = `Type=wayland` / `Class=user` / `TTY=tty1` / `Active=yes`，
  Hyprland 在 tty1，waybar/mako/swaybg/hypridle/cliphist 全 active，`systemctl --failed` 空。
- 排障提示：greetd 0.10.3 的 IPC socket 是 `/run/greetd-<pid>.sock`，不是
  `/run/greetd.sock`；自动化要 glob。

## 15. 登录界面不显示鼠标（2026-11-30）

- 现象：ReGreet 能操作，但界面上看不见指针（用户报告；截图里也确实没有）。
- 根因：wlroots 只按 `XCURSOR_THEME` 找光标主题。greeter 环境里只有 NixOS 带的
  `XCURSOR_PATH`，没有 `XCURSOR_THEME`/`XCURSOR_SIZE`，于是按默认名 `default`
  去找；`/run/current-system/sw/share/icons` 里只有 `Adwaita`、`hicolor`、
  `locolor`，没有 `default` → 光标图片加载失败，指针干脆不画（不是透明，是没画）。
  另：`stylix.cursor` 为 null、`home-manager.users.nixos.home.pointerCursor`
  不是 attrset，stylix 和 HM 都没给光标主题。
- 做法（`modules/xnix/login.nix`）：
  - `environment.systemPackages = [ pkgs.adwaita-icon-theme ];`
  - greeter 命令里 export `XCURSOR_THEME=Adwaita XCURSOR_SIZE=24`
    `XCURSOR_PATH=${pkgs.adwaita-icon-theme}/share/icons:/run/current-system/sw/share/icons`；
  - `WLR_NO_HARDWARE_CURSORS=1`：vmwgfx 的硬件光标层在这一栈同样不出图，强制
    软件光标把指针合成进 framebuffer（开销可忽略，且 VMware 里更可预测）。
- 验证：必须用 `wayshot -c`（带 `--cursor`，wlr-screencopy 的 with_cursor）截图；
  不带 `-c` 的截图永远看不到指针，不能拿它判断“鼠标没画出来”。另外 `wlrctl
  pointer move` 是**相对**位移，不是绝对坐标，测试时容易把指针推出屏幕外。

## 16. 改名：Ferrinix → Xnix（2026-11-30）

- 用户选定 **Xnix**（读 "X-nix"）：4 个字母、X = 任意 + nix 血统。已知同名/同义：
  `xnix` 在旧词典里是 `*nix` 的通名（Unix/Linux 统称），GitHub/Gitee 各有一个同名
  hobby kernel。对外统一写 **Xnix Linux**，搜索/发布带限定词。
- 系统标识不用 `environment.etc."os-release".text`（会与 NixOS 自己的定义打架），
  改走原生选项 `system.nixos.distroName = "Xnix"` + `distroId = "xnix"`，得到
  `NAME="Xnix"`、`ID=xnix`、`PRETTY_NAME="Xnix 26.05 (Yarara)"`。
- 机械替换（一次性，`git mv` + sed）：仓库 `~/ferrinix` → `~/xnix`；
  `modules/ferrinix` → `modules/xnix`；`iso/ferrinix-install.sh` → `iso/xnix-install.sh`；
  `ferrinix.*` 选项命名空间 → `xnix.*`；`_module.args.ferrinixProfile` → `xnixProfile`；
  `ferrinix-check` / `ferrinix-lock` / `ferrinix-install` → `xnix-*`；ISO
  `volumeID = "XNIX"`、`edition = "xnix"`；README/NOTES 全文。
- 壁纸重新生成（`assets/wallpaper.jpg`，字标 Xnix + "26.05 · Hyprland · P0"）；
  swaybg 与 ReGreet 背景都引用同一个 Nix path，rebuild 后自动跟随。注意 1280x800
  下登录卡正好盖住壁纸字标，宽屏（如 2358x1278）才看得见两侧——纯视觉，不影响功能。
- 验证：`nixos-rebuild switch` → `/nix/store/867209847hs14jn7d7xyfcrprdig917m-nixos-system-station-26.05.19800101.dirty`；
  `grep -E '^(NAME|ID|PRETTY_NAME)' /etc/os-release` 为 Xnix / xnix / Xnix 26.05 (Yarara)；
  重启后 greetd → ReGreet → 输密码 → Hyprland（fastfetch 显示 `OS: Xnix 26.05 (Yarara)`）
  → `SUPER+CTRL+L` 锁屏；`xnix-check` 在 PATH、`xnix-lock` 在 HM profile。



## 17. 命令速查壁纸（2026-11-30）

- `assets/commands.jpg`：1920x1080 渐变底，**右下角**一块约 1/4 屏的半透明面板，
  两栏：系统/重建（10 条）、桌面/Hyprland（11 条键位）；左上角只留一个小字标，
  其余留白。gruvbox 配色与 stylix 主题一致。
- 生成脚本 `assets/make-commands-wallpaper.py`（Pillow；字体用 Windows 自带的
  consola/msyh，换机器改 `FONTS`；面板位置改 `PANEL`，条目改 `COLS`，
  行距是每栏的 `step`）。
- 面板几何：0.51 x 0.55 屏 ≈ 28% 面积；1280x800 下再等比缩小，字会偏小，
  想更清楚就把 `PANEL` 和字号一起调大。
- 设为当前背景：`hosts/profiles/default.nix` 里
  `theming.wallpaper = ../../assets/commands.jpg;`；换回纯字标版就改成
  `../../assets/wallpaper.jpg` 再 switch。
- 生效范围：swaybg（桌面）和 ReGreet（登录背景）引用同一个 Nix path，一次
  `nixos-rebuild switch` 两处一起换（换完 `sudo systemctl restart greetd`
  让 ReGreet 重新读）。

## 18. 工作区不是只有 3 个（2026-11-30）

- 现象：按 SUPER+4 没反应，看起来像“最多只能建 3 个桌面”。
- 原因：Hyprland 的工作区是**动态的、没有数量上限**（hyprctl dispatch workspace 42
  也能建）。方案 §2.8 的键位只写了 1..3，所以 4 及以后没绑定，不是上限。
- 现状：home/keybinds/hyprland-default.nix 绑了 SUPER+1..9、SUPER+0（=10），
  以及 SUPER+SHIFT+1..9/0 移窗、SUPER+滚轮 相对切换（workspace, e+1 /
  workspace, e-1）。
- waybar 的 workspaces 模块只列**合成器里真实存在**的工作区（sort-by = number
  按数字排）。别再写 persistent-workspaces = { "*" = 9; }：那个选项是“按输出
  预占 N 个空格子”，开机就会先在顶栏摆出 1..9 九个，而 Hyprland 启动时只有
  1 个——看起来就像“一开机就有 9 个桌面”。
- 代价：Hyprland 默认会销毁“空 且 非当前”的工作区（workspace rule 的
  persistent 才保留），所以空着切走的那一格会消失。想把 "1" 永远钉住就加回
  persistent-workspaces = { "*" = 1; }（只钉 1 格，不会摆满）。
- 自检：刚启动时 hyprctl workspaces -j 只有 1 条记录、顶栏只有一个 "1"；
  hyprctl dispatch workspace 4 之后才多出 "4"。
- 自检：hyprctl binds | grep -c 'dispatcher: workspace' 应为 10；
  hyprctl dispatch workspace 4 后 hyprctl activeworkspace 报 workspace ID 4。
- 工作区是虚拟桌面，切过去是空的，需要自己开窗口（SUPER+Return）。
- 顶栏偶发不出现：waybar 在 Hyprland 就绪前启动会 exit-code，积累到
  start-limit-hit 就再也不起了。现在的 unit 设了
  Unit.StartLimitIntervalSec = "0" + Service.Restart = "on-failure"
  和 RestartSec = 2，会自己重试；临时救急还是可以
  systemctl --user restart waybar。
- 26.11 起 Hyprland 只支持 Lua，本节键位已按 §19 改写成 `hl.bind`；语义不变，
  `hyprctl binds` 可查到 41 条。
## 19. 26.11 切换、Lua 配置与 ReGreet fd 泄漏（2026-12-04）

- 切换：`nixos-rebuild switch --flake .#station` 成功，reboot 后 `nixos-version` =
  `26.11.19800101.dirty (Zokor)`，`systemctl --failed` 为空。
- **跨版本 switch 后旧 greetd 进程不能继续用**：旧进程仍链接 glibc 2.42，而
  `/etc/pam.d` 已指向 linux-pam 1.7.2（要求 glibc 2.43）；日志出现
  `pam_unix.so: version GLIBC_2.43 not found` / `MODULE_UNKNOWN`。重启
  `greetd` 或重启系统即可。本次已重启并验证。
- **ReGreet 0.5.0 + GTK 4.24 的 `background.path` fd 泄漏**：即使静态 jpg
  也会被当循环媒体持续重开；实测 ReGreet 的 fd 涨到 983（全指向
  `commands.jpg`），达到 1024 后建 shm cursor 失败并 SIGTRAP（与 ReGreet
  issue #170 一致）。修复：不写 `background.path`，在 `extraCss` 用
  `window, window.background { background-image: url("file://...") }` 画壁纸；
  实测空闲 130 秒后移动/点击不再崩，登录界面正常。
- **Hyprland 0.57 起 Lua 是唯一配置**：旧的 `hyprland.conf` 不再加载，会在
  `~/.config/hypr/hyprland.lua` 生成默认配置（kitty / SUPER+M 键位）。修复：
  - `hosts/profiles/default.nix` 的 `configType = "lua"`；
  - `home/keybinds/hyprland-default.nix`、`omarchy-like.nix` 重写为 HM Lua
    generator 的 `hl.*` 调用；
  - `hyprland.lua` 用 `Hyprland --verify-config` 通过；登录后
    `hyprctl getoption general:gaps_out` = 14，`hyprctl binds` 41 条，桌面无
    “autogenerated config” 警告。
- 验证登录：用 greetd IPC（`create_session` → `post_auth_message_response` →
  `start_session`）以 nixos 密码启动 `hyprland-0.57.2/bin/start-hyprland`，
  获得 seat0 用户会话；waybar 0.16.0、mako 1.11.0、swaybg 1.2.2 正常，
  截图显示 top bar + 常用命令壁纸。
- 仍未做：ISO 在 QEMU 中启动、实体机/EFI/NVIDIA/AMD；ReGreet UI 的手动输密码
  路径本次用 greetd IPC 代替（UI 已能显示密码框并接收输入）。
