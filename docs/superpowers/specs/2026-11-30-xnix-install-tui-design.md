# Xnix 安装 TUI（`xnix` CLI）设计

- 日期：2026-11-30（第 2 版同日评审修订；第 3 版为对抗式复审后修订；第 4 版为第 3 版复审后修订；第 5 版为第 4 版复审后修订）
- 状态：待评审（第 5 版，已按 R1-45…R3-14 修订，并落地 C3-A、C4-A）
- 范围：新增 `xnix/cli`（Rust），新增 `xnix/modules/xnix/machine.nix` 与 `xnix/modules/xnix/base.nix`，flake 参数化，station 迁移
- 前置讨论：m00366（提出工具）、m00372（形态确认）、m00380（产物形态）、m00388（界面）、m00396（契约与迁移）

## 1. 背景

1. 现在装机靠 `iso/xnix-install.sh`：假定用户已手动分区挂载，脚本只做复制仓库、生成 hardware 文件、调 `nixos-install`。该脚本第 12 行 `src=$(readlink -f "$(dirname "$0")/../../")` 经 `writeShellScriptBin` 安装后解析成 **`/nix/store`**（`/run/current-system/sw` 指向 store 里的 system-path，`bin/../..` 正好回到 store 根；2026-11-30 在 VM 上实测）。后面 `cp -r "$src"` 会试图把整个 store 复制进目标盘——通常以 ENOSPC 结束；即便目标足够大，副本里也没有 `hosts/<host>.nix`，脚本会在下一行退出。比“不可用”更糟，所以本方案一并修（既有缺陷，标 pre-existing）。
2. 换一台机器要手改四处：`hosts/hardware-station.nix` 整份、GRUB→systemd-boot、删 `virtualisation.vmware.guest`、`modules/xnix/login.nix` 里的 vmwgfx 绕行。第 3 版四处都有落点：hardware 文件由 CLI 生成；loader 与固件类型进 `xnix.machine`；`virtualisation.vmware.guest.enable` 只留在 station；`login.nix` 的三个 vmwgfx 变量改由该开关条件化（§14.1）。
3. NixOS 26.05 已内置 `hardware.facter`（`nixos/modules/hardware/facter/`）：给定一份 `nixos-facter` 报告，它会推导内核模块、固件、GPU initrd 模块、hostPlatform、网卡 DHCP，**并在裸机上推导微码**——`hardware/facter/firmware.nix` 在 `facter.enable && isBaremetal` 时设 `hardware.enableRedistributableFirmware = mkDefault true`，并按 CPU 厂商设 `hardware.cpu.{amd,intel}.updateMicrocode = mkDefault config.hardware.enableRedistributableFirmware`。`nixos-generate-config` 写的是同一组 mkDefault。本方案的 `firmware` 开关就是这条链的入口（第 2 版把这条写反了，第 3 版按源码改正）。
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
| D17 | 重装同名 host | 生成的 host 文件与 `hardware-<name>.nix` 已存在时，Review 显示 diff，确认后写 `<file>.bak.<UTC 时间戳>` 再覆盖；不确认则改名 | 两个都是用户会手改的文件（hardware 文件常被加内核模块），静默覆盖等于丢改动；单槽 `.bak` 第二次就被覆盖，所以带时间戳（R1-24、R1-35、R1-50） |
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
  off = mkXnix { host = "station"; override = { desktop.compositor = "none"; theming.enable = false; }; withHome = false; };
  installer = lib.nixosSystem {
    inherit system;
    specialArgs = {
      nixpkgsPaths = { inherit nixpkgs; };
      xnixRepo = self.outPath;          # 不是 self：etc.source 要 path（R1-17）
      xnixInstaller = xnixInstaller;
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

`off` 也走这条注入路径，所以它不再是 `flake.nix:72` 注释里的“纯净 NixOS”基线，而是“Xnix 去掉桌面”（仍带 sshd、fcitx5、pipewire、`users.nixos`）。CI 若拿它做对照，§14 的迁移要同步改注释与断言口径（R3-15）。

## 6. 数据模型

```rust
struct WizardChoices {
    mode: Mode,                 // Install | Reconfigure
    host_name: String,          // ^[a-z0-9][a-z0-9-]{0,31}$，UI 就地校验（R1-23）
    disk: Option<DiskChoice>,   // 重探测模式为 None
    loader: Loader,             // SystemdBoot | Grub
    firmware_type: FirmwareType,// Efi | Bios（探测，不可手改）
    grub_device: Option<PathBuf>,
    gpu: Gpu,                   // Auto | Nvidia | Amd | Intel | None
    swap: SwapStrategy,         // None | Zram
    timezone: String,
    keymap: String,
    provenance: HashMap<ChoiceField, Provenance>, // Detected | Default | User
}
```

`ChoiceField` 与上面的字段一一对应：`enum ChoiceField { Mode, HostName, Disk, Filesystem, Loader, GrubDevice, Gpu, Swap, TimeZone, KeyMap }`（R1-57），不要用字符串键，否则字段改名不会编译报错。

`disk` 改成 `Option`：重探测模式没有“装哪块盘”的问题，第 2 版让它在重探测时也带一个假值。`DiskChoice { device: PathBuf, filesystem: Filesystem }`（`Filesystem = Ext4 | Btrfs`）；文件系统只影响执行层（格式化/挂载），不写进 host 文件——hardware 文件里的 `fsType` 由 `nixos-generate-config` 产出（R1-31）。第一步没有 `user_name`、`swap_size_mib`、`microcode` 字段（D11、§3、§1.3）；`ssh_password_login` 不进向导，由渲染器写死 `false`（D16）。

Review 页用 `provenance` 标注每个值的来源，便于判断“探测错了”还是“人选错了”。

## 7. 屏幕与交互

| # | 屏幕 | 关键字段 | 预选来源 |
| --- | --- | --- | --- |
| 1 | Environment | root、nix、终端 ≥ 80×24、单实例锁 | 直接检查；`/mnt`、substituter、容量与求值冒烟在模式确定后查（§10） |
| 2 | Mode | Install / Reconfigure | 存在 `/etc/xnix/live` → Install；选定模式后按 §10 做剩余预检并跑求值冒烟（R1-41） |
| 3 | Disk | Use /mnt · Erase disk → 选盘 → 文件系统 ext4 / btrfs | `/mnt` 有根 → Use；否则 Erase，高亮最大的“未挂载、非可移动”盘 |
| 4 | System | hostname、timezone、console keymap | 安装：`xnix`；重探测：当前 `hostname` 输出并匹配 `hosts/*.nix`（R2-9）；时区用 zoneinfo 列表、键盘用 keymap 列表就地校验（R1-47）；桌面键盘布局由 HM 键位预设固定，不随此字段变（R1-63/§15.10） |
| 5 | Hardware | loader、gpu、swap | EFI→systemd-boot、BIOS→grub（EFI 下仍可选 grub，按 C5-A 支持，R1-58）；GPU 只展示 facter 报告的原始 driver 摘要，无报告或混合卡 → none 并提示手选（R1-51/R1-67）；swap 默认 zram |
| 6 | Review | 生成内容 + 将执行的命令 + 警告 | 含已存在 host/hardware 文件的 diff、将被改名的旧仓库、Secure Boot 与 efivars 可写状态、混合卡提示 |
| 7 | Execute | 步骤条 + 实时日志 | — |
| 8 | Done | 摘要 + 下一步 | — |

键盘：`↑↓`/`Tab` 移动，`Space` 切换，`Enter` 确认/下一步，`Esc` 返回，`q` 退出（安装中需二次确认）。底部常驻快捷键提示。

hostname 规则（第 4 屏就地校验）：`^[a-z0-9][a-z0-9-]{0,31}$`；拒绝含 `/`、`..`、引号、空格的值，不合法不进入下一步（R1-23）。渲染器写字符串时仍做转义；所有子进程用 argv，不拼 shell。

磁盘屏的候选规则（实现为纯函数，单独测试）：

1. 数据源 `lsblk --json -o PATH,SIZE,TYPE,RO,RM,TRAN,MODEL,SERIAL,MOUNTPOINTS`，只取 `type == "disk"`（JSON 字段名一律小写，R1-39）。
2. 排除 `ro`、排除任何有挂载点的盘（`mountpoints` 非空，含 `[SWAP]`）、排除承载 `/` 与 `/mnt` 的盘。
3. **解析启动介质**：`findmnt -no SOURCE /iso`，再退到 `/run/initramfs/live`、`/nix/.ro-store` 的 backing device（`losetup -j` / `/proc/mounts`），取整盘加入 `deny` 集合。解析不到时，**所有可移动盘进 deny**（宁可少列，不冒险）。`copytoram` 启动时 `/iso` 可能不存在，正是这条兜底要覆盖的情况（Q1/§15）。
4. `rm == true` 的盘默认不显示；用户按 `a` 才显示，必须键入完整设备路径（如 `/dev/disk/by-id/usb-...`）才能选中——但 **deny 集合里的盘键入也拒绝**。
5. 分区路径按固件分支取：EFI 为 `<dev>-part1`（ESP）与 `<dev>-part2`（根）；BIOS 为 `<dev>-part2`（`/boot`）与 `<dev>-part3`（根）。设备串按 D15 三级回退：优先 `/dev/disk/by-id/`，其次 `/dev/disk/by-path/`，都没有则 `/dev/sdX` 并在 Review 标红（R1-45/R1-56）。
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
    sshPasswordLogin = false;      # 要密码 SSH 就改 true 再 rebuild（D16）
    facterReport     = ./facter/<name>.json;
  };
}
```

- 生成物不再 import `profiles/station.nix`：profile 是普通 attrset（`hosts/profiles/station.nix:2` 自己写了“这不是 NixOS option”），由 `mkXnix` 通过 `_module.args.xnixProfile` 注入；公共系统配置由 `base.nix` 提供（D13）。
- 已存在同名 host 文件时：Review 页把它标为 `[changed]` 并显示 diff；确认后先把旧文件写成 `hosts/<name>.nix.bak.<UTC 时间戳>` 再覆盖，取消则回到第 4 屏改名（D17/R1-24/R1-50）。
- `hosts/hardware-<name>.nix` 同一规则：已存在则 Review 显示 diff，确认后写 `hardware-<name>.nix.bak.<UTC 时间戳>` 再覆盖；取消回到第 4 屏改名（D17 扩展到生成文件，R1-35/R1-50）。
- `hosts/hardware-<name>.nix`：安装模式是 `nixos-generate-config --root /mnt` 产出的 `/mnt/etc/nixos/hardware-configuration.nix` 原样拷贝；重探测模式是 `nixos-generate-config --show-hardware-config` 的输出，**只取 stdout**，写盘前用 `nix-instantiate --parse` 校验（R2-10）。
- `hosts/facter/<name>.json`：`nixos-facter -o` 的输出，原样保存；无报告时生成物写 `facterReport = null;`。
- 写盘顺序：facter → hardware → host（host 引用前两者，最后落盘）。
- 写盘方式：同目录临时文件 + `rename`；`fsync` 省略（第一阶段接受掉电丢最后一步）。重探测模式以 root 运行时，落盘后把三个生成文件与 `.bak.<UTC>` 的属主改成 `$SUDO_USER`、权限 0644，否则用户改不了自己机器的文件（R1-64）。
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
| `gpu` | enum auto/nvidia/amd/intel/none | auto | 见下方表；auto 读 facter 报告，无报告、混合厂商或无法识别 → none |
| `swap` | enum none/zram | zram | zram → `zramSwap.enable = true`（`memoryPercent` 固定 50，不暴露） |
| `firmware` | bool | true | `hardware.enableRedistributableFirmware`（同时驱动微码默认值，§1.3） |
| `sshPasswordLogin` | bool | false | `services.openssh.settings.PasswordAuthentication`（base 负责开 sshd） |
| `facterReport` | nullOr path | null | `hardware.facter.reportPath`（null 时不设置，facter 保持关闭） |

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
| `nvidia` | `services.xserver.videoDrivers = [ "nvidia" ]`；`hardware.nvidia.modesetting.enable = true`；`hardware.nvidia.open` 保持 nixpkgs 默认（false） |
| `amd` | `services.xserver.videoDrivers = [ "modesetting" ]`；mesa 自带 radeonsi VA-API，不加包 |
| `intel` | `services.xserver.videoDrivers = [ "modesetting" ]`；`hardware.graphics.extraPackages = [ pkgs.intel-media-driver ]`（Gen8+；更老的机器手工加 `pkgs.libva-intel-driver`） |

`nvidia` 需要 `nixpkgs.config.allowUnfree = true`（base 已设）；VM 上选 `nvidia` 会在断言里被拦（见下）。

翻译规则：

- `firmwareType == "efi"` 时设 `boot.loader.efi.canTouchEfiVariables = true`（nixpkgs 缺省会走 removable 路径、不写 NVRAM 启动项）。
- `loader == "grub"` 时**必须**设 `boot.loader.grub.enable = true`；`loader == "systemd-boot"` 时设 `boot.loader.systemd-boot.enable = true`。只写 `device`/`efiSupport` 不会打开 `cfg.enable`，结果是不装引导器（R1-59）。
- `loader == "grub"` 且 `firmwareType == "efi"` 时设 `boot.loader.grub.efiSupport = true` **且** `boot.loader.grub.device = "nodev"`——EFI 下不写 `device` 会触发 nixpkgs 的 `mirroredBoots != []` 断言（`grub.nix:865`），5.5 求值直接失败；`nodev` 是它的正式语义（`grub.nix:56`、`:906`）（R1-58/C5-A）。
- `loader == "grub"` 且 `firmwareType == "bios"` 时 `boot.loader.grub.device = grubDevice`（必填）。
- `facterReport != null` 时 `hardware.facter.reportPath = facterReport`，其余自动推导随之生效（包括裸机微码，§1.3）。
- `services.openssh.settings.PasswordAuthentication = cfg.sshPasswordLogin`（sshd 由 base 打开，`PermitRootLogin = "no"`）。
- `gpu == "none"`（手选，或 auto 解析为 none 且报告里确有 nvidia/nouveau/amdgpu/i915/xe 之一或属于混合卡）时，设 `hardware.facter.detected.graphics.enable = false`：否则 facter 仍会把报告里的驱动写进 `boot.initrd.kernelModules`，与 `none` 冲突（nvidia 专有栈上可能直接让 initrd 起不来，R1-52；C6-A 让手选 none 也算数，R1-60）。**报告里只有未知驱动（如 vmwgfx）而 auto 解析为 none 时不要关**——那会把 VM 的 vmwgfx 从 initrd 里踢掉，属于假阴性（R2-23）。混合卡在 Review 页提示“检测到多厂商 GPU，请在第 5 屏手选 gpu”（R1-51/D19）。
- `auto` 的厂商判定**只在 `machine.nix` 里做一次**；UI 只展示 `driver_modules` 的原始摘要，不自行解析厂商，避免两处实现漂移（R1-67）。

断言：

1. `loader == "systemd-boot"` 要求 `firmwareType == "efi"`（systemd-boot 只支持 EFI）。
2. `loader == "grub"` 且 `firmwareType == "bios"` 时 `grubDevice != null`。
3. `gpu == "nvidia"` 时不得同时 `virtualisation.vmware.guest.enable`（提示用 auto）。
4. `swap == "none"` 时 `zramSwap.enable` 必须为 false（machine 模块是唯一写入方）。
5. `hostName` 必须匹配 `^[a-z0-9][a-z0-9-]{0,31}$`（挡住绕过 TUI 的手工值）。

## 10. 执行层

共同前置检查（第 2 屏选定模式之后、Review 之前）：

- root、TTY、终端尺寸。
- 安装模式若 `/mnt` 已有挂载（Use /mnt）：取 `findmnt -no SOURCE,FSTYPE /mnt` 的第一字段，剥掉 btrfs 子卷后缀（`/dev/sda2[/@]` → `/dev/sda2`），再用 `lsblk -no TYPE,PKNAME <dev>` 判定：`part` 时取 `PKNAME` 得到父盘、`disk` 时即自身，**最终要解析到整盘**——正常 `/mnt` 是分区挂载，早先写成“TYPE 必须为 disk”会把所有正常分区拒掉（R4-17）。父盘不得在启动介质 deny 集合里、不得承载 `/` 或正在运行的 live 系统，`df /mnt` 容量达标；Use /mnt 模式跳过分区/格式化与阶段标记（R1-33、R1-41、R1-46）。
- Secure Boot：`ls /sys/firmware/efi/efivars | grep -qi SecureBoot` 或 `mokutil --sb-state`；开着就告警“专有 nvidia 驱动与部分内核模块会被拒”，并在 Review 页显示（R1-54；第一阶段不做签名）。**另查 `test -w /sys/firmware/efi/efivars`**：不可写时 `canTouchEfiVariables = true` 的写 NVRAM 步骤会失败，Review 页提示降级为 `boot.loader.efi.efiInstallAsRemovable = true`（或让用户改用 removable 启动项），R2-24。
- 内存与 `/nix` 空间：读 `MemAvailable` 与 `df /nix`，桌面闭包解压+构建通常要 4–6 GiB；不足时警告“live 的 /nix 是 tmpfs + overlay，占 RAM”（R2-19）。
- 工具链：`command -v sgdisk partprobe mkfs.ext4 mkfs.btrfs mkfs.fat nixos-install nixos-generate-config`（`nixos-facter` 允许缺省），缺失即停并列出缺哪个——`sgdisk`/`partprobe` 的可用性依赖 live 的 `profiles/base.nix`，上游改 profile 时这里要能失败得早（R4-24）。
- 单实例：`flock` 抢 `/run/xnix.lock`，拿不到就提示“已有 xnix 在运行”并退出（R2-12）。
- 安装模式下检查 substituter 连通性：目标就是 §12 写进 ISO 的国内镜像（`curl -sSf -m 5 <substituter>/nix-cache-info`；curl 不可用时只告警、不阻塞），不可达时在 Review 页标红并二次确认（离线安装不在第一阶段目标内，R1-43）。
- 根分区容量：Erase 模式按目标盘算（<15 GiB 拒绝，15–20 GiB 警告），Use /mnt 按 `df /mnt`，重探测按 `df /`（目标闭包通常 6–10 GiB，R1-33）。
- **求值冒烟**（R1-18、R1-41）：模式确定后执行，install 用 `/etc/xnix/repo`，重探测用仓库绝对路径：`nix eval --raw --extra-experimental-features 'nix-command flakes' <repo>#checks.x86_64-linux.machine-fixture.drvPath`；失败即停在当前屏，不许进入分区。这是唯一能在擦盘前证明 `base.nix`/`machine.nix` 模块图与生成 host 可求值的检查。

安装模式步骤（每步可单独失败、单独重试，**不可跳步续跑**）：

1. 分区前清理与分区：先 `swapoff` 该盘上的所有 swap 分区，再 `umount -R /mnt` 释放残留挂载（失败时按 `/proc/mounts` 里 `<target>` 前缀逐个 `umount -l`，R1-53）。然后按固件分支各用一条 sgdisk（`-n`/`-c` 同一条，消除“分区已建、名字未写”的中断窗口，R2-16）：
   - EFI：`sgdisk --zap-all -n 1:0:+512M -t 1:ef00 -c 1:XNIX-ESP -n 2:0:0 -t 2:8300 -c 2:XNIX-ROOT <device>`
   - BIOS：`sgdisk --zap-all -n 1:0:+1M -t 1:ef02 -c 1:XNIX-BOOTLOADER -n 2:0:+512M -t 2:8300 -c 2:XNIX-BOOT -n 3:0:0 -t 3:8300 -c 3:XNIX-ROOT <device>`
   随后 `partprobe <device>` + `udevadm settle --timeout=10`（R2-15）。不再提供“复用已有分区”的推断——用户选 Erase 时就已确认清盘；中断后必须从第 1 步重来。
2. 格式化并挂载：EFI 下 `/boot` 是分区 1（`mkfs.fat -F32 -n XNIX-ESP`）；BIOS 下分区 1 不格式化（`ef02` 只是给 GRUB 嵌 core.img 的 1MiB 空间），`/boot` 是分区 2（`mkfs.ext4 -L XNIX-BOOT`）；根在 EFI 是分区 2、BIOS 是分区 3，按 `DiskChoice.filesystem` 选 `mkfs.ext4 -L XNIX-ROOT` 或 `mkfs.btrfs -L XNIX-ROOT`（btrfs 再建 `@`/`@home`/`@nix`/`@log` 四个子卷并按 `subvol=` 挂载），最后挂 `/boot`。挂载完成后把阶段标记写到 `<target>/.xnix-install-state`（Use /mnt 模式不写，R2-17）。
3. 复制 ISO 自带仓库 `/etc/xnix/repo` → `/mnt/etc/nixos/xnix`：目标已存在时**不要删**，改名为 `/mnt/etc/nixos/xnix.bak.<UTC 时间戳>`（`rm -rf` 会静默丢掉用户对旧仓库的修改，R1-49），再解引用复制 `cp -rL /etc/xnix/repo /mnt/etc/nixos/xnix`（`cp -a` 会保留指向安装器 store 的符号链接）。
4. 以仓库根为 cwd 生成 `hosts/facter/<name>.json`（先 `mkdir -p hosts/facter`；`nixos-facter -o` 失败只告警并继续，§11）与 `hosts/hardware-<name>.nix`（`nixos-generate-config --root /mnt`，拷贝其输出并用 `nix-instantiate --parse` 校验）；命令一律用绝对路径，R1-44、R1-48。
5. 写 `hosts/<name>.nix`（已存在则走 D17）；安装模式跳过 `git add`。
5.5 求值目标 host：`nix eval --raw --extra-experimental-features 'nix-command flakes' <repo>#nixosConfigurations.<name>.config.system.build.toplevel.drvPath`（ISO 已在 installer.nix 打开 flakes，§12；flags 保留作兜底，R1-30）；失败就停，不进入第 6 步，并按下面“失败与中断”回滚暂存。
6. `nixos-install --flake /mnt/etc/nixos/xnix#<name> --no-root-passwd`（`nixos-install` 自己会给 `--flake` 加 flakes 开关，不必额外传）。

重探测模式：跳过 1–3；仓库路径优先 `/etc/nixos/xnix`，其次从当前目录向上找含 `flake.nix` 的目录，都找不到则让用户输入。第 4 步改为 `nixos-facter -o` + `nixos-generate-config --show-hardware-config`（stdout only + parse 校验）；第 5 步写文件后按 §8 的规则 `git add`（失败即中止）；5.5 求值；第 6 步改为 `nixos-rebuild switch --flake <abs-repo-path>#<name>`（绝对路径，不能用 `.`）。

失败与中断：

- 子进程用独立进程组启动（`CommandExt::process_group(0)`），取消时 `kill(-pgid, SIGTERM)` 再 `SIGKILL`，避免 `nixos-install` 的子进程占着 `/mnt`。
- 装 panic hook 与 `Drop` 守卫恢复终端；任何退出路径都恢复 raw mode/alt screen。另注册 SIGTERM/SIGHUP/SIGINT 处理器，但 handler 里只写 self-pipe 或置 `AtomicBool`（除 `write`/`_exit` 外的调用都不是 async-signal-safe），真正的清理（恢复终端、kill 子进程组、写日志）放到主循环里做；SSH 断线走 SIGHUP（R2-14/R1-55）。
- 停在第 7 屏，显示失败步骤、错误摘要、日志 `/var/log/xnix-install.log`（live 环境下 `var/log` 是 tmpfs，重启即失，属预期）；日志面板用环形缓冲，上限 5000 行（R2-11）。
- `r` 重试当前步：重试第 2 步起必须先 `umount -R /mnt` 并 `swapoff` 该盘剩余 swap，回到“第 1 步已完成”的状态再重跑，否则会二次 mkfs 或叠挂（R1-34）；`e` 看日志，`q` 退出保留现场。
- 重探测模式下 `git add` 之后的任何失败（5.5 求值或 step6 `nixos-rebuild`）都要 `git -C <repo> reset -- <已 add 的路径>` 撤销暂存（保留工作区文件），避免之后 `git commit -a` 把跑不通的 host 提交进去（R2-13/R2-18）；成功完成的 rebuild 才保留暂存。
- **恢复协议**：第 1–2 步开始后，任何中断都意味着目标盘处于未完成状态；唯一受支持的恢复是从第 1 步重来。阶段标记写在第 2 步挂载后的目标根（`<target>/.xnix-install-state`），不能写 `/tmp`——live 的 `/tmp` 是 tmpfs，重启即失。下次运行在 Review 前检查：目标已挂载则读标记；否则用 `sgdisk -p <device>` 找 `XNIX-BOOT`/`XNIX-ROOT` 分区名，命中就提示“上次安装未完成，请重新分区”。若分区表存在、但没有任何 `XNIX-` 名字（例如 sgdisk 在写名字之前被杀），不要静默当成干净盘：Review 页直接问“这块盘已有分区表，继续会清空”，由用户确认（R2-22）。

## 11. 降级

- facter 失败：标注 “hardware detection unavailable”，`gpu` 的 auto 解析为 none、写 `facterReport = null`；loader 与磁盘探测独立，不受影响。
- `lsblk` 失败：磁盘页只留“使用已挂载 /mnt”。
- `nixos-generate-config` 失败：明确报错并停在 Review 前，不写入 host 文件（此前复制的仓库副本保留，属正常状态）。
- substituter 不可达：可以继续，但 Review 页显示“需要本地构建”的警告并要求确认。
- 求值冒烟失败（`checks` 起不来）：停在当前屏（模式已确定、盘未改动），让用户报告日志。降级路径是“用旧版 `xnix-install` 手动装”，不在 TUI 内自动回退。

## 12. 打包

- flake：`packages.xnix-installer = rustPlatform.buildRustPackage { cargoLock.lockFile = ./cli/Cargo.lock; }`；installer 分支通过 `specialArgs` 传入 `xnixRepo = self.outPath` 与 `xnixInstaller`（R1-17）。
- **打 ISO 之前必须 `git add` 新文件**（`cli/`、`base.nix`、`machine.nix`、本 spec）：flake 源只含已跟踪/已暂存文件，未进索引的路径在 `nix build .#iso` 时会以 “path does not exist” 报错（R1-29）。
- ISO 追加：`xnix-installer`、`nixos-facter`、`dosfstools`、`e2fsprogs`、`btrfs-progs`、`curl`（预检用，R1-43）。**`parted` 与 `gptfdisk` 不必加**——live 的 `nixos/modules/profiles/base.nix:20-21` 已提供（`partprobe` 就来自 parted，`installation-cd-base.nix` 导入该 profile，R1-66）；`util-linux`（`findmnt`/`lsblk`/`flock`）由 `environment.defaultPackages` 提供；`git` 由 `installation-cd-base.nix` 的 `programs.git.enable = mkDefault true` 提供；`nixos-generate-config` 由 `system.tools.nixos-generate-config.enable` 默认安装（默认值 `config.nix.enable && !config.system.disableInstallerTools`，`tools.nix:288-291`）。加清单前先在这两处核对——R1-16 的教训。
- `iso/installer.nix` 同时设 `nix.settings.experimental-features = [ "nix-command" "flakes" ]`（live 默认没开，5.5 的 `nix eval` 靠它，R1-30/C1-A）与 `nix.settings.substituters` / `trusted-public-keys`，取值与 `hosts/station.nix:90-100` 相同（USTC / NJU / SJTU + cache.nixos.org）——flake 的 `nixConfig` 不随 ISO 生效，而 `nixos-install` 的构建发生在 live 环境（R1-43）。
- ISO 内仓库固定放 `/etc/xnix/repo`（`environment.etc."xnix/repo".source = xnixRepo`），并写 `/etc/xnix/live` 标记文件供模式判断。该条目在 `/etc` 下是符号链接，CLI 复制时必须解引用（`cp -rL`），否则目标盘上留下的链接指向安装器的 store。注意 `self` 是 flake 源，**不含 `.git`；未跟踪文件不会进入，已跟踪文件的未提交修改会进入**；`nixosConfigurations` 枚举的也是这份源，所以本机手工造的 host 也要先 `git add` 才能被 `nix build .#iso` 看到。
- 旧 `xnix-install` 脚本保留并修正：优先用 `/etc/xnix/repo`（该路径是符号链接，脚本里的 `cp -r` 必须同时改成 `cp -rL`，否则目标盘上留下指向安装器 store 的坏链，R1-62），其次按脚本自身位置回推（仅当该路径含 `flake.nix`，即解析结果不是 `/nix/store` 时才成立）；NOTES 注明优先用 `xnix`。

## 13. 测试

1. 单元：`render_nix` 快照（insta），覆盖 loader/gpu/swap/firmwareType/sshPasswordLogin 组合；`facterReport = null` 时不得写坏路径；hostname 非法值被拒（R1-23）。
2. 单元：探测器解析用 fixture（`lsblk --json`、`findmnt --json`、样例 facter report）；`gpu=auto` 的 driver_modules 判定表逐项断言（R1-25）。
3. 单元：磁盘候选过滤纯函数——挂载盘、只读盘、承载 `/mnt` 的盘、启动介质、解析不到启动介质时的可移动盘，必须被排除/拒绝（R1-22）。
4. 状态机：给定按键序列断言 Model 迁移；`TestBackend` 对每屏做 **100×30 与 80×25 两套**快照（live 控制台默认 80×25）。
5. 执行层：`FakeRunner` 记录命令序列，断言顺序与参数；失败注入验证重试与“不可跳步”的恢复提示；安装模式没有 `git` 时跳过 add，重探测模式缺 `git` 直接中止（R1-47），`git` 在但 add 失败时同样中止（R2-7）。
6. Nix 侧（R1-26）：`checks.<system>.machine-fixture` 用 `lib.nixosSystem` 装配 stylix + `base.nix`（它自己 import `machine.nix`）+ 合成 host，在求值期断言翻译结果；再补 EFI/systemd-boot 与 EFI+GRUB 两个 fixture（R1-58/R1-65）和改名也不会变红的 hosts 枚举断言（R1-61）：

```nix
checks.${system}.machine-fixture =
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
     && builtins.length (builtins.attrNames self.nixosConfigurations) > 2   # 至少一个 host + off + installer
  then pkgs.emptyFile
  else throw "hosts 枚举把文件名当成了属性名（或一个 host 都没有）";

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

7. VM 手测：给 VM 加一块 8G 空盘，ext4 和 btrfs 各走一次完整擦盘安装；重探测模式验证 `xnix.machine` 块逐字段不变、hostname 默认命中当前 host。
8. 预检回归：故意把 `machine.nix` 从一个临时分支的 base imports 里删掉，确认 `nix eval …#checks…machine-fixture` 在分区前就失败。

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
  };

  virtualisation.vmware.guest.enable = true;
}
```

4. `hosts/profiles/station.nix` 删除 `hostname`/`timezone`/`locale` 三个字段（机器事实归 `xnix.machine`；locale 归 base），保留 `desktop`/`theming`/`apps`。
5. 改名或删除 station 时，除 host 文件外还要同步 `flake.nix` 的 `off`（字面绑定 `host = "station"`）、`packages.default` 与 README/NOTES；新增 host 则不需要动 flake（R3-9）。
6. 迁移后必须 `nixos-rebuild switch` 验证：引导器仍是 GRUB、`grubDevice` 指向 VM 的 by-path 设备（VM 无 by-id，R1-56）、zram 生效、hostname/时区不变、SSH 仍可密码登录、桌面与 waybar 正常、重启后 GRUB 菜单里有新 generation（R1-59 的直接验收）。
7. station 重探测会重新生成 `hardware-station.nix`（R3-12）：跑之前先 commit，跑完 `git diff` 只接受预期变化；VM 的 fileSystems UUID 若因重装变化，属于真变化不是漂移。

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
4. `cargo test`、`nix flake check` 通过（含 machine、EFI/systemd-boot、EFI+GRUB 三个 fixture，以及改名后仍成立的 `hosts/` 枚举断言）。
5. station 迁移后行为与迁移前一致：GRUB 仍指向同一块盘（VM 上是 by-path 设备，R1-56）、zram 生效、`enableRedistributableFirmware` 仍为 false、SSH 密码登录仍可用、桌面与 waybar 正常。闭包允许增加 `nixos-facter`（R3-8）。
6. 探测失败（无 facter）时仍能装完：`gpu` 解析为 none，`facterReport = null`；求值冒烟通过。
7. 磁盘屏负向测试：启动介质不出现在候选里，用完整 `/dev/disk/by-id/...` 键入也无法选中；其它可移动盘必须键入完整路径才能继续；deny 集合的盘在 Review 里显示拒绝原因（R1-22）。
8. `nix build .#packages.x86_64-linux.iso` 通过（R1-17、R1-29）。
9. 已存在 host 或 hardware 文件时重装同名机器：Review 显示 diff，取消可改 name，确认后生成 `.bak.<UTC 时间戳>` 且原注释可找回（D17、R1-35、R1-50）。
10. 新装机器默认 sshd 在监听但密码登录被拒（`ssh -o PreferredAuthentications=password nixos@<host>` 返回 `Permission denied`），root 登录同样被拒（R3-10）。
11. BIOS + ext4 擦盘装机：`fdisk -l` 能看到分区 1（1MiB、type BIOS boot）、分区 2（`/boot`）、分区 3（根）；装完重启进 GRUB 菜单并启动成功（R1-45）。
12. Use /mnt + btrfs 重装（根已挂好）：预检认出块设备、不执行分区/格式化，生成的 hardware 文件里 `/` 保留 `subvol=`（R1-46）。
13. 混合显卡机器选 auto：第 5 屏显示“multi-vendor GPU”，生成文件里 `gpu = "none"`，Review 提示手选（R1-51/C4-A）。
14. EFI 机器选 GRUB 装机（C5-A）：求值不报 `mirroredBoots` 断言，装完能进系统，生成配置里 `boot.loader.grub.device = "nodev"`（R1-58）。
15. 在普通分区挂载（`lsblk -no TYPE` 为 `part`）的 `/mnt` 上选 Use /mnt：预检通过、不执行分区/格式化（R4-17）。
16. 改名 host（如 `station` → `vm`）：`nix flake check` 仍通过，`nixosConfigurations` 里没有以 `.nix` 结尾的属性（R1-61）。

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

已核对的 Nix 选项名与包（nixpkgs 26.05，VM 上的 store source）：`console.keyMap`、`boot.loader.efi.canTouchEfiVariables`、`boot.loader.grub.efiSupport`、`hardware.facter.reportPath`、`hardware.enableRedistributableFirmware`、`hardware.nvidia.modesetting.enable`、`services.openssh.settings.PasswordAuthentication` 均存在；`nixos-generate-config` 支持 `--root` 与 `--show-hardware-config`；`intel-media-driver`（26.1.6）与 `emptyFile` 在包集中；facter 报告样例的 `graphics_card[].driver_modules` 字段已核对。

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

## 24. 未决疑问（第 5 版保留）

- Q2 `nixos-facter -o` 的实际用法（VM 未安装，未验证）。
- Q3 btrfs 的 `subvol=` 在 `/proc/mounts` 里的写法（验收 2 已按两种写法匹配）。
- Q4 `nixos-generate-config --root /mnt` 是否额外写 `/mnt/etc/nixos/configuration.nix`。
- Q5 `findmnt -no SOURCE` 对 btrfs 子卷的实际输出（R1-46 的判定依赖它；本机无 btrfs 未实测）。验证：`findmnt -no SOURCE /` 看是否为 `/dev/…[/@]`。
- Q6 已装 nvidia 驱动的机器上 `nixos-facter` 报告的 `driver_modules` 是否含 `nvidia`（R1-52 依赖）。验证：`nixos-facter -o /tmp/f.json && grep -A3 graphics_card /tmp/f.json`。
- Q7 `nixos-facter -o` 的参数与覆盖语义（VM 未安装该包，未验证）。
- Q8 `/dev/disk/by-path/pci-…-part2` 这类分区链接是否由 udev 创建（D15 的分区路径依赖它）。验证：`ls -l /dev/disk/by-path/*-part*`。
- Q9 `nixos-install` 在 chroot 阶段能否看到 `/dev/disk/by-path/…`（未验证）。验证：BIOS 三分区装一次，看 `grub-install` 是否解析成功。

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
