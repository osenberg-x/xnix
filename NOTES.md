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

## 9. 虚机运行 Hyprland 的已知边界（方案 §11.5）

- 本机有 `/dev/dri/card0` + `renderD128`（vmwgfx），但 VMware 的 3D 加速
  不是真 GPU；动画掉帧、blur 开销大属于虚机现象，不能反推上游质量。
- HDR/ICC、NVIDIA、HiDPI、合盖休眠、输入法候选框位置：虚机验不了。
