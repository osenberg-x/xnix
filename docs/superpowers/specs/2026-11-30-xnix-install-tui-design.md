# Xnix 安装 TUI（`xnix` CLI）设计

- 日期：2026-11-30（第 2 版同日评审修订；第 3 版为对抗式复审后修订；第 4 版为第 3 版复审后修订；第 5 版为第 4 版复审后修订；第 6 版为第 5 版复审后修订；第 7 版为 2026-12-04 对抗式复审修复；第 8 版为 26.11 基线升级；第 9 版为 R1-86…R3-24 修复；第 10 版为 VM 构建验证；第 11 版为 26.11 切换、Hyprland 0.57 Lua 与 ReGreet 修复）
- 状态：26.11 VM 已切换并重启验证（第 11 版）；实体机/EFI/NVIDIA/AMD 与 ISO QEMU 启动仍待验证
- 版本基线：NixOS 26.11 / Home Manager 26.11 / stylix release-26.11；`system.stateVersion` 与 `home.stateVersion` 为 per-host，station 暂定 26.11，首次实体机安装后锁定，不再随 NixOS 升级修改。
- 范围：新增 `xnix/cli`（Rust），新增 `xnix/modules/xnix/machine.nix` 与 `xnix/modules/xnix/base.nix`，flake 参数化，station 迁移
- 前置讨论：m00366（提出工具）、m00372（形态确认）、m00380（产物形态）、m00388（界面）、m00396（契约与迁移）

## 1. 背景

1. 现在装机靠 `iso/xnix-install.sh`：假定用户已手动分区挂载，脚本只做复制仓库、生成 hardware 文件、调 `nixos-install`。该脚本第 12 行 `src=$(readlink -f "$(dirname "$0")/../../")` 经 `writeShellScriptBin` 安装后解析成 **`/nix/store`**（`/run/current-system/sw` 指向 store 里的 system-path，`bin/../..` 正好回到 store 根；2026-11-30 在 VM 上实测）。后面 `cp -r "$src"` 会试图把整个 store 复制进目标盘——通常以 ENOSPC 结束；即便目标足够大，副本里也没有 `hosts/<host>.nix`，脚本会在下一行退出。比“不可用”更糟，所以本方案一并修（既有缺陷，标 pre-existing）。
2. 换一台机器要手改四处：`hosts/hardware-station.nix` 整份、GRUB→systemd-boot、删 `virtualisation.vmware.guest`、`modules/xnix/login.nix` 里的 vmwgfx 绕行。第 3 版四处都有落点：hardware 文件由 CLI 生成；loader 与固件类型进 `xnix.machine`；`virtualisation.vmware.guest.enable` 只留在 station；`login.nix` 的三个 vmwgfx 变量改由该开关条件化（§14.1）。
3. NixOS 26.05 起内置、26.11 仍内置 `hardware.facter`（`nixos/modules/hardware/facter/`）：给定一份 `nixos-facter` 报告，它会推导内核模块、固件、GPU initrd 模块、hostPlatform、网卡 DHCP，**并在裸机上推导微码**——`hardware/facter/firmware.nix` 在 `facter.enable && isBaremetal` 时设 `hardware.enableRedistributableFirmware = mkDefault true`，并按 CPU 厂商设 `hardware.cpu.{amd,intel}.updateMicrocode = mkDefault config.hardware.enableRedistributableFirmware`。`nixos-generate-config` 写的是同一组 mkDefault。本方案的 `firmware` 开关就是这条链的入口（第 2 版把这条写反了，第 3 版按源码改正）。
4. 自动化到不了的部分有两类：**部署事实**（装哪块盘、EFI 还是 BIOS）和**人的意图**（主机名、GPU 驱动取舍、swap 策略、时区、键盘）。

所以工具的价值不是“更聪明的探测”，而是**把剩下 20% 做成有默认值的选择题，并让结果落到可读、可 diff 的文件里**。

## 2. 目标

- 从 live ISO 启动后，一条 `xnix` 走完：探测 → 逐项确认 → 审查 → 安装 → 重启进桌面。
- 已装系统上可重跑：重新探测硬件、与仓库现有 host 文件对比出 diff，确认后 `nixos-rebuild switch`。
- 生成的 host 文件**只含数据**，用户手改、加注释、追加 Nix 覆盖都不受限；公共系统配置由 `modules/xnix/base.nix` 统一提供，生成物里不重复。
- 新机器的 host 文件写进 `hosts/` 并 `git add` 后（安装模式的 `/mnt` 副本是普通目录，不需要 add），**无需改 flake** 即可被 `nixosConfigurations` 选中（flake 枚举该目录）。
- 所有行为由向导决定，**不通过命令行参数切换自动/手动**。
- 新装默认**不开密码 SSH**：sshd 在，但 `PasswordAuthentication` 默认关（D16），只有 host 文件显式写 `sshPasswordLogin = true` 才开。

## 3. 非目标（第一阶段明确不做）

- 远程安装（`nixos-anywhere` 式 SSH + kexec）。
- LUKS / 任何磁盘加密。
- 密码设置界面、自定义用户名（第一阶段固定 `nixos` + `initialPassword = "nixos"`，装完提示首次登录修改）。
- 注入 SSH 公钥（新装 key-only；要么装完在控制台放 key，要么把 host 里的 `sshPasswordLogin` 改成 `true` 再 rebuild）。
- swap 分区（只支持 none / zram；分区 swap 留到第二阶段，见 §15）。
- 声明式分区（disko）；分区由 CLI 直接调 `sgdisk` / `mkfs`。
- 多盘、LVM、RAID；btrfs 自动快照（snapper / grub-btrfs）。文件系统 ext4 与 btrfs 同等支持，但每台机器仍是单盘单根。
- 离线安装：第一阶段假定能访问 substituter（安装前会做连通性检查并明确提示，见 §10）。
- 替换 `nixos-install`，或自己实现 Nix 求值。
- Secure Boot：第一阶段不支持。ISO 与安装后的系统都使用未签名引导器，安装前必须先在固件里关掉 SB；§10 会探测 efivar 并在 Review 提示。
- 混合显卡（Optimus / PRIME）：第一阶段不配置 PRIME。`gpu = "auto"` 遇到同时含 nvidia/nouveau 与 i915/xe/amdgpu 的报告时解析为 `none`，Review 提示手选（C4-A、D19）。

## 4. 已定决策

| # | 决策 | 选择 | 理由 |
| --- | --- | --- | --- |
| D1 | 产物形态 | 数据型 Nix 片段 + `xnix.machine` 强类型模块（方案丙） | 生成物只有赋值、无逻辑；校验交给 Nix 模块系统；用户可读可改 |
| D2 | 界面语言 | 英文 ASCII | live 是 Linux 控制台 TTY，默认 VGA 字库无中文字形 |
| D3 | 模式 | 安装新系统 + 重探测本机 | 换硬件/迁移场景复用同一套向导 |
| D4 | 磁盘选择 | TUI 内选“已挂载 /mnt”或“擦除磁盘”，无 CLI 开关 | 用户明确要求行为不靠参数 |
| D5 | 并发模型 | `std::thread` + `mpsc`，不用 tokio | 状态机保持同步、可单测；安装日志用 poll 轮询 |
| D6 | 测试 | 纯函数 + 假执行器（`CommandRunner` trait），不开 headless 开关 | 不为测试引入绕过向导的路径 |
| D7 | station | 迁移到 `xnix.machine` | 仓库只保留一种硬件写法 |
| D8 | 写盘时机 | Review 确认后才写；临时文件 + rename | 失败不留半截文件 |
| D9 | 语言/依赖 | Rust，`ratatui` + `crossterm`，serde/serde_json，anyhow/thiserror | 需求指定 ratatui |
| D10 | host 注册 | flake 枚举 `hosts/*.nix`（排除 `hardware-*` 与 `_` 前缀）自动生成 `nixosConfigurations` | 否则 `--flake #<name>` 在破坏性步骤之后才报 attribute 缺失（R1-4） |
| D11 | 用户名 | 第一阶段固定 `nixos`，向导不再收集 | `userName` 是 flake 级常量，改成 per-host 要同时动 flake 与 HM；先砍掉字段比留一个不生效的输入好（R1-5） |
| D12 | 重探测范围 | 重生成 facter 报告与 hardware 文件，再 `nixos-rebuild switch` | 换过硬件后旧的 hardware 文件就是错的；只比 `xnix.machine` 块（R1-12/R2-6） |
| D13 | 公共配置 | 把 `hosts/station.nix` 里的系统级配置抽成 `modules/xnix/base.nix`，由 `mkXnix` 对所有 host 注入 | 生成物不 import 普通 attrset，也不重复系统配置（R1-1/R1-2） |
| D14 | 磁盘安全 | 候选排除已挂载 / 承载 `/mnt` / 启动介质；可移动盘需键入完整 `/dev/disk/by-id/...`，deny 集合键入也拒绝 | 避免把启动 U 盘或 `/mnt` 所在盘擦掉（R1-8/R1-22） |
| D15 | 设备标识 | 磁盘与 `grubDevice` 优先 `/dev/disk/by-id/...`；没有则退 `/dev/disk/by-path/...`（当前 VMware pvscsi 盘实测无 by-id，by-path 为 `pci-0000:00:10.0-scsi-0:0:0:0`），再没有才用 `/dev/sdX` 并在 Review 标红 | `sda/sdb` 会随插拔顺序变；by-id/by-path 稳定（R1-8、R1-56） |
| D16 | SSH | 新装默认 key-only：`xnix.machine.sshPasswordLogin` 默认 `false`，station 迁移显式 `true` | 避免 `nixos/nixos` 在任何新机器上成为远程入口（R1-20） |
| D17 | 重装同名 host | 生成的 host 文件与 `hardware-<name>.nix` 已存在时，Reconfigure/Use/mnt 在 Review 显示 diff；Erase 安装用 live `--show-hardware-config` 做近似 diff，格式化后再确认一次。确认后写 `<file>.bak.<UTC 时间戳>` 再覆盖；不确认则改名 | 两个都是用户会手改的文件（hardware 文件常被加内核模块），静默覆盖等于丢改动；单槽 `.bak` 第二次就被覆盖，所以带时间戳（R1-24、R1-35、R1-50、R1-81） |
| D18 | BIOS + GPT 分区 | BIOS 分支在分区 1 放 1MiB `ef02`（BIOS boot），`/boot` 为分区 2、根为分区 3；EFI 保持 ESP=1、根=2 | GRUB 在 GPT 上需要 BIOS Boot Partition 才能嵌入 core.img，nixpkgs 不代建（R1-45、C3-A） |
| D19 | 混合显卡 | 第一阶段不做 PRIME；`gpu=auto` 遇混合卡解析 `none` 并提示手选 | 单一 `gpu` 枚举表达不了双驱动组合，先保证不产生半套配置（R1-51、C4-A） |

## 5. 架构

```
xnix/cli/                    Rust crate（package: xnix-cli，binary: xnix）
├── src/main.rs              入口：root/tty/单实例检查 → 启动 App（无行为开关）
├── src/app.rs               纯状态机：Model、Screen、Event、Action、update()
├── src/ui/                  每屏 render（ratatui 无状态渲染）
├── src/detect/
│   ├── facter.rs            调 nixos-facter，解析并摘要 report
│   ├── disks.rs             lsblk --json / findmnt --json，候选过滤（纯函数）
│   └── system.rs            EFI、时区、控制台键盘、已有 host 文件、live 标记、启动介质
├── src/choice.rs            WizardChoices（纯数据）
├── src/render_nix.rs        WizardChoices → Nix 文本（小型 writer）
├── src/runner.rs            CommandRunner trait：真实实现 spawn，测试实现记录调用
├── src/install.rs           分区/挂载/生成文件/git add/nixos-install 或 nixos-rebuild
└── src/log.rs               子进程输出行 → mpsc → 有上限的日志面板
```

Nix 侧：

- `modules/xnix/machine.nix`：`xnix.machine.*` 的 option 声明与翻译。
- `modules/xnix/base.nix`：所有机器共用的系统配置（原 `hosts/station.nix` 的系统部分），**imports 里包含 `./machine.nix`**（否则生成物里的 `xnix.machine.*` 是未知选项，R1-18）。
- `flake.nix`：`mkXnix { host }` 参数化；枚举 `hosts/*.nix` 生成 `nixosConfigurations`；installer 分支通过 `specialArgs` 拿到仓库源与 CLI 包。

flake 关键形状：

```nix
hostNames = map (lib.removeSuffix ".nix") (builtins.attrNames (lib.filterAttrs
  (n: t: t == "regular"
    && lib.hasSuffix ".nix" n
    && !(lib.hasPrefix "hardware-" n)
    && !(lib.hasPrefix "_" n))          # _template.nix / 草稿不参与枚举（R3-5）
  (builtins.readDir ./hosts)));

nixosConfigurations = (lib.genAttrs hostNames (host: mkXnix { inherit host; })) // {
  off = mkXnix {
    host = "station";
    override = { desktop.compositor = "none"; desktop.loginManager = "none"; theming.enable = false; };
    withHome = false;
  };
  installer = lib.nixosSystem {
    inherit system;
    specialArgs = {
      nixpkgsPaths = { inherit nixpkgs; };
      xnixRepo = self.outPath;          # 不是 self：etc.source 要 path（R1-17）
      xnixInstaller = self.packages.${system}.xnix-installer; # R1-83：必须有绑定
    };
    modules = [ ./iso/installer.nix ];
  };
};
```

`in` 之后、attrset 之前加一条断言，避免与字面量配置重名（R3-6），即 `in assert <cond>; { nixosConfigurations = ...; }`：

```nix
assert lib.assertMsg (!(lib.elem "off" hostNames) && !(lib.elem "installer" hostNames))
  "hosts/ 里不能有 off.nix / installer.nix：会与字面量 nixosConfigurations 重名";
```

`mkXnix` 对所有 host 统一注入 `./modules/xnix/base.nix`、profile 的 `_module.args.xnixProfile`、home-manager 与 stylix；host 文件只负责机器数据与自己的 `hardware-<name>.nix`。

`off` 也走这条注入路径，所以它不再是 `flake.nix:72` 注释里的“纯净 NixOS”基线，而是“Xnix 去掉桌面”（仍带 sshd、fcitx5、pipewire、`users.nixos`）。它同时 override `desktop.loginManager = "none"`，所以不会留下 greetd/ReGreet/cage/seatd 或 Hyprland session；`login.nix` 也受 `config.xnix.enable` 守卫（R1-82）。CI 若拿它做对照，§14 的迁移要同步改注释与断言口径（R3-15）。

## 6. 数据模型

```rust
struct WizardChoices {
    mode: Mode,                 // Install | Reconfigure
    host_name: String,          // ^[a-z0-9][a-z0-9-]{0,31}$，且不是 hardware-* / off / installer（R1-71）
    disk: Option<DiskChoice>,   // 重探测模式为 None
    loader: Loader,             // SystemdBoot | Grub
    firmware_type: FirmwareType,// Efi | Bios（探测，不可手改）
    grub_device: Option<PathBuf>,// BIOS+GRUB 必填；Use/mnt/Reconfigure 也要有来源（R1-70）
    gpu: Gpu,                   // Auto | Nvidia | Amd | Intel | None
    swap: SwapStrategy,         // None | Zram
    timezone: String,
    keymap: String,
    firmware: bool,             // hardware.enableRedistributableFirmware；新装默认 true，重探测保留原值
    ssh_password_login: bool,   // D16：新装默认 false；重探测保留原值
    facter_report: Option<PathBuf>, // None -> 生成 facterReport = null；重探测保留原值
    efi_can_touch_variables: bool,  // EFI 预检结果；默认 true，efivars 只读时 false
    grub_efi_install_as_removable: bool, // EFI+GRUB 且 efivars 只读时 true
    state_version: String,      // system.stateVersion；新装当前版本，重探测保留原值
    home_state_version: String, // home.stateVersion；新装当前版本，重探测保留原值
    provenance: HashMap<ChoiceField, Provenance>, // Detected | Default | User | Existing
}
```

`ChoiceField` 与上面的字段一一对应：`enum ChoiceField { Mode, HostName, Disk, Filesystem, Loader, GrubDevice, Gpu, Swap, TimeZone, KeyMap, Firmware, SshPasswordLogin, FacterReport, EfiCanTouchVariables, GrubEfiInstallAsRemovable, StateVersion, HomeStateVersion }`（R1-57/R1-69），不要用字符串键，否则字段改名不会编译报错。

`disk` 改成 `Option`：重探测模式没有“装哪块盘”的问题，第 2 版让它在重探测时也带一个假值。`DiskChoice { device: PathBuf, filesystem: Filesystem }`（`Filesystem = Ext4 | Btrfs`）；文件系统只影响执行层（格式化/挂载），不写进 host 文件——hardware 文件里的 `fsType` 由 `nixos-generate-config` 产出（R1-31）。

重探测模式必须先读现有 `hosts/<name>.nix` 的 `xnix.machine`（用 `nix eval` 读 `config.xnix.machine`，不要用正则解析），把 `firmware`、`ssh_password_login`、`facter_report`、`grub_device`、`timezone`、`loader`、`gpu`、`swap`、`efi_*`、`state_version`、`home_state_version` 预填并把 provenance 标成 `Existing`。用户没改就原样写回；不能因为向导字段缺失而把 station 的 `sshPasswordLogin=true`、`firmware=false`、`facterReport=null` 改成默认值（R1-69）。安装模式没有现有文件，才使用 §7 的安装默认值。

Review 页用 `provenance` 标注每个值的来源，便于判断“探测错了”还是“人选错了”。

## 7. 屏幕与交互

| # | 屏幕 | 关键字段 | 预选来源 |
| --- | --- | --- | --- |
| 1 | Environment | root、nix、终端 ≥ 80×24、单实例锁 | 直接检查；`/mnt`、substituter、容量与求值冒烟在模式确定后查（§10） |
| 2 | Mode | Install / Reconfigure | 存在 `/etc/xnix/live` → Install；选定模式后按 §10 做剩余预检并跑求值冒烟（R1-41） |
| 3 | Disk | Use /mnt · Erase disk → 选盘 → 文件系统 ext4 / btrfs | `/mnt` 有根 → Use；否则 Erase，高亮最大的“未挂载、非可移动”盘 |
| 4 | System | hostname、timezone、console keymap | 安装：`xnix`；重探测：当前 `hostname` 输出并匹配 `hosts/*.nix`（R2-9），timezone/keymap 从现有 `xnix.machine` 预填（R1-69）；时区用 zoneinfo 列表、键盘用 keymap 列表就地校验（R1-47）；桌面键盘布局由 HM 键位预设固定，不随此字段变（R1-63/§15.10） |
| 5 | Hardware | loader、grubDevice（BIOS+GRUB 时显示）、gpu、swap | EFI→systemd-boot、BIOS→grub（EFI 下仍可选 grub，按 C5-A 支持，R1-58）；BIOS+GRUB 必须显示/接受 `grubDevice`（R1-70）；GPU 只展示 facter 报告的原始 driver 摘要，无报告或混合卡 → none 并提示手选（R1-51/R1-67）；swap 默认 zram |
| 6 | Review | 生成内容 + 将执行的命令 + 警告 | 含已存在 host 文件的 diff；hardware 文件在 Reconfigure/Use/mnt 显示 diff，Erase 安装只能用 live `--show-hardware-config` 做近似 diff 并标注“目标根尚未生成”（R1-81）；含将被改名的旧仓库、Secure Boot/efivars、混合卡提示 |
| 7 | Execute | 步骤条 + 实时日志 | — |
| 8 | Done | 摘要 + 下一步 | — |

键盘：`↑↓`/`Tab` 移动，`Space` 切换，`Enter` 确认/下一步，`Esc` 返回，`q` 退出（安装中需二次确认）。底部常驻快捷键提示。

hostname 规则（第 4 屏就地校验）：`^[a-z0-9][a-z0-9-]{0,31}$`；拒绝含 `/`、`..`、引号、空格的值，不合法不进入下一步（R1-23）。另外拒绝 `hardware-*`、`off`、`installer`：前二者会被 flake 的 hardware 过滤或字面量配置吞掉，第三个会触发保留名断言（R1-71）。渲染器写字符串时仍做转义；所有子进程用 argv，不拼 shell。

磁盘屏的候选规则（实现为纯函数，单独测试）：

1. 数据源 `lsblk --json -o PATH,SIZE,TYPE,RO,RM,TRAN,MODEL,SERIAL,MOUNTPOINTS`，只取 `type == "disk"`（JSON 字段名一律小写，R1-39）。
2. 排除 `ro`；**递归遍历 `children`**，只要任一子分区有挂载点（含 `[SWAP]`）或承载 `/`/`/mnt`，整盘排除。不能只看 disk 节点的 `mountpoints`：树形输出里它通常是 null（R1-76）。
3. **解析启动介质**：`findmnt -no SOURCE /iso`，再退到 `/run/initramfs/live`、`/nix/.ro-store` 的 backing device（`losetup -j` / `/proc/mounts`），取整盘加入 `deny` 集合。解析不到时，**所有可移动盘进 deny**（宁可少列，不冒险）。`copytoram` 启动时 `/iso` 可能不存在，正是这条兜底要覆盖的情况（Q1/§15）。
4. `rm == true` 的盘默认不显示；用户按 `a` 才显示，必须键入完整设备路径（如 `/dev/disk/by-id/usb-...`）才能选中。**键入路径必须先归一化**（`realpath`/udevadm/lsblk 到 `MAJ:MIN` 或 sysfs 设备），再对 ro、挂载、`/`、`/mnt`、启动介质、deny 全部重跑；deny 按盘身份而不是字符串比较（R1-75）。
5. 分区路径不要盲拼 `<dev>-partN`：`-partN` 只适用于 by-id/by-path 符号链接；`/dev/sda` 是 `/dev/sda1`，`nvme0n1` 是 `/dev/nvme0n1p1`。`partprobe` 后用 `lsblk -no PATH` 解析实际分区路径，或按内核名分支；设备串仍按 D15 三级回退（R1-77）。
6. Review 页展示型号、序列号、容量、挂载状态和“将销毁”警告。

Review 屏示意（UI 一律英文）：

```
┌ Review ──────────────────────────────────────────────┐
│  hosts/station.nix          [new]                    │
│    loader = "grub"          (detected: BIOS)         │
│    gpu    = "auto"          (detected: VMware SVGA)  │
│  hosts/hardware-station.nix [new]                    │
│  hosts/facter/station.json  [new]                    │
│  -- will run --------------------------------------- │
│  sgdisk --zap-all /dev/disk/by-id/ata-XXXX           │
│  nixos-install --flake /mnt/etc/nixos/xnix#station   │
│  ! contents of /dev/disk/by-id/ata-XXXX will be lost │
└──────────────────────────────────────────────────────┘
```

### 磁盘布局（ext4 / btrfs 同等支持）

两种文件系统走同一条分区路径，只在格式化和挂载上分叉：

| 场景 | 分区 1 | 分区 2 | 分区 3 |
| --- | --- | --- | --- |
| EFI（systemd-boot 或 grub） | 512M FAT32 ESP → `/boot` | 根（ext4 或 btrfs） | — |
| BIOS + grub | 1MiB `ef02`（BIOS boot，不挂载） | 512M ext4 → `/boot` | 根（ext4 或 btrfs） |

BIOS 的分区 1 不是可选的：GRUB 在 GPT 上要把 core.img 嵌进 BIOS Boot Partition，没有它 `grub-install` 直接报 "embedding is not possible"（R1-45、D18）；nixpkgs 的 grub 模块不会代建（VM 上 `grep -rln bios_grub $N/nixos/modules` 为空）。BIOS 下 `/boot` 仍单独放普通 ext4：不依赖 GRUB 对 zstd 压缩 btrfs 的读取支持（未核实），内核与 initrd 放最省事的位置。

btrfs 子卷固定为四个：

| 子卷 | 挂载点 | 选项 |
| --- | --- | --- |
| `@` | `/` | `compress=zstd,noatime` |
| `@home` | `/home` | 同上 |
| `@nix` | `/nix` | 同上 |
| `@log` | `/var/log` | 同上 |

创建顺序：`mkfs.btrfs` → 挂载顶层 → `btrfs subvolume create @ @home @nix @log` → 卸载 → 按 `subvol=` 逐个挂载（挂之前 `mkdir -p /mnt/home /mnt/nix /mnt/var/log`）。`nixos-generate-config --root /mnt` 会按当前挂载表生成 `/home`、`/nix`、`/var/log` 的 `fileSystems` 条目（含 `subvol=` 选项），所以 hardware 文件不需要手工改。

第一阶段不做自动快照；后续若接 snapper，会再加 `@snapshots` 子卷和 grub-btrfs。

## 8. 文件产物

`hosts/<name>.nix`（CLI 写，用户可改）：

```nix
# installed by xnix on /dev/disk/by-id/nvme-XXXX (btrfs: @, @home, @nix, @log)
{ ... }: {
  imports = [ ./hardware-<name>.nix ];

  xnix.machine = {
    hostName         = "<name>";
    timeZone         = "Asia/Shanghai";
    consoleKeyMap    = "us";
    firmwareType     = "bios";
    loader           = "grub";
    grubDevice       = "/dev/disk/by-id/ata-XXXX";
    gpu              = "auto";
    swap             = "zram";
    firmware         = true;
    sshPasswordLogin = false;      # 新装默认 key-only；重探测保留现有值（D16/R1-69）
    facterReport     = ./facter/<name>.json;  # 无报告时写 null
    stateVersion     = "26.11";    # 首次真实安装后锁定；新装当前版本
    homeStateVersion = "26.11";    # 同上
    efiCanTouchVariables = true;   # efivars 只读时写 false
    grubEfiInstallAsRemovable = false; # EFI+GRUB 且 efivars 只读时写 true
  };
}
```

- 生成物不再 import `profiles/default.nix`：profile 是普通 attrset（`hosts/profiles/default.nix:2` 自己写了“这不是 NixOS option”），由 `mkXnix` 通过 `_module.args.xnixProfile` 注入；公共系统配置由 `base.nix` 提供（D13）。
- 已存在同名 host 文件时：Review 页把它标为 `[changed]` 并显示 diff；确认后先把旧文件写成 `hosts/<name>.nix.bak.<UTC 时间戳>` 再覆盖，取消则回到第 4 屏改名（D17/R1-24/R1-50）。
- `hosts/hardware-<name>.nix` 同一规则：Reconfigure/Use/mnt 已存在则 Review 显示 diff，确认后写 `hardware-<name>.nix.bak.<UTC 时间戳>` 再覆盖；Erase 安装无法在 Review 前生成目标根的真实文件，只能用 live `--show-hardware-config` 做近似 diff，并在格式化后写盘前再确认一次（R1-81）。取消回到第 4 屏改名（D17 扩展到生成文件，R1-35/R1-50）。
- `hosts/hardware-<name>.nix`：安装模式是 `nixos-generate-config --root /mnt` 产出的 `/mnt/etc/nixos/hardware-configuration.nix` 原样拷贝；重探测模式是 `nixos-generate-config --show-hardware-config` 的输出，**只取 stdout**，写盘前用 `nix-instantiate --parse` 校验（R2-10）。
- `hosts/facter/<name>.json`：`nixos-facter -o hosts/facter/<name>.json` 的输出，原样保存；写盘前 serde_json 校验，失败/半截删除；无报告时生成物写 `facterReport = null;`（R1-80/R2-28）。
- 写盘顺序：facter → hardware → host（host 引用前两者，最后落盘）。
- 写盘方式：同目录临时文件 + `rename`；`fsync` 省略（第一阶段接受掉电丢最后一步）。重探测模式启动时先解析 `SUDO_USER`；为空就中止，不能先把文件写成 root-owned 再在 git add 处失败。落盘后把三个生成文件与 `.bak.<UTC>` 的属主改成 `$SUDO_USER`、权限 0644，否则用户改不了自己机器的文件（R1-64/R2-33）。
- `git add` 分模式（R2-7）：
  - 安装模式：`/mnt` 上的副本来自 `/etc/xnix/repo`，没有 `.git`，跳过 add（普通目录 flake，全部文件可见）。
  - 重探测模式：仓库是 git 工作树，**实际生成的文件**必须进索引（通常三个；facter 失败时是两个——目录与失败分支见 §10 步骤 4），否则不在 flake 源里、`--flake <repo>#<name>` 报 attribute 缺失。用 `sudo -u "$SUDO_USER" git -C <repo> add -- <实际存在的文件路径>` 执行（`SUDO_USER` 为空则中止并提示用 `sudo` 启动）；**不要以 root 直接 add**——`.git/index` 会变成 root 所有，之后普通用户的 git 命令全部报 `index file open failed`（R1-36/R1-48）。失败即中止，打印 `git -c safe.directory=<repo> add ...` 修复命令；若 5.5 或 step6 失败，按 §10 回滚暂存（R2-18）。

## 9. `xnix.machine` 规格

| option | 类型 | 默认 | 翻译成 |
| --- | --- | --- | --- |
| `hostName` | str | — | `networking.hostName` |
| `timeZone` | str | `"UTC"` | `time.timeZone` |
| `consoleKeyMap` | str | `"us"` | `console.keyMap`（仅控制台；桌面布局由 HM 键位预设固定，§15.10） |
| `firmwareType` | enum efi/bios | — | EFI 相关 loader 开关；断言用 |
| `loader` | enum systemd-boot/grub | — | `boot.loader.grub.enable` 或 `boot.loader.systemd-boot.enable`，外加对应开关；systemd-boot 要求 efi |
| `grubDevice` | nullOr str | null | `boot.loader.grub.device`；BIOS 必填；EFI+grub 由 machine 自动写 `"nodev"` |
| `efiCanTouchVariables` | bool | true | `boot.loader.efi.canTouchEfiVariables`；efivars 只读时 false |
| `grubEfiInstallAsRemovable` | bool | false | `boot.loader.grub.efiInstallAsRemovable`；为 true 时要求 `efiCanTouchVariables = false` |
| `gpu` | enum auto/nvidia/amd/intel/none | auto | 见下方表；auto 读 facter 报告，无报告、混合厂商或无法识别 → none |
| `swap` | enum none/zram | zram | zram → `zramSwap.enable = true`（`memoryPercent` 固定 50，不暴露）；none → `zramSwap.enable = false` 且 `swapDevices = mkForce []` |
| `firmware` | bool | true | `hardware.enableRedistributableFirmware`（同时驱动微码默认值，§1.3） |
| `sshPasswordLogin` | bool | false | `services.openssh.settings.PasswordAuthentication`（base 负责开 sshd） |
| `facterReport` | nullOr path | null | `hardware.facter.reportPath`（null 时不设置，facter 保持关闭） |
| `stateVersion` | str | `"26.11"` | `system.stateVersion`；每台 host 独立，首次真实安装后锁定 |
| `homeStateVersion` | str | `"26.11"` | `home-manager.users.<user>.home.stateVersion`；每台 host 独立，首次真实安装后锁定 |

### `gpu` 的取值与翻译（R1-25）

`auto` 从报告里读 `hardware.graphics_card[].driver_modules`（facter 报告的实际字段，nixpkgs 的 `collectDrivers` 也用它）：

```nix
let
  report = if cfg.facterReport != null then builtins.fromJSON (builtins.readFile cfg.facterReport) else null;
  driverSets = map (c: c.driver_modules or [ ]) (report.hardware.graphics_card or [ ]);
  drivers = lib.concatMap (x: x) driverSets;
  hasNvidia = lib.any (d: d == "nvidia" || d == "nouveau") drivers;
  hasAmd = lib.elem "amdgpu" drivers;
  hasIntel = lib.any (d: d == "i915" || d == "xe") drivers;
  # 出现不止一个厂商的显示驱动 = 混合显卡；第一阶段不做 PRIME，交给人手选（D19/C4-A）
  hybrid = lib.count (x: x) [ hasNvidia hasAmd hasIntel ] > 1;
  autoGpu =
    if report == null then "none"
    else if hybrid then "none"
    else if hasNvidia then "nvidia"
    else if hasAmd then "amd"
    else if hasIntel then "intel"
    else "none";
in ...
```

| 值 | 翻译 |
| --- | --- |
| `none` | 不设驱动（保留 hardware 文件里的 `hardware.graphics.enable`）；按下方规则关掉 facter 图形注入 |
| `nvidia` | `services.xserver.videoDrivers = [ "nvidia" ]`；`hardware.nvidia.modesetting.enable = true`；**显式** `hardware.nvidia.open = false`（26.05/26.11 对 >=560 的驱动默认 null，NixOS 会断言 open != null；不能写“保持默认”） |
| `amd` | `services.xserver.videoDrivers = [ "modesetting" ]`；mesa 自带 radeonsi VA-API，不加包 |
| `intel` | `services.xserver.videoDrivers = [ "modesetting" ]`；`hardware.graphics.extraPackages = [ pkgs.intel-media-driver ]`（Gen8+；更老的机器手工加 `pkgs.libva-intel-driver`） |

`nvidia` 需要 `nixpkgs.config.allowUnfree = true`（base 已设）；VM 上选 `nvidia` 会在断言里被拦（见下）。

翻译规则：

- `firmwareType == "efi"` 时设 `boot.loader.efi.canTouchEfiVariables = cfg.efiCanTouchVariables`（默认 true；efivars 只读时安装器写 false）。
- `loader == "grub"` 时**必须**设 `boot.loader.grub.enable = true`；`loader == "systemd-boot"` 时设 `boot.loader.systemd-boot.enable = true`。只写 `device`/`efiSupport` 不会打开 `cfg.enable`，结果是不装引导器（R1-59）。
- `loader == "grub"` 且 `firmwareType == "efi"` 时设 `boot.loader.grub.efiSupport = true` **且** `boot.loader.grub.device = "nodev"`——EFI 下不写 `device` 会触发 nixpkgs 的 `mirroredBoots != []` 断言（`grub.nix:865`），5.5 求值直接失败；`nodev` 是它的正式语义（`grub.nix:56`、`:906`）（R1-58/C5-A）。同一分支再设 `boot.loader.grub.efiInstallAsRemovable = cfg.grubEfiInstallAsRemovable`。
- `loader == "grub"` 且 `firmwareType == "bios"` 时 `boot.loader.grub.device = grubDevice`（必填）。
- `facterReport != null` 时 `hardware.facter.reportPath = facterReport`，其余自动推导随之生效（包括裸机微码，§1.3）。
- `services.openssh.settings.PasswordAuthentication = cfg.sshPasswordLogin`（sshd 由 base 打开，`PermitRootLogin = "no"`）。
- `gpu == "none"`（手选，或 auto 解析为 none 且报告里确有 nvidia/nouveau/amdgpu/i915/xe 之一或属于混合卡）时，设 `hardware.facter.detected.graphics.enable = false`；**同时**设 `hardware.facter.detected.graphics.amd.enable = false`：facter 的 AMD 子模块不检查父开关，会独立写 `services.xserver.videoDrivers = [ "modesetting" ]`（R1-79）。否则 facter 仍会把报告里的驱动写进 `boot.initrd.kernelModules`，与 `none` 冲突（nvidia 专有栈上可能直接让 initrd 起不来，R1-52；C6-A 让手选 none 也算数，R1-60）。**报告里只有未知驱动（如 vmwgfx）而 auto 解析为 none 时不要关父开关**——那会把 VM 的 vmwgfx 从 initrd 里踢掉，属于假阴性（R2-23），但 AMD 子模块仍按 `gpuResolved != "amd"` 关闭。混合卡在 Review 页提示“检测到多厂商 GPU，请在第 5 屏手选 gpu”（R1-51/D19）。
- `auto` 的厂商判定**只在 `machine.nix` 里做一次**；UI 只展示 `driver_modules` 的原始摘要，不自行解析厂商，避免两处实现漂移（R1-67）。

断言：

1. `loader == "systemd-boot"` 要求 `firmwareType == "efi"`（systemd-boot 只支持 EFI）。
2. `loader == "grub"` 且 `firmwareType == "bios"` 时 `grubDevice != null`。
3. `gpu == "nvidia"` 时不得同时 `virtualisation.vmware.guest.enable`（提示用 auto）。
4. `swap == "none"` 时 `zramSwap.enable` 必须为 false，且 `swapDevices` 被 `mkForce []` 清空（machine 模块是唯一写入方）。
5. `hostName` 必须匹配 `^[a-z0-9][a-z0-9-]{0,31}$`，并且不以 `hardware-` 开头、不是 `off`/`installer`（R1-71）。
6. `grubEfiInstallAsRemovable == true` 时 `efiCanTouchVariables` 必须为 false（nixpkgs 的 grub 断言；R2-31）。

## 10. 执行层

共同前置检查（第 2 屏选定模式之后、Review 之前）：

- root、TTY、终端尺寸。
- 安装模式若 `/mnt` 已有挂载（Use /mnt）：取 `findmnt -no SOURCE,FSTYPE /mnt` 的第一字段，剥掉 btrfs 子卷后缀（`/dev/sda2[/@]` → `/dev/sda2`），再用 `lsblk -no TYPE,PKNAME <dev>` 判定：`part` 时取 `PKNAME` 得到父盘、`disk` 时即自身，**最终要解析到整盘**——正常 `/mnt` 是分区挂载，早先写成“TYPE 必须为 disk”会把所有正常分区拒掉（R4-17）。父盘不得在启动介质 deny 集合里、不得承载 `/` 或正在运行的 live 系统，`df /mnt` 容量达标；把这个父盘写入 `grub_device`（BIOS+GRUB 用，R1-70）。Use /mnt 模式跳过分区/格式化与阶段标记（R1-33、R1-41、R1-46）。EFI 还必须检查 `findmnt /mnt/boot` 是 vfat 且容量足够；没有 ESP 就停在 Review 前，不能把 bootloader 写到根目录（R1-78）。
- Secure Boot：`ls /sys/firmware/efi/efivars | grep -qi SecureBoot` 或 `mokutil --sb-state`；开着就**阻断**（或要求键入确认/明确 override），并在 Review 页重复显示（R1-54/R2-30；第一阶段不做签名）。
- efivars 可写性：`test -w /sys/firmware/efi/efivars`。不可写时把 `efi_can_touch_variables = false`；若 `loader = "grub"` 同时把 `grub_efi_install_as_removable = true`；systemd-boot 则依赖 `canTouchEfiVariables = false` 的 `bootctl --no-variables` 路径。不能只提示而不改生成值（R2-31）。
- 内存与 `/nix` 空间：读 `MemAvailable` 与 `df /nix`，桌面闭包解压+构建通常要 4–6 GiB；不足时警告“live 的 /nix 是 tmpfs + overlay，占 RAM”（R2-19）。
- 工具链：`command -v sgdisk partprobe mkfs.ext4 mkfs.btrfs mkfs.fat nixos-install nixos-generate-config`（`nixos-facter` 允许缺省），缺失即停并列出缺哪个——`sgdisk`/`partprobe` 的可用性依赖 live 的 `profiles/base.nix`，上游改 profile 时这里要能失败得早（R4-24）。
- 单实例：`flock` 抢 `/run/xnix.lock`，拿不到就提示“已有 xnix 在运行”并退出（R2-12）。
- 安装模式下检查 substituter 连通性：目标就是 §12 写进 ISO 的国内镜像（`curl -sSf -m 5 <substituter>/nix-cache-info`；curl 不可用时只告警、不阻塞），不可达时在 Review 页标红并二次确认（离线安装不在第一阶段目标内，R1-43）。
- 根分区容量：Erase 模式按目标盘算（<15 GiB 拒绝，15–20 GiB 警告），Use /mnt 按 `df /mnt`，重探测按 `df /`（目标闭包通常 6–10 GiB，R1-33）。
- **求值冒烟**（R1-18、R1-41、R1-72）：模式确定后先跑固定 fixture，证明 `base.nix`/`machine.nix` 模块图可求值：`nix eval --raw --extra-experimental-features 'nix-command flakes' <repo>#checks.x86_64-linux.machine-fixture-base.drvPath`。随后用 `WizardChoices` 合成一个临时 `xnix.machine`（dummy `fileSystems."/"`）再求值一次，覆盖用户选的 loader/firmware/hostname/grubDevice/gpu；失败即停在 Review 前，不许进入分区。5.5 的 target host 求值仍保留，但它不再是第一次验证。

安装模式步骤（每步可单独失败、单独重试，**不可跳步续跑**）：

1. 分区前清理与分区：先 `swapoff` 该盘上的所有 swap 分区，再 `umount -R /mnt` 释放残留挂载（失败时按 `/proc/mounts` 里 `<target>` 前缀逐个 `umount -l`，R1-53）。然后按固件分支各用一条 sgdisk（`-n`/`-c` 同一条，消除“分区已建、名字未写”的中断窗口，R2-16）：
   - EFI：`sgdisk --zap-all -n 1:0:+512M -t 1:ef00 -c 1:XNIX-ESP -n 2:0:0 -t 2:8300 -c 2:XNIX-ROOT <device>`
   - BIOS：`sgdisk --zap-all -n 1:0:+1M -t 1:ef02 -c 1:XNIX-BOOTLOADER -n 2:0:+512M -t 2:8300 -c 2:XNIX-BOOT -n 3:0:0 -t 3:8300 -c 3:XNIX-ROOT <device>`
   随后 `partprobe <device>` + `udevadm settle --timeout=10`（R2-15）。不再提供“复用已有分区”的推断——用户选 Erase 时就已确认清盘；中断后必须从第 1 步重来。
2. 格式化并挂载：EFI 下 `/boot` 是分区 1（`mkfs.fat -F32 -n XNIX-ESP`）；BIOS 下分区 1 不格式化（`ef02` 只是给 GRUB 嵌 core.img 的 1MiB 空间），`/boot` 是分区 2（`mkfs.ext4 -L XNIX-BOOT`）；根在 EFI 是分区 2、BIOS 是分区 3，按 `DiskChoice.filesystem` 选 `mkfs.ext4 -L XNIX-ROOT` 或 `mkfs.btrfs -L XNIX-ROOT`（btrfs 再建 `@`/`@home`/`@nix`/`@log` 四个子卷并按 `subvol=` 挂载）。**挂根后先 `install -d /mnt/boot /mnt/home /mnt/nix /mnt/var/log`**，再挂 `/boot` 与子卷；新根的 `/mnt/boot` 不会自己出现（R1-73）。挂载完成后把阶段标记写到 `<target>/.xnix-install-state`（Use /mnt 模式不写，R2-17）。
3. 复制 ISO 自带仓库 `/etc/xnix/repo` → `/mnt/etc/nixos/xnix`：先 `install -d /mnt/etc/nixos`（新根没有这个父目录，R1-74）；目标已存在时**不要删**，改名为 `/mnt/etc/nixos/xnix.bak.<UTC 时间戳>`（`rm -rf` 会静默丢掉用户对旧仓库的修改，R1-49），再解引用复制 `cp -rL /etc/xnix/repo /mnt/etc/nixos/xnix`（`cp -a` 会保留指向安装器 store 的符号链接）。
4. 以仓库根为 cwd 生成 `hosts/facter/<name>.json`（先 `mkdir -p hosts/facter`；命令是 `nixos-facter -o hosts/facter/<name>.json`；失败只告警并继续，落盘前用 serde_json 校验，半截文件删除，§11）与 `hosts/hardware-<name>.nix`（`nixos-generate-config --root /mnt`，拷贝其输出并用 `nix-instantiate --parse` 校验；该命令会覆盖 `/mnt/etc/nixos/hardware-configuration.nix`，旧文件先备份或改用 `--show-hardware-config`，R2-34）；命令一律用绝对路径，R1-44、R1-48、R1-80、R2-28。
5. 写 `hosts/<name>.nix`（已存在则走 D17）；安装模式跳过 `git add`。写之前用现有 `hosts/<name>.nix` 的 `xnix.machine` 预填/保留 firmware/sshPasswordLogin/facterReport 等字段（R1-69）。
5.5 求值目标 host：`nix eval --raw --extra-experimental-features 'nix-command flakes' <repo>#nixosConfigurations.<name>.config.system.build.toplevel.drvPath`（ISO 已在 installer.nix 打开 flakes，§12；flags 保留作兜底，R1-30）；失败就停，不进入第 6 步，并按下面“失败与中断”回滚暂存。
6. `nixos-install --flake /mnt/etc/nixos/xnix#<name> --no-root-passwd`（`nixos-install` 自己会给 `--flake` 加 flakes 开关，不必额外传）。

重探测模式：跳过 1–3；仓库路径优先 `/etc/nixos/xnix`，其次从当前目录向上找含 `flake.nix` 的目录，都找不到则让用户输入。先读现有 `hosts/<name>.nix` 的 `xnix.machine`，预填所有字段并标 `Existing`（R1-69）；`grub_device` 也从这个块读，不能靠 `disk=None` 猜（R1-70）。第 4 步改为 `nixos-facter -o hosts/facter/<name>.json` + `nixos-generate-config --show-hardware-config`（stdout only + parse 校验）；facter 失败时保留旧 report 或中止，不能静默写 null（R2-27）。第 5 步写文件后按 §8 的规则 `git add`（失败即中止）；5.5 求值；第 6 步改为 `nixos-rebuild switch --flake <abs-repo-path>#<name>`（绝对路径，不能用 `.`）。

失败与中断：

- 子进程用独立进程组启动（`CommandExt::process_group(0)`），取消时 `kill(-pgid, SIGTERM)` 再 `SIGKILL`，避免 `nixos-install` 的子进程占着 `/mnt`。
- 装 panic hook 与 `Drop` 守卫恢复终端；任何退出路径都恢复 raw mode/alt screen。另注册 SIGTERM/SIGHUP/SIGINT 处理器；handler 只写 self-pipe（或 signal-hook flag），**不要只置 AtomicBool**——主循环用 `poll(timeout)` 等 self-pipe，否则阻塞在 `event::read` 时 SIGHUP 不会唤醒清理（R2-14/R1-55/R2-29）。真正的清理（恢复终端、kill 子进程组、写日志）放到主循环里做；SSH 断线走 SIGHUP。
- 停在第 7 屏，显示失败步骤、错误摘要、日志 `/var/log/xnix-install.log`（live 环境下 `var/log` 是 tmpfs，重启即失，属预期）；日志面板用**有界** `sync_channel`/环形缓冲，日志文件也按字节或行数 cap，不能只限 UI（R2-11/R2-26）。
- `r` 重试当前步：重试第 2 步起必须先 `umount -R /mnt` 并 `swapoff` 该盘剩余 swap，回到“第 1 步已完成”的状态再重跑，否则会二次 mkfs 或叠挂（R1-34）；`e` 看日志，`q` 退出保留现场。
- 重探测模式下 `git add` 之后的任何失败（5.5 求值或 step6 `nixos-rebuild`）都要 `git -C <repo> reset -- <本次 add 的路径>` 撤销暂存（保留工作区文件），避免之后 `git commit -a` 把跑不通的 host 提交进去（R2-13/R2-18）。执行前先记录这些路径是否本来已暂存；只 reset 本次新增的路径，不能把用户运行前已暂存的同名改动一起清掉（R2-32）。成功完成的 rebuild 才保留暂存。
- **恢复协议**：第 1–2 步开始后，任何中断都意味着目标盘处于未完成状态；唯一受支持的恢复是从第 1 步重来。阶段标记写在第 2 步挂载后的目标根（`<target>/.xnix-install-state`），不能写 `/tmp`——live 的 `/tmp` 是 tmpfs，重启即失。下次运行在 Review 前检查：目标已挂载则读标记；否则用 `sgdisk -p <device>` 找 `XNIX-BOOT`/`XNIX-ROOT` 分区名，命中就提示“上次安装未完成，请重新分区”。若分区表存在、但没有任何 `XNIX-` 名字（例如 sgdisk 在写名字之前被杀），不要静默当成干净盘：Review 页直接问“这块盘已有分区表，继续会清空”，由用户确认（R2-22）。

## 11. 降级

- facter 失败：安装模式标注 “hardware detection unavailable”，`gpu` 的 auto 解析为 none、写 `facterReport = null`；重探测模式不能静默降级——现有 host 有 report 时保留旧 report 或中止，避免 `nixos-rebuild` 把已工作的 initrd 驱动/固件拿掉（R2-27）。loader 与磁盘探测独立，不受影响。
- `lsblk` 失败：磁盘页只留“使用已挂载 /mnt”。
- `nixos-generate-config` 失败：明确报错并停在 Review 前，不写入 host 文件（此前复制的仓库副本保留，属正常状态）。
- substituter 不可达：可以继续，但 Review 页显示“需要本地构建”的警告并要求确认。
- 求值冒烟失败（`checks` 起不来）：停在当前屏（模式已确定、盘未改动），让用户报告日志。降级路径是“用旧版 `xnix-install` 手动装”，不在 TUI 内自动回退。

## 12. 打包

- flake：`packages.${system}.xnix-installer = rustPlatform.buildRustPackage { src = ./cli; cargoLock.lockFile = ./cli/Cargo.lock; }`；在 `let` 中写 `xnixInstaller = self.packages.${system}.xnix-installer;`，installer 分支通过 `specialArgs` 传入 `xnixRepo = self.outPath` 与 `xnixInstaller`（R1-17/R1-83）。
- **打 ISO 之前必须 `git add` 新文件**（`cli/`、`base.nix`、`machine.nix`、本 spec）：flake 源只含已跟踪/已暂存文件，未进索引的路径在 `nix build .#iso` 时会以 “path does not exist” 报错（R1-29）。
- ISO 追加：`xnix-installer`、`nixos-facter`、`dosfstools`、`e2fsprogs`、`btrfs-progs`、`curl`（预检用，R1-43）。**`parted` 与 `gptfdisk` 不必加**——live 的 `nixos/modules/profiles/base.nix:20-21` 已提供（`partprobe` 就来自 parted，`installation-cd-base.nix` 导入该 profile，R1-66）；`util-linux`（`findmnt`/`lsblk`/`flock`）由 `environment.defaultPackages` 提供；`git` 由 `installation-cd-base.nix` 的 `programs.git.enable = mkDefault true` 提供；`nixos-generate-config` 由 `system.tools.nixos-generate-config.enable` 默认安装（默认值 `config.nix.enable && !config.system.disableInstallerTools`，`tools.nix:288-291`）。加清单前先在这两处核对——R1-16 的教训。
- `iso/installer.nix` 同时设 `nix.settings.experimental-features = [ "nix-command" "flakes" ]`（live 默认没开，5.5 的 `nix eval` 靠它，R1-30/C1-A）与 `nix.settings.substituters` / `trusted-public-keys`，取值与 `modules/xnix/base.nix` 的 `nix.settings` 相同（USTC / NJU / SJTU + cache.nixos.org）——flake 的 `nixConfig` 不随 ISO 生效，而 `nixos-install` 的构建发生在 live 环境（R1-43）。
- ISO 内仓库固定放 `/etc/xnix/repo`（`environment.etc."xnix/repo".source = xnixRepo`），并写 `/etc/xnix/live` 标记文件供模式判断。该条目在 `/etc` 下是符号链接，CLI 复制时必须解引用（`cp -rL`），否则目标盘上留下的链接指向安装器的 store。注意 `self` 是 flake 源，**不含 `.git`；未跟踪文件不会进入，已跟踪文件的未提交修改会进入**；`nixosConfigurations` 枚举的也是这份源，所以本机手工造的 host 也要先 `git add` 才能被 `nix build .#iso` 看到。
- 旧 `xnix-install` 脚本保留并修正：优先用 `/etc/xnix/repo`（该路径是符号链接，脚本里的 `cp -r` 必须同时改成 `cp -rL`，否则目标盘上留下指向安装器 store 的坏链，R1-62），其次按脚本自身位置回推（仅当该路径含 `flake.nix`，即解析结果不是 `/nix/store` 时才成立）；NOTES 注明优先用 `xnix`。

## 13. 测试

1. 单元：`render_nix` 快照（insta），覆盖 loader/gpu/swap/firmwareType/sshPasswordLogin/efi 选项组合；`facterReport = null` 时不得写坏路径；hostname 非法值、`hardware-*`、`off`/`installer` 被拒（R1-23/R1-71）；重探测读取现有 `xnix.machine` 后逐字段保留（R1-69）。
2. 单元：探测器解析用 fixture（`lsblk --json`、`findmnt --json`、样例 facter report）；`gpu=auto` 的 driver_modules 判定表逐项断言（R1-25）；AMD 报告 + `gpu=none/hybrid` 不产生 modesetting（R1-79）。
3. 单元：磁盘候选过滤纯函数——挂载盘（**子分区挂载、磁盘节点 mountpoints=null**）、只读盘、承载 `/mnt` 的盘、启动介质、解析不到启动介质时的可移动盘，必须被排除/拒绝（R1-22/R1-76）；键入 by-id/by-path/sdX 别名必须归一到同一盘并重跑 deny（R1-75）；`/dev/sda`、`nvme0n1`、by-id 三种分区路径（R1-77）。
4. 状态机：给定按键序列断言 Model 迁移；`TestBackend` 对每屏做 **100×30 与 80×25 两套**快照（live 控制台默认 80×25）。
5. 执行层：`FakeRunner` 记录命令序列，断言顺序与参数（含 `nixos-facter -o hosts/facter/<name>.json`，R1-80）；失败注入验证重试与“不可跳步”的恢复提示；安装模式没有 `git` 时跳过 add，重探测模式缺 `git` 直接中止（R1-47），`git` 在但 add 失败时同样中止（R2-7）。
6. Nix 侧（R1-26）：`checks.<system>.machine-fixture-base` 用 `lib.nixosSystem` 装配 stylix + `base.nix`（它自己 import `machine.nix`）+ 合成 host，在求值期断言翻译结果；再补 EFI/systemd-boot、EFI+GRUB、**gpu=nvidia**（R1-58/R1-65/R1-68）、**off 无图形登录器**（R1-82）、**保留 hostname 负向**（R1-71）和改名也不会变红的 hosts 枚举断言（R1-61）。HEAD 里 `machine-fixture` 仍可保留为轻量 machine-only 测试，但测试 8 必须走 base fixture：

```nix
checks.${system}.machine-fixture-base =
  let
    cfg = (lib.nixosSystem {
      inherit system;
      modules = [
        stylix.nixosModules.stylix
        ./modules/xnix/base.nix
        { _module.args.xnixProfile = baseProfile; }
        { xnix.machine = { hostName = "fixture"; firmwareType = "bios"; loader = "grub"; grubDevice = "/dev/sda"; }; }
      ];
    }).config;
  in
  if cfg.networking.hostName == "fixture"
     && cfg.time.timeZone == "UTC"
     && cfg.boot.loader.grub.device == "/dev/sda"
     && cfg.services.openssh.settings.PasswordAuthentication == false
  then pkgs.emptyFile
  else throw "xnix.machine: BIOS/GRUB 翻译不符合预期";

# 改名或删除 station 也不该变红：只断言“没有任何属性名以 .nix 结尾”，不绑定具体 host 名（R1-61）
checks.${system}.hosts-enumeration =
  if lib.all (n: !(lib.hasSuffix ".nix" n)) (builtins.attrNames self.nixosConfigurations)
     && builtins.length hostNames > 0
     && builtins.length (builtins.attrNames self.nixosConfigurations) == builtins.length hostNames + 2
  then pkgs.emptyFile
  else throw "hosts 枚举不一致：属性名带 .nix、host 为空，或 nixosConfigurations 数量不是 host + off + installer";

checks.${system}.machine-fixture-efi =
  let
    cfg = (lib.nixosSystem {
      inherit system;
      modules = [
        stylix.nixosModules.stylix
        ./modules/xnix/base.nix
        { _module.args.xnixProfile = baseProfile; }
        { xnix.machine = { hostName = "fixture-efi"; firmwareType = "efi"; loader = "systemd-boot"; }; }
      ];
    }).config;
  in
  if cfg.boot.loader.systemd-boot.enable
     && cfg.boot.loader.efi.canTouchEfiVariables
     && !cfg.boot.loader.grub.enable
  then pkgs.emptyFile
  else throw "xnix.machine: EFI/系统引导翻译不符合预期";

checks.${system}.machine-fixture-efi-grub =
  let
    cfg = (lib.nixosSystem {
      inherit system;
      modules = [
        stylix.nixosModules.stylix
        ./modules/xnix/base.nix
        { _module.args.xnixProfile = baseProfile; }
        { xnix.machine = { hostName = "fixture-efi-grub"; firmwareType = "efi"; loader = "grub"; }; }
      ];
    }).config;
  in
  if cfg.boot.loader.grub.enable
     && cfg.boot.loader.grub.efiSupport
     && cfg.boot.loader.grub.device == "nodev"
  then pkgs.emptyFile
  else throw "xnix.machine: EFI+GRUB 没写 nodev，会触发 mirroredBoots 断言（R1-58）";
```

7. VM 手测：给 VM 加一块 8G 空盘，ext4 和 btrfs 各走一次完整擦盘安装（含 BIOS 三分区与 `/dev/sda` 回退路径的分区路径解析）；重探测模式验证 `xnix.machine` 块逐字段不变、hostname 默认命中当前 host、`sshPasswordLogin/firmware/facterReport/grubDevice` 保留。
8. 预检回归：故意把 `machine.nix` 从一个临时分支的 base imports 里删掉，确认 `nix eval …#checks…machine-fixture-base` 在分区前就失败，而轻量 `machine-fixture` 仍通过（说明两者覆盖不同层面）。
9. EFI Use /mnt：只挂根、不挂 ESP 时必须在 Review 前拒绝；挂了 ESP 时生成文件里 `fileSystems."/boot"` 存在且装完能启动（R1-78）。
10. off 基线：`nixosConfigurations.off` 求值通过，`services.greetd.enable = false`、`programs.hyprland.enable = false`、`services.displayManager.sessionPackages = []`（R1-82）。
11. Reconfigure：在 station 上跑一次，Review 只出现预期的 hardware/facter 变化；`xnix.machine` 的 `sshPasswordLogin/firmware/facterReport/grubDevice/timezone/loader/gpu/swap` 都不应变（R1-69/R1-70）。

## 14. station 迁移（D7）

1. 新建 `modules/xnix/base.nix`：把 `hosts/station.nix` 的系统级内容整体搬过去——模块 imports（`options`/`machine`/`desktop/hyprland`/`theming`/`login`/`autodetect`）、NetworkManager、openssh（只写 `enable = true` 与 `PermitRootLogin = "no"`；`PasswordAuthentication` 由 `machine.nix` 单独写，base 不碰，避免同一个 bool 两个来源冲突，R1-40）、pipewire/rtkit、fcitx5、dconf 与 XDG_DATA_DIRS 补丁、字体、`nix.settings`/gc/allowUnfree、distroName/Id、`stateVersion`、`users.users.nixos`、`environment.systemPackages`（含 `xnix-check` 与 `nixos-facter`）。`i18n.defaultLocale` 固定在 base（`zh_CN.UTF-8`）。
2. 同一次改动里给 `modules/xnix/login.nix` 的三个 vmwgfx 变量加开关：`GSK_RENDERER=cairo`、`GDK_DEBUG=no-gl`、`WLR_NO_HARDWARE_CURSORS=1` 只在 `config.virtualisation.vmware.guest.enable` 时拼进 greeter 命令；实体机走默认 GL 渲染（R1-21）。
3. `hosts/station.nix` 缩减为：

```nix
{ ... }: {
  imports = [ ./hardware-station.nix ];

  xnix.machine = {
    hostName         = "station";
    timeZone         = "Asia/Shanghai";
    consoleKeyMap    = "us";
    firmwareType     = "bios";
    loader           = "grub";
    grubDevice       = "/dev/disk/by-path/pci-0000:00:10.0-scsi-0:0:0:0";  # VM 实测无 by-id；实机优先 by-id，R1-56/D15
    gpu              = "auto";
    swap             = "zram";
    firmware         = false;            # 迁移前 enableRedistributableFirmware 为 false，保持闭包不变
    sshPasswordLogin = true;             # 保留现有 SSH 维护入口（D16）
    facterReport     = null;             # VM 不用 facter
    stateVersion     = "26.11";           # 首次真实安装后锁定
    homeStateVersion = "26.11";           # 同上
  };

  virtualisation.vmware.guest.enable = true;
}
```

4. `hosts/profiles/default.nix`（由原 `station.nix` 改名，避免“删 station 就删掉全局 profile”的耦合）删除 `hostname`/`timezone`/`locale` 三个字段（机器事实归 `xnix.machine`；locale 归 base），保留 `desktop`/`theming`/`apps`。
5. 改名或删除 station 时，除 host 文件外还要同步 `flake.nix` 的 `off`（字面绑定 `host = "station"`）、`packages.default`、`flake.nix` 的 `baseProfile`、`iso/installer.nix` 的 profile import，以及 README/NOTES；新增 host 则不需要动 flake（R3-9/R3-19）。profile 已改名为 `hosts/profiles/default.nix`，不再随 station 名字走。
6. 迁移后必须 `nixos-rebuild switch` 验证：引导器仍是 GRUB、`grubDevice` 指向 VM 的 by-path 设备（VM 无 by-id，R1-56）、zram 生效、hostname/时区不变、SSH 仍可密码登录、桌面与 waybar 正常、重启后 GRUB 菜单里有新 generation（R1-59 的直接验收）。
7. station 重探测会重新生成 `hardware-station.nix`（R3-12）：跑之前先 commit，跑完 `git diff` 只接受预期变化；VM 的 fileSystems UUID 若因重装变化，属于真变化不是漂移。重探测必须保留现有 `xnix.machine` 的 `sshPasswordLogin=true`、`firmware=false`、`facterReport=null`、`grubDevice` 与 timezone/loader/gpu/swap，不能按新装默认值重写（R1-69/R1-70）。

## 15. 开放问题

1. btrfs 快照：第二阶段是否接入 snapper + grub-btrfs（需要 `@snapshots` 子卷与额外模块）。
2. swap 分区：第二阶段做成真正的第三分区，并暴露 `swapSizeMiB`（第一阶段只支持 none/zram）。
3. 自定义用户名：需要把 flake 的 `userName` 改成 per-host 参数，并同步 home-manager 的 `users.<name>`；届时再放开第 4 屏字段。
4. 重探测时 facter 报告的稳定性：需要在 VM 上连跑两次 `nixos-facter` 做 diff，确认哪些字段易变（验收 3 只约束 `xnix.machine` 块，正是为此）。
5. 实机引导验证：VM 只能验证 BIOS+GRUB 路径；EFI/systemd-boot 需要在真实硬件上走一次。
6. 启动介质识别：`copytoram` 启动时 `/iso` 不存在，第一阶段用“解析不到就禁止所有可移动盘”兜底；第二阶段可以读 `/proc/cmdline` 的 `root=`/`iso=` 参数或 `losetup -j` 精确定位。
7. locale 数据化：base 固定 `zh_CN.UTF-8`；第二阶段把它移进 `xnix.machine`（带默认值），换语言不用改 base（R3-11）。
8. `nixos-facter` 只装到需要的 host：现在进所有闭包（含 `off`）；可改成由机器选项控制的包（R3-11）。
9. greeter GL 回退：login.nix 现在只在 VMware 下关 GL；实体机若 ReGreet 黑屏，临时把 `GSK_RENDERER`/`GDK_DEBUG` 改回 force，长期应做成 `desktop.greeter.softwareRendering` 选项（R3-13）。
10. 桌面键盘布局：`consoleKeyMap` 只写 `console.keyMap`，Hyprland 的 `kb_layout` 固定在 `home/keybinds/hyprland-default.nix:21`（`us`）。第二阶段把布局作为 HM 选项或 `xnixProfile` 字段传入，否则第 4 屏只能叫 “console keymap”（R1-63）。

## 16. 实施顺序（建议）

分四次提交，每次都保持仓库可构建：

0. **合树**：本地 `f9a1137` 与 VM `370e054`（领先 7 个提交）先合到同一棵树（VM 上 `git bundle create` 拷回，或反向推送），后续所有改动都基于合并后的树。已知冲突点：两边都改了 `home/hyprland.nix`——本地提交改 `hyprland/workspaces` 块（12 行），VM 的 `e62f3cc` 在同一文件给 waybar 加“Hyprland 未就绪自动重试”（8 行）。合并时两块都要保留；合并后按顺序验证：启动只有 1 个工作区 → `hyprctl dispatch workspace 4` 出现 4 → 开一个窗口后 4 仍在 → 重启 waybar 不撞 start-limit-hit（R3-7）。
1. **Nix 侧**：`base.nix` + `machine.nix` + flake 枚举/`mkXnix { host }`/`checks` fixture + station 迁移 + login.nix 开关 + 旧脚本修正。收尾命令：`git add` 新文件、`nix flake check`、`nixos-rebuild build`（不依赖 Rust）。
2. **CLI 核心**：探测层 + 状态机 + 各屏渲染 + Review（先不真执行，执行层用 `FakeRunner` 打印命令）。
3. **执行与打包**：真实分区/安装、磁盘过滤、恢复协议、错误重试、ISO 打包（含仓库与标记）、VM 上加盘实测、文档。收尾命令：`git add` 全部新文件 → `nix build .#iso`（R1-29）。

这样第 1 步就解锁手写 host 的能力，第 2 步可以先在已装系统里跑（只读探测 + diff，不写入），风险最低。

## 17. 验收标准

1. live ISO 启动 `xnix`，在联网环境下擦除一块空盘（ext4），装完重启进入 Hyprland；waybar 只有 1 个工作区；SSH 密码登录被拒（`sshPasswordLogin = false` 时）、音频、中文输入法可用；hostname 与 timezone 与向导一致；无 swap 分区且 zram 生效。
2. 同样流程选 btrfs：`findmnt -no OPTIONS /` 含 `subvol=@`（不同内核可能显示 `/@`，按 `subvol=@` 或 `subvol=/@` 匹配，Q3），`btrfs subvolume list /` 有 `@`/`@home`/`@nix`/`@log`，重启后 `/nix`、`/home`、`/var/log` 仍是独立子卷。
3. 已装系统重跑：默认 hostname 命中当前 host、不新建文件；若所有选择不变，`hosts/<name>.nix` 的 `xnix.machine` 块逐字段相同；hardware/facter 文件的差异单独展示，不计为漂移。
4. `cargo test`、`nix flake check` 通过（含 machine、base、EFI/systemd-boot、EFI+GRUB、nvidia、hostname-reserved、off-baseline 与 `hosts/` 枚举断言）。
5. station 迁移后行为与迁移前一致：GRUB 仍指向同一块盘（VM 上是 by-path 设备，R1-56）、zram 生效、`enableRedistributableFirmware` 仍为 false、SSH 密码登录仍可用、桌面与 waybar 正常。闭包允许增加 `nixos-facter`（R3-8）。
6. 探测失败（无 facter）时仍能装完：`gpu` 解析为 none，`facterReport = null`；求值冒烟通过。
7. 磁盘屏负向测试：启动介质不出现在候选里，用完整 `/dev/disk/by-id/...` 键入也无法选中；其它可移动盘必须键入完整路径才能继续；deny 集合的盘在 Review 里显示拒绝原因（R1-22）。
8. `nix build .#packages.x86_64-linux.iso` 通过（R1-17、R1-29）。
9. 已存在 host 或 hardware 文件时重装同名机器：Reconfigure/Use/mnt 的 Review 显示 diff；Erase 安装至少显示 live 近似 diff 并在格式化后二次确认；取消可改 name，确认后生成 `.bak.<UTC 时间戳>` 且原注释可找回（D17、R1-35、R1-50、R1-81）。
10. 新装机器默认 sshd 在监听但密码登录被拒（`ssh -o PreferredAuthentications=password nixos@<host>` 返回 `Permission denied`），root 登录同样被拒（R3-10）。
11. BIOS + ext4 擦盘装机：`fdisk -l` 能看到分区 1（1MiB、type BIOS boot）、分区 2（`/boot`）、分区 3（根）；装完重启进 GRUB 菜单并启动成功（R1-45）。
12. Use /mnt + btrfs 重装（根已挂好）：预检认出块设备、不执行分区/格式化，生成的 hardware 文件里 `/` 保留 `subvol=`（R1-46）。
13. 混合显卡机器选 auto：第 5 屏显示“multi-vendor GPU”，生成文件里 `gpu = "none"`，Review 提示手选（R1-51/C4-A）。
14. EFI 机器选 GRUB 装机（C5-A）：求值不报 `mirroredBoots` 断言，装完能进系统，生成配置里 `boot.loader.grub.device = "nodev"`（R1-58）。
15. 在普通分区挂载（`lsblk -no TYPE` 为 `part`）的 `/mnt` 上选 Use /mnt：预检通过、不执行分区/格式化（R4-17）。
16. 改名 host（如 `station` → `vm`）：`nix flake check` 仍通过，`nixosConfigurations` 里没有以 `.nix` 结尾的属性（R1-61）。
17. NVIDIA 机器（或 fixture）：`gpu=auto` 解析 nvidia / 手选 `gpu="nvidia"` 时 `nix eval` 通过，生成配置里 `hardware.nvidia.open` 已显式设置（R1-68）。
18. hostname 负向：`hardware-foo`、`off`、`installer` 在 Review 前被拒；`nix flake check` 的 `hostname-reserved` 也通过（R1-71）。
19. Use /mnt 重装（EFI）：ESP 未挂 `/mnt/boot` 时 Review 前拒绝；挂了 ESP 时装完能启动，hardware 文件有 `/boot`（R1-78）。
20. 磁盘安全：子分区挂载的盘不出现在候选；键入 by-id/by-path/sdX 任一别名都不能绕过 deny；`/dev/sda`/nvme 的分区路径正确（R1-75/R1-76/R1-77）。
21. Reconfigure：station 的 `sshPasswordLogin/firmware/facterReport/grubDevice/timezone/loader/gpu/swap` 逐字段保留，只有 hardware/facter 报告按预期变化（R1-69/R1-70）。
22. off 基线：`nix flake check` 的 `off-baseline` 通过，`off` 不带 greetd/ReGreet/Hyprland session（R1-82）。
23. 26.11 登录链路：greetd → ReGreet 0.5.0 → Hyprland 0.57.2；首次登录下拉框有会话，自定义 `default_session.command` 不破坏登录（R3-24）。
24. 26.11 桌面：waybar、mako、foot、fuzzel、hyprpaper/swaybg 正常；HM 26.11 的 `services.mako` 设置没有回归（R3-24）。
25. 26.11 stateVersion：station 的 `system.stateVersion` 和 `home.stateVersion` 为 26.11；新增 host 可通过 `xnix.machine.stateVersion`/`homeStateVersion` 独立设置（R1-87）。
26. flake.lock：`nix flake metadata` 显示 nixpkgs/HM/stylix 均为 26.11；`nix flake check` 在 Nix 2.34.9 的 26.05 VM 上通过（R1-86，§32）。

## 18. 评审处理记录（第 2 版）

| 发现 | 处理 | 落点 |
| --- | --- | --- |
| R1-1 生成物把 profile 当模块 | 生成物不再 import profile，改由 `mkXnix` 注入 `_module.args` | §8、§5 |
| R1-2 模块集/系统配置缺失 | 新增 `base.nix`，由 `mkXnix` 对所有 host 注入 | §5、§14 |
| R1-3 facter 报告无消费者 | 新增 `facterReport` 选项 → `hardware.facter.reportPath` | §9、§8 |
| R1-4 新 host 不进 `nixosConfigurations` | flake 枚举 `hosts/*.nix`；`off` 显式绑定 station | §5、D10 |
| R1-5 用户名无消费者 | 第一阶段固定 `nixos`，相关字段删除 | §3、D11、§6 |
| R1-6 时区/键盘无消费者 | 新增 `timeZone`、`consoleKeyMap` | §9、§7 |
| R1-7 swap=partition 不可构建 | 第一阶段移除该选项 | §3、§9 |
| R1-8 磁盘误选无护栏 | 候选过滤 + 可移动盘强制键入确认 + by-id | §7、D14、D15 |
| R1-9 `/etc/xnix/repo` 无来源 | installer 通过 `specialArgs` 拿 `self.outPath`，`environment.etc` 落地 | §12、§5 |
| R1-10 `git add` 在无 `.git` 副本上失败 | 先探测仓库；只 add 三条路径；不以 root 污染 | §8 |
| R1-11 hostName 双源 | profile 删除 hostname，唯一来源是 `xnix.machine` | §14 |
| R1-12 hardware 生成命令矛盾 | 安装用 `--root`，重探测用 `--show-hardware-config` | §10、D12 |
| R1-13 EFI 开关与 BIOS 断言 | 新增 `firmwareType` + `canTouchEfiVariables`，断言基于该字段 | §9 |
| R1-14 flake 输出未参数化 | `off` 显式绑定 station；`packages.default` 现状已指向 station（`flake.nix:88`），§12 注明 | §5、§12 |
| R1-15 微码断言不准 | 第 3 版按源码重写 §1.3（第 2 版的“修正”本身写反了） | §1.3 |
| R1-16 ISO 依赖冗余 | 去掉 git 与 nixos-install-tools，保留真实缺口 | §12 |
| R2-1 擦盘不可逆/无恢复 | 去掉“复用”推断，写死恢复协议与 run marker | §10 |
| R2-2 子进程树/终端未恢复 | 进程组 kill + panic hook + Drop 守卫 | §10 |
| R2-3 离线无预检 | 第 1 屏做 substituter 连通性检查并二次确认 | §10、§11 |
| R2-4 无空间预检 | 15/20 GiB 阈值 | §10 |
| R2-5 重探测用相对路径 | 改为绝对仓库路径 | §10 |
| R2-6 “diff 为空”不成立 | 验收只约束 `xnix.machine` 块 | §17、D12 |
| R2-13 三文件无跨文件事务（自查补充；原编号 R2-7 与 §20 的 R2-7 冲突，第 4 版改为 R2-13） | 写盘顺序 facter→hardware→host | §8 |
| R3-1 两棵树分叉 | 实施顺序第 0 步先合树 | §16 |
| R3-2 host 文件是机器身份 | 文档写明删/改名需同步 flake | §14、§16 |
| R3-3 旧脚本 `src` 解析到 `/nix/store` | 改为优先 `/etc/xnix/repo` | §12、§1.1 |
| R3-4 快照未覆盖 80×25 | 两套尺寸快照 | §13 |

## 19. 修复自查（第 2 版 R4）

| # | 问题 | 处理 |
| --- | --- | --- |
| R4-1 | `hostNames` 直接取 `attrNames`，得到的是 `"station.nix"` | 加 `lib.removeSuffix ".nix"`；VM 上实测输出 `["station"]` |
| R4-2 | 恢复标记写在 `/tmp`，重启即失 | 改写到目标根 `.xnix-install-state`，并按 GPT 分区名兜底 |
| R4-3 | `/etc` 下 `xnix/repo` 是符号链接，`cp -r` 复制后留下坏链 | 明确要求 `cp -rL` |
| R4-4 | “`self` 不含未提交文件”表述不准确 | 改为“不含 `.git`；未跟踪文件不进入，已跟踪文件的未提交修改会进入” |

## 20. 第 3 版评审处理（R1-17…R3-8）

| 发现 | 处理 | 落点 |
| --- | --- | --- |
| R1-17 `xnixRepo = self` 类型错 | 改 `self.outPath`；验收加 `nix build .#iso` | §5、§12、§17.8 |
| R1-18 `machine.nix` 从未进模块图 | base.nix imports 增加 `./machine.nix`；加求值冒烟与 fixture | §5、§10、§13.6、§14.1 |
| R1-19 facter 微码说明写反 | 按源码重写 §1.3，并改 §18 R1-15 行 | §1.3、§18 |
| R1-20 新装全局 `nixos/nixos` SSH | 新增 `sshPasswordLogin`，默认 false；station 显式 true（D16） | §9、§14.3、D16、§17.1 |
| R1-21 vmwgfx 绕行对所有机器生效 | 三个变量按 `virtualisation.vmware.guest.enable` 条件化 | §1.2、§14.2 |
| R1-22 可移动盘“确认”与验收“拒绝”矛盾 | 新增 deny 集合（启动介质/挂载盘），验收 7 改写 | §7 规则 3–4、§17.7 |
| R1-23 hostname 未校验即拼路径 | 白名单正则 + 渲染转义 + argv 调用 | §6、§7、§9 断言 5 |
| R1-24 覆盖已存在 host 文件无确认 | diff + 确认 + `.bak`（D17） | §8、D17、§17.9 |
| R1-25 `gpu=auto` 无映射 | 补 driver_modules 判定表与逐值翻译 | §9 |
| R1-26 “临时目录 + nix eval”不可行 | 改为 checks 求值期断言 + fixture | §13.6、§10 |
| R1-27 `src` 实际解析到 `/nix/store` | 改正 §1.1 描述与后果 | §1.1、§18 R3-3 行 |
| R1-28 台账 R1-14 虚报 | 改写该行，与 `flake.nix:88` 对齐 | §18 |
| R1-29 ISO 源不含未跟踪新文件 | §12/§16 加 `git add` 前置步骤 | §12、§16 |
| R2-7 git add 语义两模式混写 | 分模式写；重探测失败即中止 | §8、§10 |
| R2-8 恢复检测依赖不存在的分区名 | `sgdisk -c` 写 `XNIX-BOOT`/`XNIX-ROOT` 并按名字检测 | §10 步骤 1、恢复协议 |
| R2-9 重探测 hostname 默认常量 | 默认当前 `hostname` 并匹配 host 文件 | §7 第 4 屏、§10 |
| R2-10 `--show-hardware-config` 混入 stderr | stdout only + `nix-instantiate --parse` 校验 | §8、§10 |
| R2-11 日志 mpsc 无界 | 环形缓冲上限 5000 行 | §10 |
| R2-12 无单实例锁 | `/run/xnix.lock` flock | §10 |
| R3-5 枚举会收进草稿 host | `_` 前缀排除 + 文档 | §5、D10 |
| R3-6 保留名冲突 | `off`/`installer` 断言 | §5 |
| R3-7 合树只有一句话 | 写明冲突文件与合并后四步验证 | §16 第 0 步 |
| R3-8 base 增加 nixos-facter 改变闭包 | 验收 5 注明闭包允许该增加 | §17.5 |
| Q1 copytoram 下启动介质识别 | 解析不到即禁止所有可移动盘；列第二阶段改进 | §7 规则 3、§15.6 |

## 21. 修复自查（第 3 版 R4）

改写第 3 版时又发现四处自己引入的问题，均已改掉：

| # | 问题 | 处理 |
| --- | --- | --- |
| R4-5 | 写 `cp -a --dereference`：`-a` 隐含 `-d`，与 `--dereference` 语义相反，读起来自相矛盾 | 统一成 `cp -rL`，并补“目标已存在先删” |
| R4-6 | 求值冒烟用 `nix eval` 但没带 flakes 实验开关，live 环境未必全局开启 | 命令里显式 `--extra-experimental-features 'nix-command flakes'` |
| R4-7 | 把 `PasswordAuthentication` 默认改成 false 会切断 station 现有 SSH 维护入口 | station 迁移显式 `sshPasswordLogin = true`（否则验收 5 过不了） |
| R4-8 | 枚举过滤加了 `_` 前缀，但没在文档里说哪些文件因此不参与构建 | D10/§5 写明 `_template.nix` 等草稿不进入 `nixosConfigurations` |

已核对的 Nix 选项名与包（nixpkgs 26.05，26.11 复核）：`console.keyMap`、`boot.loader.efi.canTouchEfiVariables`、`boot.loader.grub.efiSupport`、`hardware.facter.reportPath`、`hardware.enableRedistributableFirmware`、`hardware.nvidia.modesetting.enable`、`services.openssh.settings.PasswordAuthentication` 均存在；`nixos-generate-config` 支持 `--root` 与 `--show-hardware-config`；`intel-media-driver`（26.1.6）与 `emptyFile` 在包集中；facter 报告样例的 `graphics_card[].driver_modules` 字段已核对。

## 22. 第 4 版评审处理（R1-30…R3-11）

| 发现 | 处理 | 落点 |
| --- | --- | --- |
| R1-30 5.5 缺 flakes 开关 | ISO 打开 flakes（C1-A），5.5 命令补 flags 作兜底 | §10、§12 |
| R1-31 数据模型缺 filesystem | `DiskChoice` 加 `filesystem`，只影响执行层 | §6、§10 |
| R1-32 分区前未清 swap/挂载 | 步骤 1 先 swapoff + umount -R | §10 |
| R1-33 Use /mnt 无校验 | 预检查块设备/启动介质/容量，跳过标记 | §7、§10 |
| R1-34 重试无回退 | 定义重试 = 先 umount/swapoff 再重跑 | §10 |
| R1-35 hardware 文件被静默覆盖 | D17 扩展到 hardware 文件 | §8、D17、§17.9 |
| R1-36 root 跑 git add 污染索引 | 改 `sudo -u "$SUDO_USER" git add` | §8 |
| R1-37 台账 R2-7 重号 | 自查条改为 R2-13 | §18 |
| R1-38 “无需改 flake”缺 add | 补“并 git add 后” | §2 |
| R1-39 lsblk 列重复/大小写 | 修命令与 JSON 字段名 | §7 |
| R1-40 PasswordAuthentication 双写 | 明确 base 不写该键 | §14.1 |
| R1-41 冒烟在模式之前 | 挪到模式确定之后 | §7、§10 |
| R1-42 “必然 ENOSPC”过度 | 改为“通常 ENOSPC；即便成功也缺 host” | §1.1 |
| R1-43 ISO 无国内 substituter | installer 里设 nix.settings，预检查它 | §12、§10 |
| R1-44 生成文件相对路径 | 以仓库根为 cwd / 绝对路径 | §10 |
| R2-13 eval 失败后暂存未撤 | `git reset --` 已 add 的路径 | §10 |
| R2-14 只处理 panic | 加 SIGTERM/SIGHUP/SIGINT | §10 |
| R2-15 分区后设备节点未就绪 | partprobe + udevadm settle | §10 |
| R2-16 分区名有中断窗口 | `-n`/`-c` 合并为一条 sgdisk | §10 |
| R2-17 Use /mnt 被写标记 | 该模式跳过标记 | §10 |
| R3-9 off/default 硬绑 station | §14 写明改名需同步的三处 | §14 |
| R3-10 sshd 默认对所有 host 开 | 验收 10 覆盖 | §17 |
| R3-11 locale/闭包 | 列开放问题 7/8 | §15 |

## 23. 修复自查（第 4 版 R4）

| # | 问题 | 处理 |
| --- | --- | --- |
| R4-9 | 5.5 与预检都带 flags，同时 ISO 又开了 flakes——三处来源 | 保留 flags 作兜底；文档注明“ISO 已开，flags 冗余但无害”（§10、§12） |
| R4-10 | §14.1 改成“base 不写 PasswordAuthentication”，需与 §9 的唯一写入方一致 | 已核对 §9 翻译表与 §14.1 措辞 |
| R4-11 | D17 扩到 hardware 后，§17.9 仍只提 host | 已补“host 或 hardware” |
| R4-12 | §10 步骤 2 引用 `DiskChoice.filesystem`，§6 已定义 | 已核对字段名一致 |

## 24. 未决疑问（第 7 版）

- Q2（已关闭）`nixos-facter -o <path>`；上游 README 明确需要输出路径，R1-80 已写入 §10。
- Q3 btrfs 的 `subvol=` 在 `/proc/mounts` 里的写法（验收 2 已按两种写法匹配）。
- Q4（已关闭）`nixos-generate-config.pl:677-680` 确认 `--root /mnt` 会写 `/mnt/etc/nixos/configuration.nix`（若不存在）；额外文件不被 flake 使用。
- Q5 `findmnt -no SOURCE` 对 btrfs 子卷的实际输出（R1-46 的判定依赖它；本机无 btrfs 未实测）。验证：`findmnt -no SOURCE /` 看是否为 `/dev/…[/@]`。
- Q6 已装 nvidia 驱动的机器上 `nixos-facter` 报告的 `driver_modules` 是否含 `nvidia`（R1-52 依赖）。验证：`nixos-facter -o /tmp/f.json && grep -A3 graphics_card /tmp/f.json`。
- Q7（已关闭）同 Q2；`-o` 是 output path，解析/覆盖语义由 CLI 侧 JSON 校验保证（R2-28）。
- Q8 `/dev/disk/by-path/pci-…-part2` 这类分区链接是否由 udev 创建（D15 的分区路径依赖它）。验证：`ls -l /dev/disk/by-path/*-part*`。
- Q9 `nixos-install` 在 chroot 阶段能否看到 `/dev/disk/by-path/…`：`nixos-enter.sh:61-65` 会 `mount --rbind /dev`，源码上倾向成立；仍需 BIOS 三分区装一次，看 `grub-install` 是否解析成功。

## 25. 第 5 版评审处理（R1-45…R3-14）

| 发现 | 处理 | 落点 |
| --- | --- | --- |
| R1-45 BIOS+GPT 无 bios_grub，装引导必失败 | BIOS 分支加 1MiB `ef02`：`/boot`=2、根=3；EFI 不变（D18，C3-A） | §7 布局表、§10 步骤 1–2、D18、§17.11 |
| R1-46 Use /mnt 对 btrfs 子卷判定不明 | SOURCE 先剥 `[...]` 再按 `lsblk -no TYPE` 判 disk；补 Use/mnt+btrfs 验收 | §10 预检、§17.12 |
| R1-47 时区/键盘无校验 | 第 4 屏用 zoneinfo/keymap 列表就地校验 | §7 第 4 屏 |
| R1-48 facter 降级与 git add 不闭环 | step4 先 `mkdir -p`、失败继续；§8 只 add 实际存在的文件 | §10 步骤 4、§8 |
| R1-49 Use /mnt 静默 `rm -rf` 旧仓库 | 目标已存在先改名为 `xnix.bak.<ts>` 再复制 | §10 步骤 3 |
| R1-50 `.bak` 单槽被覆盖 | 备份名带 UTC 时间戳（D17 改写） | D17、§8、§17.9 |
| R1-51 混合显卡 auto 只取 nvidia | auto 遇混合卡解析 none 并提示；第一阶段不做 PRIME（D19，C4-A） | §9、D19、§7 第 5 屏、§17.13 |
| R1-52 gpu≠auto 时 facter 注入 nvidia 致 initrd 失败 | 解析结果为 none 且报告非空时设 `hardware.facter.detected.graphics.enable = false` | §9 翻译规则 |
| R1-53 `umount -R` 目标未定义 | 明确 `umount -R /mnt`，失败按 `/proc/mounts` 前缀逐个卸 | §10 步骤 1 |
| R1-54 Secure Boot 未声明 | §3 加非目标；预检读 efivar 并在 Review 提示 | §3、§10 预检 |
| R1-55 信号处理器非 async-signal-safe | handler 只写 self-pipe/原子标志，主循环清理 | §10 失败段 |
| R1-56 by-id 假设不成立（VM 无 by-id） | D15 改 by-id→by-path→sdX 三级，Review 标红；station 示例用实测 by-path | D15、§14 示例 |
| R1-57 `ChoiceField` 未定义 | §6 定义 enum 并说明不用字符串键 | §6 |
| R2-18 step6 失败后暂存未撤 | add 之后任何失败都 `git reset --`；成功才留暂存 | §10 失败段、§8 |
| R2-19 live /nix 为 tmpfs overlay，桌面闭包吃 RAM | 预检 `MemAvailable` 与 `/nix` 剩余，不足警告 | §10 预检 |
| R2-20 facter 报告是 live 视角 | 文档写明；auto=none 时 Review 提示手选 | §7 第 5 屏、§10 |
| R2-21 Use /mnt 无恢复检测 | 文档写明该模式中断后直接重跑 | §10 恢复协议 |
| R3-12 station 重探测会重生成 hardware 文件 | §14.6 注明先 commit | §14.6 |
| R3-13 greeter GL 无覆盖入口 | 列开放问题 9（临时改回 login.nix） | §15.9 |
| R3-14 nixos-facter 进所有闭包 | 保持，验收 5 已允许；开放问题 8 跟踪 | §15.8、§17.5 |

## 26. 修复自查（第 5 版 R4）

| # | 问题 | 处理 |
| --- | --- | --- |
| R4-13 | D15 改成三级回退后，§7 规则 5 仍写“一律 by-id” | 已同步为“by-id → by-path → sdX，并标红” |
| R4-14 | §7 改成三分区后，§10 step1 的分区名与恢复检测（XNIX-BOOTLOADER/BOOT/ROOT vs EFI 的 ESP/ROOT）必须一致 | 已按固件分支写两套命令与名字表 |
| R4-15 | `hardware.facter.detected.graphics.enable = false` 不能误伤 auto=nvidia | 只在解析结果为 none 且报告非空时设 |
| R4-16 | `.bak` 带时间戳后，§17.9 的验收描述要同步 | 已改 |

## 27. 第 6 版评审处理（R1-58…R3-15）

| 发现 | 处理 | 落点 |
| --- | --- | --- |
| R1-58 EFI+GRUB 缺 `device = "nodev"` | machine.nix 在 EFI+grub 时自动写 `nodev`；加 EFI+GRUB fixture 与验收 14（C5-A） | §9、§13、§17.14 |
| R1-59 缺 `boot.loader.grub.enable` | 规则写明 `enable = loader == "grub"`；迁移验收加“重启后菜单含新 generation” | §9、§14.6 |
| R1-60 手选 `none` 不关 facter 注入 | 条件改成 `gpu == "none"`（含手选）或 auto-hybrid（C6-A） | §9 |
| R1-61 hosts 枚举硬编码 station | 断言改为“无属性以 `.nix` 结尾 + host 数 > 2”；加验收 16 | §13、§17.16 |
| R1-62 旧脚本 `cp -r` 不解引用 | 脚本同步 `cp -rL` | §12 |
| R1-63 keymap 只到控制台 | 字段更名 console keymap；桌面布局未接线记入 §15.10 | §7、§9、§15.10 |
| R1-64 生成文件归 root | 落盘后 chown `$SUDO_USER`、0644（含 `.bak`） | §8 |
| R1-65 缺 EFI fixture | 增加 EFI/systemd-boot 与 EFI+GRUB 两个 check | §13 |
| R1-66 ISO 依赖冗余 | 去掉 `gptfdisk`，注明 parted/gptfdisk 由 `profiles/base.nix:20-21` 提供 | §12 |
| R1-67 `auto` 双解析 | 厂商判定只在 `machine.nix`，UI 只显示原始 driver 摘要 | §9、§7.5 |
| R2-22 恢复检测依赖分区名 | 名字缺失时按“未知分区表”询问用户 | §10 |
| R2-23 未知驱动被误关 | 只对 `none`/混合卡关闭 facter 注入，未知驱动（vmwgfx）保留 | §9 |
| R2-24 efivars 只读未预检 | `test -w /sys/firmware/efi/efivars` + `efiInstallAsRemovable` 降级提示 | §10 |
| R2-25 `<target>` 未定义 | 统一成 `/mnt` | §10 |
| R3-15 `off` 不再是纯净基线 | §5 注明语义变化，CI 口径要同步 | §5、§14 |
| R4-17 Use /mnt 的 `TYPE == disk` 把分区全拒 | 改 `PKNAME` 解析到整盘；加验收 15 | §10、§17.15 |
| R4-18 §9 表格漏“混合卡 → none” | 行内补 | §9 |
| R4-19 EFI+grub 无 fixture/验收 | 补 fixture 与验收 14 | §13、§17.14 |

## 28. 修复自查（第 6 版 R4）

| # | 问题 | 处理 |
| --- | --- | --- |
| R4-20 | 新规则同时写“手选 none 也算数”和“auto 未知驱动不关”，`gpu=none` 时只走第一条 | 规则里按“报告是否含已知厂商/是否混合卡”分支，已区分 |
| R4-21 | fixture 断言 `device == "nodev"`，但生成文件里 `grubDevice` 仍是 null——必须由 machine.nix 补，而不是渲染器 | §9 规则限定“machine 自动写”；验收 14 覆盖 |
| R4-22 | `hosts-enumeration` 的 `length > 2` 在空仓库会红 | 空仓库本来就不可安装，属预期，注释已写明 |
| R4-23 | 预检的 `lsblk -no TYPE,PKNAME` 对整盘输出第二列为空，需按空白切分 | 实现用 `--json` 或 `read type pkname`，已在 §10 注明“解析到整盘” |
| R4-24 | 去掉 `gptfdisk` 后 `sgdisk` 依赖 `profiles/base.nix`，上游改动会静默失败 | 预检增加 `command -v` 工具链检查 |
| R4-25 | EFI+systemd-boot 只有 fixture、没有 VM 手测（VM 无 EFI 环境） | 记入 §15.5 的开放问题（实机验证） |

## 29. 第 7 版评审处理（R1-68…R3-22）

| 发现 | 处理 | 落点 |
| --- | --- | --- |
| R1-68 NVIDIA `open` 默认 null | `machine.nix` 显式 `hardware.nvidia.open = false`；加 `machine-fixture-nvidia` | §9、§13.6、§17.17 |
| R1-69 Reconfigure 不保留现有 machine | `WizardChoices` 加 firmware/ssh/facter/efi 字段与 `Existing` provenance；读现有 `xnix.machine` 预填；验收逐字段保留 | §6、§7、§10、§13.11、§17.21 |
| R1-70 grubDevice 无来源 | Use/mnt 预检写父盘；Reconfigure 读现有 host；第 5 屏显示 | §7、§10、§13.7 |
| R1-71 hostname 保留字/前缀 | UI 与 `xnix.machine` 断言拒绝 `hardware-*`/`off`/`installer`；加 `hostname-reserved` check | §7、§9、§13、§17.18 |
| R1-72 擦盘后才求值实际选择 | 预检先跑 base fixture，再用 `WizardChoices` 合成 machine 求值；5.5 保留 | §10、§13.8 |
| R1-73 未创建 /mnt/boot | 挂根后 `install -d /mnt/boot ...` | §10 步骤 2 |
| R1-74 未创建 /mnt/etc/nixos | 复制前 `install -d /mnt/etc/nixos`；旧脚本同步 | §10 步骤 3、`iso/xnix-install.sh` |
| R1-75 可移动盘别名绕过 deny | 键入路径归一化到 MAJ:MIN/sysfs，并对全部过滤器重跑 | §7 规则 4 |
| R1-76 磁盘 mountpoints 不递归 | 规则 2 改为递归 children | §7 规则 2 |
| R1-77 分区路径盲拼 `-partN` | 用 `lsblk -no PATH` 解析实际分区路径 | §7 规则 5 |
| R1-78 Use /mnt 不查 /boot | EFI 必须有 `/mnt/boot` vfat | §10 预检、§17.19 |
| R1-79 AMD facter 子模块 | 同时关 `hardware.facter.detected.graphics.amd.enable` | §9、§13.2 |
| R1-80 `nixos-facter -o` 缺路径 | 明确 `-o hosts/facter/<name>.json`；JSON 校验 | §8、§10、§13 |
| R1-81 Erase 安装的 hardware diff | 限定为 Use/mnt/Reconfigure，或用 live `--show-hardware-config` 近似 | §7、§8 |
| R1-82 off 仍有图形登录器 | `off` override loginManager=none；`login.nix` 加 `config.xnix.enable` 守卫；加 off-baseline | §5、§13、§17.22 |
| R1-83 `xnixInstaller` 未绑定 | flake 片段改为 `self.packages.${system}.xnix-installer` | §5、§12 |
| R1-84 状态/版本不一致 | 头部改第 7 版 | 文档头 |
| R1-85 swap=none 不清 swapDevices | `swapDevices = mkForce []`；语义写清 | §9 |
| R2-26 日志无界 | `sync_channel`/环形 + 日志文件 cap | §10 |
| R2-27 Reconfigure facter 失败降级 | 保留旧 report 或中止 | §11 |
| R2-28 facter JSON 半截 | serde_json 校验，失败写 null | §8、§10 |
| R2-29 SIGHUP 不唤醒 | self-pipe + poll | §10 |
| R2-30 Secure Boot 只警告 | 阻断/明确 override | §10 |
| R2-31 efivars 降级不可表达 | 加 `efiCanTouchVariables`/`grubEfiInstallAsRemovable` | §9、§10 |
| R2-32 git reset 误清用户暂存 | 记录运行前 index 状态，只 reset 本次新增 | §10 |
| R2-33 SUDO_USER 为空 | 启动时先校验，再写文件 | §8 |
| R2-34 标准 hardware 文件被覆盖 | 备份或改用 `--show-hardware-config` | §10 |
| R3-16 fixture 与 base 不一致 | 新增 `machine-fixture-base`；测试 8 用它 | §13.6、§13.8 |
| R3-17 hosts 枚举断言弱 | 加 host 数一致断言；UI/测试补 `hardware-` 负向 | §13.6、§17.18 |
| R3-18 无 nvidia fixture | 新增 `machine-fixture-nvidia` | §13.6、§17.17 |
| R3-19 profile 与 station 耦合 | `hosts/profiles/default.nix`；更新 flake/ISO/README/NOTES | §14.4、§14.5 |
| R3-20 off CI 口径 | `off-baseline` check + 验收 22 | §13、§17.22 |
| R3-21 Use/mnt EFI 验收 | 验收 19 | §17.19 |
| R3-22 Q2/Q4/Q7 | Q2/Q7 用 `-o <path>` 关闭；Q4 源码确认会写 configuration.nix | §8、§10、§24 |

> 说明：`xnix/cli` 尚未在仓库中实现；表中落在 §6/§7/§10/§13 的项是本次对设计契约与测试计划的修复，实现 CLI 时必须按这些条款落地，不能把“已写进 spec”当成“已有代码”。Nix 侧（machine/login/flake/ISO/profile/旧脚本）已在 HEAD 上直接修改。

## 30. 26.11 基线（第 8 版）

- flake 输入：`nixpkgs` 用 USTC 的 `nixos-26.11` channel tarball；`home-manager` 与 `stylix` 用 `release-26.11`。NJU 的 `nixos-26.11` 路径在 2026-12-04 检查为 404，不能只替换版本号。`flake.lock` 已用 nix-portable 生成并包含 26.11 的锁定输入。
- `system.stateVersion` / `home.stateVersion`：每台 host 通过 `xnix.machine.stateVersion`/`homeStateVersion` 独立设置，station 当前为 26.11。项目还没有实体机历史状态，因此现在改 26.11 不需要迁移旧数据；**首次实体机安装后锁定，之后 NixOS 升级不再修改这两个值**。新机器如果需要当时更新的稳定版，应在首装时选择当时版本并同样锁定。
- 26.11 兼容迁移：`programs.regreet` → `services.displayManager.regreet`；stylix 26.11 的 `stylix.targets.regreet` 已写新选项。Hyprland 26.11 为 0.57.2（不再装 `cap_sys_nice` wrapper，改 rtkit；base 已开 `security.rtkit`）；ReGreet 0.5.0 需手测 `state.toml` 缓存。
- 未变化：`hardware.facter`、`hardware.nvidia.open` 的 26.11 断言、GRUB `nodev/efiInstallAsRemovable`、`nixos-generate-config --root/--show-hardware-config`、`nixos-install --flake/--no-root-passwd`、`nixos-enter` 的 `/dev` bind。
- 验证顺序：`nix flake lock` → `nix flake check` → `nixos-rebuild build --flake .#station` → `nix build .#iso` → VM 上 ext4/btrfs/EFI/Use /mnt/Reconfigure/off → 首次实体机安装后锁定 stateVersion。

## 31. 第 9 版评审修复（R1-86…R3-24）

| 发现 | 处理 | 落点 |
| --- | --- | --- |
| R1-86 flake.lock 仍锁 26.05 | 已用 nix-portable 生成 26.11 lock；nixpkgs/HM/stylix 三输入均更新 | `flake.lock` |
| R1-87 stateVersion 全局硬编码 | 新增 `xnix.machine.stateVersion`/`homeStateVersion`；base 与 HM 从 host 读取；station 显式 26.11 | `machine.nix`、`base.nix`、`flake.nix`、`hosts/station.nix` |
| R1-88 fixture 的 drvPath context 导致构建全系统 | `unsafeDiscardStringContext` 包住 drvPath；VM 上 `nix flake check` 全部通过，check 构建只产生文本 derivation | `flake.nix` |
| R2-35 VM 首次切 26.11 的迁移风险 | 用户确认可重建；已 switch + reboot，无迁移失败（§33） | `NOTES.md`、§17.25、§33 |
| R3-23 README/壁纸不一致 | 重新生成 `assets/commands.jpg`（26.11）；README 保留 26.05 实测记录，状态行改为 26.11 VM 构建/ISO/登录界面 demo 通过 | `README.md`、`assets/` |
| R3-24 缺 26.11 VM 验收 | 增加登录链路、桌面、stateVersion、lock 四条验收 | §17.23–§17.26 |

## 32. 26.11 VM 构建验证（第 10 版）

验证环境：`nixos@192.168.98.184`，NixOS 26.05，Nix 2.34.9；原 20G 磁盘已用 `growpart` + `resize2fs` 扩到 50G，构建前可用约 31G。**未执行 `nixos-rebuild switch`/重启**。

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| flake 检查 | `nix flake check --no-build --keep-going` | exit 0；station/off/installer 与全部 checks 求值通过，末尾 `all checks passed!`；完整 `nix flake check` 在 R1-88 修复后也 exit 0 |
| R1-88 回归 | `nix build .#checks.x86_64-linux.machine-fixture-nvidia .#checks.x86_64-linux.machine-fixture-base` | 只构建 2 个 `xnix-check-*` 文本 derivation，不再拉整个 NixOS system |
| station 构建 | `nixos-rebuild build --flake .#station` | exit 0；`result` = `/nix/store/bwrl0qnmjdhgghcnpfdwdmfsjgvv887j-nixos-system-station-26.11.19800101.dirty` |
| 系统标识 | `result/etc/os-release` | `ID=xnix`、`VERSION_ID="26.11"`、`PRETTY_NAME="Xnix 26.11 (Zokor)"` |
| 组件版本 | `result/sw/bin/Hyprland --version` 等 | Hyprland 0.57.2、systemd 262.2、kernel 6.18.66、greetd 0.10.3、ReGreet 0.5.0 |
| ISO | `nix build .#packages.x86_64-linux.iso` | exit 0；`/nix/store/1lsdnfcmqwfd9lrwmbwyb2n3lqh5480i-nixos-xnix-26.11.19800101.dirty-x86_64-linux.iso`，2,547,646,464 B；`file` 识别为 ISO 9660 `'XNIX' (bootable)`；sha256 `a04ca3539fe0b8884f7c016970aa1df356d17c103de1c3e7c26ed50b09cb5b3a` |
| ReGreet 渲染 | `cage` headless + `regreet --demo` + 构建出的 `regreet.toml`/`gtk.css` | 正常加载配置、扫描到 Hyprland 会话；截图显示 26.11 壁纸、用户/会话下拉与 Login/Reboot/Power Off |
| HM portal | `nixos-rebuild build` 输出 | 修复前有 `nixos profile: xdg-desktop-portal 1.17 ...` 警告；设置 `portalPackage = null` 后消失 |

R2-36 的 `.drv is not valid` 随 R1-88 修复消失：Nix 2.34.9 也能完整 `nix flake check`，不需要先升到 2.35。R2-37 已由磁盘扩容解决：构建 + ISO 后 `/` 仍有余量（约 16G）。

### 32.1 新发现

| 发现 | 处理 |
| --- | --- |
| R3-26 HM 侧 Hyprland 自动开第二份 `xdg.portal`，但 `package = null` 使 `configPackages = []`，触发 26.11 警告并与系统层 portal 重复 | `home/hyprland.nix` 设 `wayland.windowManager.hyprland.portalPackage = null`；验证 HM `xdg.portal.enable = false`、`warnings = []`；系统层 `programs.hyprland` 的 portal 配置保持不变 |

## 33. 26.11 切换与登录验证（第 11 版）

§32 的构建验证之后，VM 已执行 `nixos-rebuild switch --flake .#station` 并重启；以下结果覆盖 §32 的构建阶段状态。

| 检查 | 结果 |
| --- | --- |
| 切换前代码一致性 | 本地 15 个 Nix/资源文件与 VM `/home/nixos/xnix-verify` 的 sha256 全部一致 |
| switch | exit 0；reboot 后 `nixos-version` = `26.11.19800101.dirty (Zokor)`，`/run/current-system` = `/nix/store/jww5v553k7gyfl6nllj2k49kj5klhdg4-nixos-system-station-26.11.19800101.dirty`，`systemctl --failed` 为空 |
| ReGreet 登录 | tty1 的 greeter 正常渲染；greetd IPC（`create_session` → secret → `start_session`）以 nixos 密码成功启动 Hyprland 0.57.2，seat0 session 37 |
| 桌面 | waybar 0.16.0、mako 1.11.0、swaybg 1.2.2 运行；截图确认 top bar + 26.11 常用命令壁纸，无 autogenerated config 警告 |
| Hyprland 配置 | `Hyprland --verify-config` = `config ok`；`hyprctl getoption general:gaps_out` = 14，`hyprctl binds` = 41 条 |
| ISO（Lua 迁移后的 Nix 代码） | exit 0；2,547,646,464 B；`file` 识别为 ISO 9660 `'XNIX' (bootable)`；构建后 `/` 余约 11G。构建完成后只改了文档，source hash 会变，重建会得到不同路径/哈希 |
| R2-35 迁移 | 用户确认 VM 可重建；已 switch + reboot，stateVersion 26.11 生效，无迁移失败；未保留快照 |

### 33.1 新发现

| 发现 | 处理 |
| --- | --- |
| R3-27 Hyprland 0.57 移除 hyprlang，只认 `hyprland.lua`；HM 的 `configType="hyprlang"` 被忽略，Hyprland 会生成 kitty/SUPER+M 默认配置 | `configType="lua"`；`home/keybinds/*.nix` 重写为 `hl.bind`/`hl.dsp` Lua 结构；实测 41 条 bind、gaps_out=14、无警告 |
| R3-28 跨版本 switch 后旧 greetd 进程仍用 glibc 2.42，读取新 `/etc/pam.d` 的 linux-pam 1.7.2（要求 GLIBC_2.43）报 `MODULE_UNKNOWN` | 切换后必须 `systemctl restart greetd` 或重启系统；本次 reboot 后正常 |
| R3-25 ReGreet 0.5.0 的 `background.path` 静态图 fd 泄漏（983 fd → SIGTRAP） | 去掉 `background.path`，`extraCss` 用 `window, window.background { background-image: ... }` 画壁纸；fd 稳定 20，空闲 130s 后鼠标输入不再崩 |

### 33.2 仍未验证

- ReGreet UI 的“手动输密码 → 提交”路径：本次 PAM 登录用 greetd IPC 验证，UI 已能显示密码框并接收输入；建议人工点一次确认。
- ISO 在 QEMU 中启动（VM 无 `/dev/kvm`/qemu，TCG 未做）。
- 实体机、EFI、NVIDIA/AMD。
