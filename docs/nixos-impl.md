# Ferrinix · P0 落地实现方案（v1.7 · 虚机可跑 + 通用 ISO + 发行版差距 · 26 轮 review）

配套设计文档：`nixos.md`（v3.4）。本文只回答一件事：**照着敲就能跑起来**。
选项名来源：本轮对 nixpkgs `nixos-26.05`、home-manager `release-26.05`、stylix `release-26.05`、Hyprland `v0.55.4` 的源码级核对（证据见 §9）。仍有不确定项，全部集中在 §8，每条配一条命令，不确定的东西**不藏进代码里**。

> 阅读顺序：§1 看我替你做的三个决定 → §2 抄文件 → §3 跑命令 → §8 把 ⚠️ 清绿 → §10 看 10 轮 review 改掉了什么。

---

## 1. 三个待拍板项：已定，理由

| 决策 | 结论 | 依据（可复核） |
|---|---|---|
| **D1′ 版本通道** | **stable：`nixos-26.05`（hyprland 0.55.4）** | ① 项目卖点就是"版本锁定"，默认吃 unstable 与定位矛盾；② ICC pipeline(#13626) 与 HDR→SDR `cm_auto_hdr`(#13823) 都在 **0.55.0** 落地，stable 已含；③ unstable 只多 0.56.x 的 blur/ICC 修复，不值得单人维护两套回归 |
| **withUWSM** | **P0 = `false`，用 `start-hyprland`；uwsm 推到 P1 实验** | 我上轮倾向开，按事实**反转**：① 手册确认的启动路径只有 `start-hyprland`，uwsm 的会话条目/启动语法需现场验；② `programs.uwsm` 模块**硬设** `services.dbus.implementation = "broker"`（源码非 `mkDefault`），P0 不该吃这个隐式改写 |
| **HDR/ICC 定位** | **不进出厂卖点，标"实验 + 机型白名单"** | 上游明说 HDR 需 renderer/驱动/接口/面板四者配合且默认关闭；写进承诺等于给陌生机器制造无法复现的 bug 面 |

顺带定的默认组件（都在 nixpkgs 核实存在）：`notifications = mako`、`launcher = fuzzel`、`bar = waybar`、`terminal = foot`、`configType = hyprlang`、`wallpaper = hyprpaper`。选 mako 而非 swaync：P0 少一套 GTK/CSS/D-Bus 依赖面。

## 1.5 国内源：抄代码之前先把这节跑绿

### 1.5.1 实测结果（**大陆出口**：河南移动 AS24445，2026-10-07 晚复测）

| 源 | 用途 | 大陆实测 | 结论 |
|---|---|---|---|
| `https://mirrors.ustc.edu.cn/nix-channels/store` | binary cache | 200，`nix-cache-info` 与 cache.nixos.org 逐字一致；**TTFB 0.077s（最快）**；`/nix-channels/nixos-26.05/nixexprs.tar.xz` 也 200（40MB 全量约 9.6s） | **首选** |
| `https://mirror.nju.edu.cn/nix-channels/store` | binary cache | 200，内容一致；TTFB 0.095s；channel 目录含 `packages.json.br` / `options.json.br` / `git-revision` / `binary-cache-url` | **次选**（且是唯一能离线查全量选项/包名的源） |
| `https://mirror.sjtu.edu.cn/nix-channels/store` | binary cache | 200，内容一致；TTFB **0.348s —— 比 cache.nixos.org(0.283s) 还慢** | 第三路冗余，别当主用 |
| `https://cache.nixos.org` | 兜底 | 200，TTFB 0.283s（本网络没被墙） | 保留兜底 |
| `https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store` | binary cache | **403（大陆出口仍然 403）** | ❌ 不用（中文教程最常写它，别照抄） |
| `https://mirrors.zju.edu.cn/nix-channels/store` | binary cache | **404** | ❌ 无此路径 |
| `https://raw.githubusercontent.com/...` | 原始文件 | **连接失败（000）** | ❌ 大陆不可直连 |
| `https://cdn.jsdelivr.net/gh/...` | 常被当作"raw 镜像" | **301 → 跳 `raw.githubusercontent.com`**（而后者被墙） | ❌ **大陆不可用**。我上一版把它列为可用核查渠道，那是境外出口的结论，**现已纠正** |
| `https://gh-proxy.com/https://raw.githubusercontent.com/...` | 原始文件替代渠道 | 200，11,864 B（真文件） | ✅ 用它替代 jsDelivr |
| `api.github.com` / `codeload.github.com` / `github.com/.../releases.atom` | 元数据与源码 tarball | 200 / 200 / 200（本网络可直连，但地区差异大） | 只作对照，不作 P0 依赖 |
| `https://releases.nixos.org/` | 装机 ISO | 200；而 NJU/USTC/SJTU/TUNA **均无 `/nixos/` 镜像目录** | P2 的 ISO 目前无国内镜像，届时再解决 |
| `mirror.nju.edu.cn/nix-channels/nixos-26.05/nixexprs.tar.xz` | nixpkgs flake input | 200，40,048,648 B，顶层单目录 `nixos-26.05.11045.774debe7a0d1/` 含 `flake.nix` | ✅ inputs 主源 |
| 同目录 `git-revision` / `src-url` / `binary-cache-url` | 可 pin 的 rev | `774debe7a0d1b496e35677ad955a1011c6ff74f3`；`hydra.nixos.org/eval/1829736` | 精确复现用这个 full SHA |
| **端到端版本核对** | 证明国内源给的就是承诺版本 | 从该 tarball 直接解出：`pkgs/by-name/hy/hyprland/package.nix` → **0.55.4**；`pkgs/applications/window-managers/wayfire/default.nix` → **0.10.1** | ✅ 与 §1 的 D1′ 判断一致，**换源没改变结论** |
| `options.json.br` / `packages.json.br` | **离线核对全部选项名与包属性名** | 1.2MB / 9.8MB，解开得 **24,698 个选项**、**144,302 个包** | ✅ 本轮 §8 的多数 ⚠️ 靠它清零，用法见 §1.5.5 |
| `mirror.nju.edu.cn/git/nixpkgs.git` | git mirror | refs 端点 200；`nixos-26.05` SHA `018d9c44…` ≠ GitHub `2efa67fd…` | ⚠️ **滞后** → 只可显式 rev，不能吃分支名 |
| `gh-proxy.com/https://github.com/<o>/<r>/archive/…tar.gz` | HM / stylix input | home-manager 分支 tarball 200，1,410,164 B，顶层单目录含 `flake.nix`；stylix、nixos-generators、nixpkgs@SHA 均 200 | ✅ inputs 用它 |
| `ghfast.top` / `ghproxy.net` | 同类代理 | 000 / 200 | 仅备选 |
| gitee（`mirrors_nix-community/home-manager` 等） | 码云镜像 | 页面 200，git 端点 401 | ❌ 不作为 input 源 |

### 1.5.2 系统级配置（比 flake 的 `nixConfig` 更早生效，推荐）

```bash
# /etc/nix/nix.conf 追加（NixOS 上应写进 nix.nixOptions / nix.settings，见下）
sudo tee -a /etc/nix/nix.conf >/dev/null <<'EOF'
substituters = https://mirrors.ustc.edu.cn/nix-channels/store https://mirror.nju.edu.cn/nix-channels/store https://mirror.sjtu.edu.cn/nix-channels/store https://cache.nixos.org
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
experimental-features = nix-command flakes
EOF
sudo systemctl restart nix-daemon
```
在 NixOS 里等价的声明式写法（装好之后固化这条）：
```nix
nix.settings.substituters = [
  "https://mirrors.ustc.edu.cn/nix-channels/store"
  "https://mirror.nju.edu.cn/nix-channels/store"
];
nix.settings.trusted-public-keys = [
  "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
];
```
> **公钥为什么不用换**：三个 mirror 都是 `cache.nixos.org` 的原样拷贝，签名者仍是 `cache.nixos.org-1`，所以 `trusted-public-keys` 保持默认那一条即可。**别自己造 key 名**（这是配错 substituter 后最常见的"为什么都在源码构建"原因）。
> flake 里的 `nixConfig` 只在 `--accept-flake-config` 或已在 nix.conf 允许时生效——所以两处都写，系统级为准。

### 1.5.3 自检脚本（跑绿再进 §3）

```bash
# 直接列主机名，不用变量拆分（zsh 默认不对未加引号的变量做分词，bash 会 —— 这样两边都安全）
for h in mirror.nju.edu.cn mirror.sjtu.edu.cn mirrors.ustc.edu.cn; do
  printf "%-30s cache-info=" "$h"
  curl -sS --max-time 12 -o /tmp/ci -w '%{http_code} ' "https://$h/nix-channels/store/nix-cache-info"
  grep -q 'StoreDir: /nix/store' /tmp/ci && echo "内容 OK" || echo "内容异常"
done
printf "%-30s " "nixexprs.tar.xz"; curl -sSL --max-time 30 -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://mirror.nju.edu.cn/nix-channels/nixos-26.05/nixexprs.tar.xz"
printf "%-30s " "gh-proxy hm"; curl -sSL --max-time 30 -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://gh-proxy.com/https://github.com/nix-community/home-manager/archive/refs/heads/release-26.05.tar.gz"

# 真实替换测试：直接把国内 channel tarball 当 flake 取一个小包。
# 不用 'nixpkgs#hello'——那个走全局 registry（境外 GitHub），测不到你的镜像。
nix build --no-link --print-out-paths \
  "tarball+https://mirror.nju.edu.cn/nix-channels/nixos-26.05/nixexprs.tar.xz#hello" 2>&1 | tail -3
# 期望：日志出现 copying path ... from 'https://mirror.nju.edu.cn/nix-channels/store'
#       以及最后一行打印出 /nix/store/...-hello-... 的输出路径
# 若在 building hello：substituter 或 key 没生效 → 回 §1.5.2，并确认 nix-daemon 已重启
```
期望汇总：三个 mirror 全 `200 内容 OK`；`nixexprs.tar.xz` ≈ 40,000,000 B；`gh-proxy hm` 为 `200` 且体积 ≈1.4MB；最后一条 `nix build` 是 **copying** 而不是 **building**。前两条与 §1.5.1 的实测数字差距很大时（比如只有几 MB），说明你取到的是残缺/缓存页，别继续。

### 1.5.4 四条必须说清的边界

1. **本表已在大陆出口复测**（河南移动 AS24445）。上一版"我的出口不在大陆，只证明源存在"的免责已经解除；但**地区与运营商差异仍然真实存在**——你换了网络就得重跑 §1.5.3（顺序我都按实测 TTFB 排过，U 站最快、S 交最慢）。这次复测还推翻了我自己一条结论：**jsDelivr 在大陆不可用**（它 301 跳到被墙的 `raw.githubusercontent.com`）。
2. **`gh-proxy.com` 是第三方代理，属于供应链外部输入**。消解方式不是信任它，而是：**先 update 出 `flake.lock` 并检查 diff、把 lock 提交进 git**。tarball input 在 lock 里记的是 `narHash`，之后任何一次取回内容不同都会直接报错——代理只影响"第一次取回是否正确"，所以第一次 update 之后要立刻用 §3 步骤 2 的 `nix eval` 走通一遍。
3. **`nixexprs.tar.xz` 是"当前 channel 状态"，URL 本身不动**——意味着 `nix flake update` 会随时间取到不同内容。要精确复现就用 §1.5.1 表里那个 full SHA 的 rev-pinned 形式（②）。
4. **装机 ISO 的国内镜像本次未核**（P2 才需要）。届时先测 `releases.nixos.org` 是否有境内镜像，别到 P2 才发现要下 4GB。

### 1.5.5 离线核对选项名与包名（不出境外，把 §8 清空）

NixOS 每个 channel 目录都带两份 brotli 压缩的元数据，**比任何搜索引擎都权威**：
```bash
CH=https://mirror.nju.edu.cn/nix-channels/nixos-26.05
curl -sS -o options.json.br  "$CH/options.json.br"     # 1.2MB → 24,698 个选项
curl -sS -o packages.json.br "$CH/packages.json.br"    # 9.8MB → 144,302 个包属性名

# 没有 brotli CLI 也行：node 自带
node -e '
const fs=require("fs"),z=require("zlib");
const O=(JSON.parse(z.brotliDecompressSync(fs.readFileSync("options.json.br")))).options||{};
const P=(JSON.parse(z.brotliDecompressSync(fs.readFileSync("packages.json.br")))).packages;
const q=process.argv[1];
console.log("选项:", Object.keys(O).filter(k=>k.includes(q)).slice(0,20));
console.log("默认值:", JSON.stringify(O[q]?.default));
console.log("类型:", O[q]?.type);
' services.pipewire.wireplumber.enable

# 包名模糊查（例：CJK 字体到底叫什么）
node -e '
const fs=require("fs"),z=require("zlib");
const P=(JSON.parse(z.brotliDecompressSync(fs.readFileSync("packages.json.br")))).packages;
const names=(Array.isArray(P)?P.map(x=>x.attrName||x.pname||x.name):Object.keys(P));
console.log(names.filter(n=>/cjk/i.test(n)).slice(0,10));
' noto
```

**本轮就是靠它把 §8 里 5 条 ⚠️ 直接判掉的**（结论已写进正文）：

| 我曾怀疑 | 26.05 权威答案 |
|---|---|
| `services.wireplumber.enable` | **不存在**。正确是 `services.pipewire.wireplumber.enable`，而且它的默认值就是 `config.services.pipewire.enable` ——**所以你只管开 `services.pipewire.enable`，别再多写一行**（`nixos.md` 里那行已修正） |
| `i18n.inputMethod.enabled = "fcitx5"` | ✅ 合法。类型是 `null or one of "ibus","fcitx5","nabi","uim","hime","kime"`；且 `enableSupport` / `types` **在 26.05 已不存在**，别照旧教程写 |
| CJK 字体属性名 | `noto-fonts-cjk` **已没了**，现在是 `noto-fonts-cjk-sans` / `noto-fonts-cjk-serif`（emoji 用 `noto-fonts-color-emoji`） |
| `services.greetd` / `services.flatpak` / `services.power-profiles-daemon` / `programs.uwsm` | 全部存在；`services.greetd.useTextGreeter`（默认 false）与 `services.greetd.settings` 是 P2 要用的；`programs.uwsm.waylandCompositors.<name>.{binPath,comment,extraArgs}` 是 P1 uwsm 实验的入口 |
| `hardware.nvidia.*` | `open` / `modesetting.enable` / `package` / `nvidiaSettings` 都在（没有 `hardware.nvidia.enable`）；`hardware.graphics.{enable,extraPackages,...}` 也在 |
| `runst` / `multibg-wayland` | 在 144,302 个包属性里**依然查不到** → v3.2 那条错误再次被独立证实 |

---

## 2. 文件清单与完整内容

```
ferrinix/
├── flake.nix
├── assets/wallpaper.jpg           # 自己放一张
├── hosts/
│   ├── station.nix                # 只放"这台机器"的硬件/用户事实
│   └── profiles/station.nix       # ★ 唯一意图面：fnix 将来只改这个文件
├── modules/ferrinix/
│   ├── options.nix                # ferrinix.enable / _module.args 约定
│   ├── desktop/hyprland.nix       # 系统层
│   ├── theming.nix                # stylix 编排
│   └── autodetect.nix             # P0 仅占位
└── home/
    ├── hyprland.nix               # 用户层（HM）
    └── keybinds/
        ├── hyprland-default.nix
        └── omarchy-like.nix
```

### 2.1 `flake.nix`
```nix
{
  description = "Ferrinix - declarative NixOS config set";

  inputs = {
    # ★ 国内源方案（见 §1.5 的实测表）。三个层次任选，默认用 ①。
    # ① nixpkgs 走 NJU 的 NixOS channel tarball（40MB，含 flake.nix，境内直连）
    nixpkgs.url = "tarball+https://mirror.nju.edu.cn/nix-channels/nixos-26.05/nixexprs.tar.xz";
    # ② 需要按 rev 精确锁定/复现时，改用代理 tarball（rev 写死，最稳）：
    #    nixpkgs.url = "tarball+https://gh-proxy.com/https://github.com/NixOS/nixpkgs/archive/774debe7a0d1b496e35677ad955a1011c6ff74f3.tar.gz";
    # ③ NJU 也有 nixpkgs 的 git mirror，但它**滞后于 GitHub**（同一分支 SHA 不同），
    #    用之前必须显式 rev，不能吃分支名：
    #    nixpkgs.url = "git+https://mirror.nju.edu.cn/git/nixpkgs.git?rev=<full-sha>";

    home-manager = {
      url = "tarball+https://gh-proxy.com/https://github.com/nix-community/home-manager/archive/refs/heads/release-26.05.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "tarball+https://gh-proxy.com/https://github.com/danth/stylix/archive/refs/heads/release-26.05.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  # 让 `nix` 在本项目里优先从国内 binary cache 取包（几 GB 的带宽大头在这里）。
  # flake 的 nixConfig 需要一次 `--accept-flake-config` 或写进 /etc/nix/nix.conf 才生效，
  # 所以 §1.5 同时给了系统级配置法（更可靠）。
  nixConfig = {
    substituters = [
      "https://mirrors.ustc.edu.cn/nix-channels/store"   # 大陆实测最快 0.077s
      "https://mirror.nju.edu.cn/nix-channels/store"     # 0.095s，且提供离线元数据
      "https://mirror.sjtu.edu.cn/nix-channels/store"    # 0.348s，冗余位
      "https://cache.nixos.org"                          # 兜底
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    ];
  };

  outputs = { self, nixpkgs, home-manager, stylix, ... }:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      baseProfile = import ./hosts/profiles/station.nix;

      # ★ 关键设计：profile 同时注入 NixOS 层与 HM 层的 _module.args。
      #   两层的模块系统各自独立，NixOS 的 _module.args 不会传给 HM——
      #   只在一处注入会让 home/hyprland.nix 报 "attribute ferrinixProfile missing"。
      mkFerrinix =
        { override ? { }, withHome ? true }:
        lib.nixosSystem {
          inherit system;
          modules = [
            ./hosts/station.nix
            {
              _module.args.ferrinixProfile = lib.recursiveUpdate baseProfile override;
              _module.args.nixpkgsPaths = { inherit nixpkgs; };   # §12.3 用它拼 installer 模块路径
            }
            home-manager.nixosModules.home-manager
            stylix.nixosModules.stylix
            ({ ... }: {
              home-manager = lib.mkIf withHome {
                useGlobalConfig = false;
                backupFileExtension = "hm-bak";
                users.alice = {
                  imports = [ ./home/hyprland.nix ];
                  _module.args.ferrinixProfile = lib.recursiveUpdate baseProfile override;
                };
              };
            })
          ];
        };
    in
    {
      nixosConfigurations = {
        # 主力机
        station = mkFerrinix { };

        # "全关"对照机：证明一键退回纯净 NixOS（CI 断言用）
        off = mkFerrinix {
          override = { desktop.compositor = "none"; theming.enable = false; };
          withHome = false;
        };
      };

      nixosConfigurations.installer = lib.nixosSystem {
        inherit system;
        modules = [
          ./iso/installer.nix
          { _module.args.nixpkgsPaths = { inherit nixpkgs; }; }
        ];
      };

      packages.${system} = {
        default = self.nixosConfigurations.station.config.system.build.toplevel;
        iso = self.nixosConfigurations.installer.config.system.build.isoImage;   # system.build.isoImage 由 iso-image.nix 提供
      };
    };
}
```

### 2.2 `hosts/profiles/station.nix` —— 唯一意图面
```nix
{
  # 这不是 NixOS option，是普通 attrset：fnix 写回时没有类型/优先级陷阱
  hostname = "station";
  timezone = "Asia/Shanghai";
  locale = "zh_CN.UTF-8";

  desktop = {
    compositor = "hyprland";        # "hyprland" | "wayfire" | "sway" | "none"
    keymap = "omarchy-like";        # 对应 home/keybinds/<name>.nix
    configType = "hyprlang";        # ★ 必须显式：HM 默认随 home.stateVersion 漂到 "lua"
    notifications = "mako";         # "mako" | "swaync" | "none"
    launcher = "fuzzel";            # "fuzzel" | "anyrun" | "none"
  };

  theming = {
    enable = true;
    wallpaper = ../../assets/wallpaper.jpg;   # 相对**本文件**（在 hosts/profiles/），不是相对 flake 根
    scheme = "gruvbox-dark-hard";             # pkgs.base16-schemes 里的主题名
  };

  # 声明式装包入口：`ferrinix install <pkg>` 就是往这里加一行
  apps = [ "firefox" "git" "curl" "helix" ];
}
```
> ⚠️ **相对路径的基准是声明它的文件**：profile 在 `hosts/profiles/`，所以 assets 是 `../../assets/…`；而 `./hosts/station.nix` 里引同一张图是 `../assets/…`。这是照抄时最容易踩的一类错（报的是路径 not found，不是配置错，容易被误判成上游问题）。

### 2.3 `hosts/station.nix`
```nix
{ lib, config, pkgs, ferrinixProfile, ... }:
{
  imports = [
    ../modules/ferrinix/options.nix
    ../modules/ferrinix/desktop/hyprland.nix
    ../modules/ferrinix/theming.nix
    ../modules/ferrinix/autodetect.nix
  ];

  networking.hostName = ferrinixProfile.hostname;
  networking.networkmanager.enable = true;
  time.timeZone = ferrinixProfile.timezone;
  i18n.defaultLocale = ferrinixProfile.locale;

  # ⚠️ 硬件相关：按 nixos-generate-config 的输出改（GRUB 机器删掉这两行 systemd-boot）
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # 音频：Wayland 桌面硬依赖
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };

  # 中文输入
  i18n.inputMethod.enabled = "fcitx5";

  # GTK 主题要靠 dconf 才被应用读到；Stylix 会写 GTK 主题
  programs.dconf.enable = true;

  users.users.alice = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
    initialPassword = "changeme";            # ★ 装完立刻 `passwd`，见 §3 步骤 5
  };

  environment.systemPackages = with pkgs; [ git curl neovim fastfetch ];

  # 字体（属性名已在 26.05 包库核对：noto-fonts-cjk 已改名）
  fonts.packages = with pkgs; [
    noto-fonts noto-fonts-cjk-sans noto-fonts-cjk-serif noto-fonts-color-emoji
  ];

  # 注意：只写 services.pipewire.enable 就够——
  # services.pipewire.wireplumber.enable 的默认值就是 config.services.pipewire.enable，
  # 而 26.05 里根本没有 services.wireplumber 这个命名空间。

  nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 14d"; };
  nix.settings.auto-optimise-store = true;

  system.stateVersion = "26.05";
}
```
> 说明：**不**在这里写 `programs.hyprland.*`——那些属于 `modules/ferrinix/desktop/hyprland.nix`，由 profile 的 `compositor` 决定。主机文件只放"这台机器的硬件与账号事实"。

### 2.4 `modules/ferrinix/options.nix`
```nix
{ lib, ... }:
{
  options.ferrinix.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Ferrinix 总开关：false 时所有 ferrinix.* opinion 失效。";
  };

  options.ferrinix.desktop.live = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "live ISO 模式：会话件装到系统层，且不依赖 Home Manager（见 §12.3）。";
  };
}
```

### 2.5 `modules/ferrinix/desktop/hyprland.nix` —— 系统层
```nix
{ lib, pkgs, ferrinixProfile, config, ... }:
let
  on = ferrinixProfile.desktop.compositor == "hyprland" && config.ferrinix.enable;
in
{
  config = lib.mkIf on {
    programs.hyprland = {
      enable = true;
      xwayland.enable = true;          # 默认即 true；写出来是为了"物化可见"
      withUWSM = false;                # §1 决策：P0 用 start-hyprland
      # package 保持默认 pkgs.hyprland（26.05 = 0.55.4）
      # portalPackage 保持默认 xdg-desktop-portal-hyprland
      # systemd.setPath.enable 保持默认（0.55.4 上为 false，别开）
    };

    # 上游 module 已自动做，重复写只会制造冲突，不要碰：
    #   environment.systemPackages = [ package ]
    #   environment.pathsToLink = [ "/share/hypr" ]（lua stub）
    #   security.wrappers.Hyprland（cap_sys_nice+ep）
    #   xdg.portal.{enable, extraPortals=[xdph], configPackages}
    #   services.displayManager.sessionPackages = [ package ]（DM 能列出 Hyprland 会话）

    programs.hyprlock.enable = true;   # 锁屏。闲置触发锁定用 services.hypridle（P1，见 §7 第 2 条）

    # live ISO：没有 HM，所以会话件必须放系统层（§12.3 依赖这一段）
    # 单个赋值搞定：同一个 attrset 里重复写同名键是 Nix 解析错误（不是合并冲突）
    environment.systemPackages = with pkgs; [
      hyprpicker hyprshot wayshot satty wf-recorder
      cliphist wl-clipboard xdg-user-dirs
    ]
    ++ lib.optionals config.ferrinix.desktop.live [ waybar fuzzel mako hyprpaper foot ]
    ++ map (n: pkgs.${n} or (builtins.throw "ferrinix: 包名不存在: ${n}")) ferrinixProfile.apps;
  };
}
```
> 常规安装里 `waybar / fuzzel / mako / hyprpaper / foot` **不走这里**——它们是用户会话件，归 HM（§2.7）；只有 `ferrinix.desktop.live = true`（live ISO，没有 HM）才把它们放进系统层。这条分界也是 §12.3 里 live 与目标系统行为差异的根源，别在两边同时配。
> `pkgs.${n} or throw` 是刻意兜底：fnix 写错包名时要看到人话，不是 `attribute 'nonexistent' missing` 堆栈。

### 2.6 `modules/ferrinix/theming.nix`
```nix
{ lib, config, pkgs, ferrinixProfile, ... }:
let p = ferrinixProfile;
in
{
  config = lib.mkIf (p.theming.enable && config.ferrinix.enable) {
    stylix = {
      image = p.theming.wallpaper;
      base16Scheme = "${pkgs.base16-schemes}/share/themes/${p.theming.scheme}.yaml";
      targets = {
        waybar.enable = true;
        hyprland.enable = true;    # 写 decoration.shadow.color / general.col.*_border /
                                   # group.col.border_* / group.groupbar.* / misc.background_color
        mako.enable = (p.desktop.notifications == "mako");
        fuzzel.enable = (p.desktop.launcher == "fuzzel");
        hyprpaper.enable = true;   # 联动 services.hyprpaper + misc.disable_hyprland_logo
        hyprlock.enable = true;
        foot.enable = true;
        gtk.enable = true;
        fcitx5.enable = true;
      };
      # polarity / opacity 等顶层选项名不在本文档写死（§8 项 3）；默认值不影响跑通
    };
  };
}
```
> 只开这些 target 是因为**对应的程序在 §2.7 里真的启用了**。target 开着而程序没装，等于配置落到没人读的地方——这正是 v3.3 修过的同类错误，别在新栈上重犯。

### 2.7 `home/hyprland.nix` —— 用户层
```nix
{ lib, config, pkgs, ferrinixProfile, ... }:
let
  p = ferrinixProfile;
  on = p.desktop.compositor == "hyprland";
  preset = import ./keybinds/${p.desktop.keymap}.nix { inherit lib pkgs; };
in
{
  config = lib.mkIf on {
    home.stateVersion = "26.05";

    wayland.windowManager.hyprland = {
      enable = true;
      package = null;                      # 系统层已装；HM 用 mkIf (package != null) 守卫，安全
      configType = p.desktop.configType;   # ★ 显式 pin，见 §2.2
      settings = preset;                   # 一个 col.* 都不写，颜色全归 Stylix
      systemd.enable = true;               # hyprland-session.target + dbus-activation-env
      # 不设 plugins：上游模块自己会 plugins = lib.optional wf-shell...，用户层再传会重复
    };

    programs.waybar.enable = true;
    programs.foot.enable = true;
    programs.fuzzel.enable = p.desktop.launcher == "fuzzel";
    services.mako.enable = p.desktop.notifications == "mako";
    services.hyprpaper.enable = lib.mkDefault true;   # Stylix 也会开它；mkDefault 让 profile 可推翻

    # 常驻进程优先 systemd（有 Restart / 退出清理 / 可观测性），而不是 exec-once。
    # exec-once 在 settings 里确实能写（类型递归），但它没有重启策略，doctor 也难覆盖。
    systemd.user.services.cliphist-store-text = {
      Unit.Description = "cliphist: watch CLIPBOARD (text)";
      Service.ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --type text --watch ${pkgs.cliphist}/bin/cliphist store";
      Service.Restart = "on-failure";
      Install.WantedBy = [ "hyprland-session.target" ];
    };
    systemd.user.services.wlsunset = {
      Unit.Description = "色温随日落变化";
      Service.ExecStart = "${pkgs.wlsunset}/bin/wlsunset -l 30.0 -L 120.0";   # ⚠️ 换成你的经纬度
      Service.Restart = "on-failure";
      Install.WantedBy = [ "hyprland-session.target" ];
    };

    home.packages = with pkgs; [
      foot fuzzel waybar mako hyprpaper wlsunset
    ];
  };
}
```
> ⚠️ `config.ferrinix.enable` **故意不在这里出现**：`ferrinix.enable` 是 NixOS 层的 option，HM 求值域里没有它，写了就是 `undefined variable 'ferrinix'` 式报错。总开关想跨层生效，得把值放进 `ferrinixProfile`（它是两层共享的唯一事实面）。

### 2.8 `home/keybinds/hyprland-default.nix`
```nix
{ lib, pkgs, ... }:
{
  general = {
    gaps_in = 5;
    gaps_out = 10;
    borders = true;
    layout = "dwindle";
  };

  decoration = {
    rounding = 10;
    blur.enabled = true;
    animate_windows = true;
  };

  input = {
    kb_layout = "us";
    follow_mouse = 1;
    repeat_rate = 25;
    repeat_delay = 600;
  };

  animations.enabled = true;

  # 不用 $mainMod 变量：settings 是 attrset，生成的行序由 key 排序决定，
  # 变量定义与使用的前后顺序不可依赖（hyprlang 要求变量在使用前定义）。
  bind = [
    "SUPER, RETURN, exec, foot"
    "SUPER, D, exec, fuzzel"
    "SUPER, Q, killactive,"
    "SUPER SHIFT, Q, exit,"
    "SUPER CONTROL, L, exec, hyprlock"
    "SUPER, LEFT, movefocus, l"
    "SUPER, RIGHT, movefocus, r"
    "SUPER, U, movefocus, u"
    "SUPER, I, movefocus, d"
    "SUPER, 1, workspace, 1"
    "SUPER, 2, workspace, 2"
    "SUPER, 3, workspace, 3"
    "SUPER SHIFT, 1, movetoworkspace, 1"
    "SUPER TAB, workspace, +1"
  ];

  binde = [
    "SUPER CONTROL, RIGHT, resizeactive, 10 0"
    "SUPER CONTROL, LEFT, resizeactive, -10 0"
    "SUPER CONTROL, U, resizeactive, 0 10"
    "SUPER CONTROL, I, resizeactive, 0 -10"
  ];

  bindm = [
    "SUPER, mouse2, M, movewindow"
    "SUPER, mouse3, R, resizewindow"
  ];
}
```
```nix
# home/keybinds/omarchy-like.nix —— 只写与 default 的差异
{ lib, pkgs, ... }:
let base = import ./hyprland-default.nix { inherit lib pkgs; };
in
lib.recursiveUpdate base {
  general.gaps_out = 14;
  bind = base.bind ++ [
    "SUPER, W, togglesplit,"
    "SUPER, F, fullscreen,"
    "SUPER SHIFT, RETURN, togglesplit,"
  ];
}
```
> ⚠️ 这些关键字（`rounding`、`blur.enabled`、`animate_windows`、`follow_mouse`、`repeat_rate`、`togglesplit`、`movetoworkspace`、`resizeactive`、`killactive`）是 Hyprland 长期稳定的那批，但**上游会搬选项**（0.55.0 就把 `misc:vfr` 挪进 `debug:`）。§3 步骤 6 逐条 `hyprctl getoption` 验；不认得的键先删，别硬留。
> **不要**在这里写 `animations.animation = [ "window,1,7,..." ]` 之类的曲线串：曲线名与格式随版本变，抄错会静默不生效。要看当前值用 `hyprctl getoption animations:animation -j`。

### 2.9 `modules/ferrinix/autodetect.nix`（P0 占位）
```nix
{ lib, config, ... }:
{
  config = lib.mkIf config.ferrinix.enable {
    # P0 不做自动推导。P1 起由 facter crate 解析 nixos-facter 的 hw.json，
    # 结论物化成 host 文件里的显式行（可读、可改、可推翻）。
    environment.etc."ferrinix/autodetect.enabled".text = "false\n";
  };
}
```

---

## 3. P0 落地顺序（命令 + 期望）

```bash
# 0) 可回退的环境里做：**先走 §11 的虚机路线（P0a）**，七条验收全绿才允许碰真机
#    先按 §1.5.2 配好 substituter，再跑 §1.5.3 的自检脚本
mkdir -p ferrinix/{assets,hosts/profiles,modules/ferrinix/desktop,home/keybinds}
cd ferrinix && git init -q && cp 任意.jpg assets/wallpaper.jpg

# 1) 按 §2 写文件，然后生成 lock（没有 flake.lock，"版本锁定"是空话）
nix flake update                       # 期望：生成 flake.lock；三个 input 各自带 narHash/rev
grep -o '"rev": "[0-9a-f]\{7,\}"' flake.lock | head -3   # 记进 commit message，方便日后追溯
nix flake metadata | head -20
git add -A && git commit -q -m "P0: flake + 国内源（NJU/SJTU/USTC mirror）"
```
> ⚠️ 因为 `nixexprs.tar.xz` 这类 URL 本身不变而内容会推进，**第一次 `nix flake update` 之后立刻 commit `flake.lock`**；此后任何机器 checkout 这个 commit 都会取到同一份 narHash。要"锁版本"就得先有 lock，这是 §1.5.4 第 3 条的实际含义。

```bash
# 2) 先只做 eval（最快暴露拼错的 option 名，且不构建任何东西）
nix eval .#nixosConfigurations.station.config.networking.hostName    # 期望 "station"
nix eval .#nixosConfigurations.station.config.programs.hyprland.enable   # 期望 true
nix eval .#nixosConfigurations.off.config.programs.hyprland.enable       # 期望 false ← 全关断言
nix eval .#nixosConfigurations.off.config.stylix.enable                   # 期望 false

# 3) 版本口径（这条决定 §1 的 D1′ 是否成立）
nix eval .#nixosConfigurations.station.config.programs.hyprland.package.version
#    期望 0.55.4；若 <0.55.0 → ICC/HDR 叙述作废，回到 §1 重议

# 4) 补硬件行（引导器 / 文件系统 / 内核模块）
sudo nixos-generate-config            # ⚠️ 它会写 /etc/nixos/{configuration,hardware-configuration}.nix
cat /tmp/nixos-config/hardware-configuration.nix 2>/dev/null || cat /etc/nixos/hardware-configuration.nix
#    → 把需要的行手工并入 hosts/station.nix；**不要**把 configuration.nix 覆盖回 flake

# 5) 构建 + 干跑 + 切换
nix build .#packages.x86_64-linux.default --print-build-logs
sudo nixos-rebuild switch --flake .#station --dry-activate
sudo nixos-rebuild switch --flake .#station
sudo passwd alice                       # initialPassword 只活在第一次登录前

# 6) 进会话 + 逐条自检
start-hyprland
#   SUPER+RETURN 出 foot；SUPER+D 出 fuzzel；SUPER+CTRL+L 锁屏
hyprctl version | head -3
hyprctl getoption general:gaps_out      # omarchy-like 生效 → 期望 14
hyprctl getoption decoration:rounding   # 期望 10
hyprctl getoption animations:enabled    # 期望 1
hyprctl monitors all
hyprctl devices | head -20
head -30 ~/.config/hypr/hyprland.conf   # 期望看到 Stylix 写的 col.* 行
systemctl --user --no-pager status hyprland-session.target | head -8
systemctl --user is-active cliphist-store-text wlsunset mako waybar hyprpaper
loginctl show-session "$(loginctl | awk 'NR==2{print $1}')" -p Type   # 期望 Type=wayland
```

**P0 完成定义（六条全绿才算过）**
- [ ] 步骤 2 四条 eval 结果如上，尤其 `off` 机 `programs.hyprland.enable == false`
- [ ] `--dry-activate` 通过后才 `switch`，且 `switch` 成功
- [ ] 进桌面后 §3 步骤 6 的三条 `getoption` 与 profile 值一致
- [ ] 改 `profiles/station.nix` 的 `scheme` → rebuild → 边框/waybar/mako/foot **全栈换色**（证明 Stylix 通路真通）
- [ ] 改 `compositor = "none"` → eval 通过、系统里无 hyprland（`nix eval` 断言）
- [ ] 一次 `nix flake update` 前后的 `…hyprland.package.version` 差被记录进仓库（这就是 doctor/搬迁表要保护的场景）
- [ ] §1.5.3 自检全绿，且最后那条 `nix build "tarball+…/nixexprs.tar.xz#hello"` 表现为 **copying from mirror** 而非 building——否则后面每次构建都在从境外拉包，"15 分钟"无从谈起

---

## 4. 回滚与故障恢复（先演练一次）

```bash
# 系统代际
sudo nixos-rebuild list --generations          # 或 nix-env --list-generations -p /run/current-system
sudo nixos-rebuild switch --flake .#station --rollback

# HM 代际（配置在 HM 层，只回系统 = 没回）
home-manager generations                       # ⚠️ 若你的 HM 版本用 --generation list，见 §8 项 5
home-manager switch --flake .#station          # 注意：HM 也吃 flake，回滚时同样只回一代
sudo nixos-rebuild switch --flake .#station    # 通常一起切，两条都跑

# 起不来：引导器里选上一代 generation；或
sudo nixos-rebuild switch --profile /nix/var/nix/profiles/system-<N>-link

# 触发式演练（P0 必做）：把 apps 里 "firefox" 改成 "firefox2" → §2.5 的 throw 应给出
#   "ferrinix: 包名不存在: firefox2" → 改回 → eval 通过
```

---

## 5. CI（`.github/workflows/ci.yml`）

```yaml
name: ci
on: [push, pull_request]
jobs:
  eval:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: cachix/install-nix-action@v30
      - run: nix flake check --no-build
      - run: |
          test "$(nix eval --raw .#nixosConfigurations.off.config.programs.hyprland.enable)" = "false"
          echo "全关断言 OK"
      - run: nix build --print-build-logs .#nixosConfigurations.station.config.system.build.toplevel
```
> ⚠️ action 版本号与 `--no-build` 支持情况按 CI 实际报错调整（可退化为 `nix flake check --keep-going`）。CI 里**不要**跑 `nixos-rebuild switch`（无 systemd/无真引导）。

---

## 6. 照抄时最容易踩的 13 个坑（本方案已内置规避）

| # | 坑 | 规避位置 |
|---|---|---|
| 1 | NixOS 的 `_module.args` **不会**传给 HM 层 | §2.1 两层各注入一次 |
| 2 | HM `configType` 默认随 `home.stateVersion` 漂到 `lua`，Stylix 跟着换分支 | §2.2/§2.7 显式 pin |
| 3 | 颜色被 Stylix 与预设双写；wayfire 那套 `\#RRGGBBAA` 语法在 Hyprland 无效（这里用 `rgb()`） | 预设里零 `col.*`（§2.8 注释） |
| 4 | 系统层与用户层各装一份 hyprland | §2.7 `package = null` |
| 5 | 用户层再传 `plugins` → 上游会自己追加，产生重复包 | §2.7 注释明确不设 |
| 6 | 在 HM 模块里引用 NixOS 层 option（`config.ferrinix.enable`） | §2.7 末尾说明 |
| 7 | `systemd.setPath.enable` 被"顺手打开" | §2.5 注释：0.55.4 上保持默认 false |
| 8 | profile 写错包名 → 不可读堆栈 | §2.5 `pkgs.${n} or throw` |
| 9 | 只回滚系统、HM 留在新代际 | §4 两条都要跑 |
| 10 | 唯一主力机上首次就 switch | §3 步骤 0 + 步骤 5 先 `--dry-activate` |
| 11 | 多写一行 `services.wireplumber.enable`（**26.05 无此选项**，且 pipewire 本来就会带上它） | §2.3 只写 `services.pipewire.enable`；见 §8 项 3 |
| 12 | 把 `jsDelivr` 当可用 raw 镜像（大陆 301 → 被墙的 raw.githubusercontent） | §1.5.1 已标注；查文件改用 `gh-proxy.com/https://raw.githubusercontent.com/...` |
| 13 | 用 `nix build 'nixpkgs#…'` / `nix search nixpkgs …` 验证镜像（其实走全局 registry 的境外 GitHub） | §1.5.3 / §8 全部改成显式国内 URL |

---

## 7. 与 `nixos.md` v3.4 的两处偏差（本文档为准，设计文档已同步修正）

1. **`exec-once` 并非不可表达**：v3.3 为 wayfire 档写的"上游 `settings` 只支持'段→键'两层"，说的是 wayfire 模块的 `attrsOf (attrsOf primitive)`。**这个限制不适用于 hyprland 档**：HM 的 `settings` 类型是递归的 `nullOr (oneOf [bool int float str path (attrsOf …) (listOf …)])`，顶层键（`exec-once`、`"$mainMod"`）都能写。本文改用 systemd 的理由是**运维性**（重启策略、可观测、doctor 覆盖面），不是类型限制。
2. **`services.hypridle`（NixOS 侧模块在 `nixos/modules/services/wayland/hypridle.nix`）**，不是 `programs.hypridle`；且 P0 先**不启用**它——`services.hypridle` 需要自己的 config 才有动作，空配置下"启用了但什么都不做"最容易误导排障。P1 连同 `programs.hyprlock` 的配置一起配。

---

## 8. 确认清单（第 1 轮已把"可离线核"的全部核完；剩下的必须真机）

| # | 项目 | 状态 | 结论 / 命令 |
|---|---|---|---|
| 1 | `stylix.nixosModules.stylix` / `home-manager.nixosModules.home-manager` 输出名 | 🟡 待真机 | `nix eval .#nixosConfigurations.station.config.stylix.enable`；写错时 Nix 会把键名直接报出来 |
| 2 | `programs.hyprland.withUWSM` 存在与默认值 | ✅ 已核（26.05 options.json） | 存在，默认 `false`；`xwayland.enable` 默认 `true`；`systemd.setPath.enable` 默认 = `lib.versionOlder cfg.package.version "0.41.2"`（0.55.4 ⇒ false，别开） |
| 3 | `services.pipewire.*` 与 wireplumber | ✅ 已核 | 有 `enable / alsa.enable / pulse.enable / jack.enable / socketActivation / configPackages`；**`services.wireplumber` 不存在**，正确是 `services.pipewire.wireplumber.enable`，其默认即 `config.services.pipewire.enable` ⇒ **只需写 `services.pipewire.enable = true;`** |
| 4 | `i18n.inputMethod.enabled = "fcitx5"` | ✅ 已核 | 类型 `null or one of "ibus","fcitx5","nabi","uim","hime","kime"`；`enableSupport` / `types` 在 26.05 **已不存在**，旧教程的写法别抄 |
| 5 | CJK / emoji 字体属性名 | ✅ 已核 | `noto-fonts-cjk` 已没了 ⇒ 用 `noto-fonts-cjk-sans`、`noto-fonts-cjk-serif`、`noto-fonts-color-emoji` |
| 6 | `services.greetd` / `services.flatpak` / `services.power-profiles-daemon` / `programs.uwsm` | ✅ 已核 | 都存在；P2 用 `services.greetd.{enable,settings,useTextGreeter}`；P1 的 uwsm 实验入口是 `programs.uwsm.waylandCompositors.<name>.{binPath,comment,extraArgs}` |
| 7 | `hardware.nvidia.*` / `hardware.graphics.*` | ✅ 已核 | `hardware.nvidia.{open,modesetting.enable,package,nvidiaSettings}`、`hardware.graphics.{enable,enable32Bit,extraPackages,extraPackages32}` 均在；**没有** `hardware.nvidia.enable` |
| 8 | `users.users.<name>.initialPassword`、`networking.networkmanager.enable`、`programs.dconf.enable`、`security.rtkit.enable`、`boot.loader.systemd-boot.enable`、`nix.settings.substituters` | ✅ 已核 | 全部存在，`initialPassword` 默认 `null`（我用的正是它，不是 hashedPassword） |
| 9 | `runst` / `multibg-wayland` 确实不在包里 | ✅ 已核 | 在 144,302 个包属性名中查不到 ⇒ v3.2 的错误独立复现 |
| 10 | HM 侧模块名 `services.hyprpaper` / `programs.waybar` / `programs.fuzzel` / `services.mako` | 🟡 待真机 | `nix eval .#nixosConfigurations.station.config.home-manager.users.alice.services.hyprpaper.enable`（HM 的选项库不在 nixpkgs channel 里，只能真机查） |
| 11 | hyprlang 关键字是否被当前 hyprland 认得 | 🟡 待真机 | §3 步骤 6 的 `hyprctl getoption` 三连 + `decoration:blur:enabled`；不认得的从 §2.8 删并记进 `migrate-table` |
| 12 | `home-manager` 代际子命令形态 | 🟡 待真机 | `home-manager --help \| grep -i gener`；兜底用 `/nix/var/nix/profiles/per-user/alice/home-manager` |
| 13 | 你所在网络到各 mirror 的链路质量 | 🟡 待真机（本表为河南移动实测） | 重跑 §1.5.3；按 TTFB 重排 substituters 顺序 |
| 14 | `gh-proxy.com` 是否可达 | 🟡 待真机 | 本文那行 `curl -sSL -o /dev/null -w '%{http_code} %{size_download}\n' …home-manager…tar.gz`；不通就换 `ghproxy.net` 或保留 `github:` + token |
| 15 | 机器是否 EFI | 🟡 待真机 | `ls /sys/firmware/efi`；非 EFI 改 GRUB |
| 16 | `appimage-run` 包（P1 的 binfmt 要用） | ✅ 已核 | 包属性名 `appimage-run` 存在于 26.05；但 `boot.binfmt.registrations.<name>` 的字段名仍需 `nixos-option -a boot.binfmt` 确认 |

---

## 9. 证据链（本轮源码核对，别处可复核）

| 断言 | 来源 |
|---|---|
| nixpkgs hyprland：`nixos-26.05` = **0.55.4**、master = **0.56.2**（Arch 0.56.2-4） | `pkgs/by-name/hy/hyprland/package.nix` @ 两个 ref |
| 0.55.0(2026-05-09) 引入 `render/cm: add ICC profile pipeline`(#13626)、`renderer: handle HDR -> SDR with cm_auto_hdr`(#13823)；同版本自陈 `misc:vfr → debug:` | `github.com/hyprwm/Hyprland/releases.atom` 正文 |
| 0.56.0 仍在修 `blur clipping with HDR`、`output/icc VCGT resampling` | 同上 |
| `programs.hyprland` module 会设 `systemPackages`、`pathsToLink=["/share/hypr"]`、`security.wrappers.Hyprland`(cap_sys_nice)、`xdg.portal{enable,extraPortals=[xdph],configPackages}`、`services.displayManager.sessionPackages`；`withUWSM → programs.uwsm.enable`；`import ./wayland-session.nix { enableWlrPortal = false; }` | `nixos/modules/programs/wayland/hyprland.nix` @ nixos-26.05 |
| 该 module 已移除选项 `programs.hyprland.xwayland.hidpi`、`enableNvidiaPatches`（"Nvidia patches are no longer needed"） | 同上 `mkRemovedOptionModule` |
| `programs.uwsm` 存在（`nixos/modules/programs/wayland/uwsm.nix`），**硬设** `services.dbus.implementation = "broker"`，并注入 desktopEntries 到 `sessionPackages` | 该文件 42/130–143 行 |
| 手册原文：`start-hyprland` 起会话、生成 `~/.config/hypr/hyprland.conf`；`systemd.setPath.enable` 默认只对 `<0.41.2` 打开 | NixOS options 手册 `programs.hyprland.*` |
| HM `configType` = `enum ["hyprlang" "lua"]`，默认由 `mkStateVersionOptionDefault { since = "26.05"; legacy = "hyprlang"; current = "lua" }` | `home-manager/modules/services/window-managers/hyprland/default.nix` |
| HM hyprland `settings` 类型为**递归** `nullOr (oneOf [bool int float str path (attrsOf …) (listOf …)])` 的 freeform attrs | 同上 |
| HM 旧路径 `…/hyprland.nix` 只剩 `imports = [ ./hyprland ];` 兼容 shim（PR #7304，为 hyprnix 保留） | 该文件 |
| Stylix hyprland target 写 `decoration.shadow.color`、`general.col.active_border/inactive_border`、`group.col.border_*`、`group.groupbar.*`、`misc.background_color`，并按 `configType` 在 `settings.<段>` / `settings.config.<段>` 间切换；联动 `services.hyprpaper` 与 `misc.disable_hyprland_logo` | `danth/stylix/modules/hyprland/hm.nix` @ release-26.05 |
| Stylix target 命名空间 `stylix.targets.<name>.enable`；`useWallpaper → image.enable`(sinceRelease 2605)；共 109 个 target（含 `hyprland hyprpaper hyprlock swaync waybar mako fuzzel foot fcitx5 gtk nushell starship helix`；**无 niri**） | `modules/` 目录清单 + `modules/wayfire/hm.nix` |
| NixOS 模块路径与命名空间：`services.hypridle`（`services/wayland/hypridle.nix`）、`services.pipewire{enable,alsa,pulse,jack}`、`services.flatpak`、`services.greetd`、`i18n.inputMethod{enabled,package}`、`programs.hyprlock{enable,package}`、`programs.dconf.enable`、`hardware.nvidia.{open,modesetting.enable}`、`hardware.graphics.*` | `nixos/modules/module-list.nix` @ nixos-26.05 + 各模块源码 |
| 包存在性（by-name 均 200）：`hyprland hyprpaper hypridle hyprpicker hyprshot hyprcursor hyprlang hyprutils hyprgraphics waybar fuzzel anyrun swaynotificationcenter(0.12.6) mako dunst fnott wayshot(1.6.0) satty wf-recorder grim slurp cliphist wl-clipboard xdg-user-dirs wlsunset pipewire wireplumber fcitx5 nixos-facter base16-schemes sway swayidle swaylock waylock wlogout foot`；不存在：`runst multibg-wayland` | `pkgs/by-name/**/package.nix` 探测 |
| 核查渠道 | **大陆出口实测**：`raw.githubusercontent.com` 000（不可用）、`cdn.jsdelivr.net` 301 跳到前者（⇒ 不可用）、`repology.org` 不可达；可用的是 `api.github.com`(200)、`github.com/.../releases.atom`(200)、`gh-proxy.com/https://raw.githubusercontent.com/...`(200)、`mirror.nju.edu.cn` 的 channel 元数据 |
| **26.05 权威选项库 / 包库**（本轮新增，§8 因此从 13 条 ⚠️ 降到 6 条待真机） | NJU channel 的 `options.json.br`（1.2MB → **24,698** 个选项）与 `packages.json.br`（9.8MB → **144,302** 个包属性名），node `zlib.brotliDecompressSync` 解压。据此确认：`services.pipewire.wireplumber.enable` 默认 = `config.services.pipewire.enable`；`i18n.inputMethod.enabled` 枚举含 `fcitx5` 且 `enableSupport/types` 已消失；`noto-fonts-cjk` ⇒ `noto-fonts-cjk-sans/serif`；`appimage-run`/`uwsm`/`swaynotificationcenter`/`base16-schemes`/`hello` 均存在；`runst`/`multibg-wayland` 确实不存在；`programs.hyprland.*` 与 `users.users.<name>.initialPassword` 等本文用到的每个选项名逐条命中 |
| **live ISO 账号与优先级（读源码闭合）** | `profiles/installation-device.nix`：`users.users.nixos`、`users.users.root.initialHashedPassword = ""`、`services.getty.autologinUser = "nixos"`、`services.getty.helpLine`、`networking.networkmanager.enable`、`networking.firewall.logRefusedConnections = mkDefault false`；`installation-cd-base.nix`：`hardware.enableAllHardware`、`console.packages += terminus_font`、`boot.loader.grub.memtest86.enable`、`isoImage.{makeEfiBootable,makeUsbBootable}`、`lib.mkImageMediaOverride` 重置 `swapDevices/fileSystems/boot.initrd.luks.devices`、`boot.postBootCommands` 支持 `live.nixos.passwd=`；`installation-cd-minimal.nix`：`documentation.{man,doc}.enable = mkOverride 500 true`、`fonts.fontconfig.enable = mkOverride 500 false`、`isoImage.edition = mkOverride 500 "minimal"`。选项库另确认：`system.nixos.release` 有 / `system.nixos.version` 无、`boot.loader.systemd-boot.editor` 有、`environment.etc.<name>.text` 有、`boot.initrd.luks.devices.<name>.{device,header,fallbackToPassword,allowDiscards,crypttabExtraOpts,fido2.*,gpgCard.*}` 有 |
| **大陆链路质量**（河南移动 AS24445） | TTFB：USTC 0.077s < NJU 0.095s < cache.nixos.org 0.283s < SJTU 0.348s；TUNA 403、ZJU 404 在大陆出口同样成立；USTC 也镜像 `nixexprs.tar.xz`（40MB 约 9.6s） |
| **国内 mirror 可用性**（2026-10-07 实测） | `nix-cache-info` 对 `mirror.nju.edu.cn` / `mirror.sjtu.edu.cn` / `mirrors.ustc.edu.cn` 三者均 200 且内容与 `cache.nixos.org` 逐字相同（`StoreDir: /nix/store`、`WantMassQuery: 1`、`Priority: 40`）；TUNA 同路径 **403**、ZJU **404** |
| **国内 channel 源内容与版本** | `mirror.nju.edu.cn/nix-channels/nixos-26.05/nixexprs.tar.xz` → 200 / 40,048,648 B / 90,042 条目；解出 `pkgs/by-name/hy/hyprland/package.nix` = **0.55.4**、`pkgs/applications/window-managers/wayfire/default.nix` = **0.10.1**；同目录 `git-revision` = `774debe7a0d1b496e35677ad955a1011c6ff74f3`，`binary-cache-url` 自指该 store mirror |
| **NJU git mirror 滞后** | 两端 `info/refs?service=git-upload-pack` 对比：GitHub `refs/heads/nixos-26.05` = `2efa67fd26b6df417c33e4603185c701f260dd83`，NJU = `018d9c44b597691ab166ccbb8a05f14399f68a19`（同分支不同 SHA）；NJU 未镜像 home-manager/stylix/nixos-hardware（404） |
| **GitHub 代理兜底形态** | `gh-proxy.com` 对 `raw.githubusercontent.com` 与 `github.com/.../archive/...tar.gz` 均 200；home-manager 分支 tarball = 1,410,164 B，`tar tzf` 显示顶层单目录且含 `flake.nix`（→ `tarball+` input 形态成立）；`ghfast.top` 本次 000 |

---

## 10. review 记录（26 轮 · 每轮换了什么视角、改掉了什么）

| 轮 | 视角 | 发现的问题 | 处理 |
|---|---|---|---|
| 1 | **模块系统能否求值** | ① profile 只注入 NixOS 层，HM 层拿不到 `ferrinixProfile`（必然报错）；② `off` 机没传 `inputs` 而 host 文件请求它；③ HM 模块引用 NixOS 层 option `config.ferrinix.enable` | 改成 §2.1 双层注入、host 不再请求 `inputs`、§2.7 去掉跨层 option 引用（并写成坑 #1/#6） |
| 2 | **发明出来的标识符** | ① 系统层 `programs.waybar.enable` 不存在（waybar 只有 HM 模块）；② `programs.hypridle` 实际是 `services.hypridle`；③ CI 里 `extra_nix_config = "accept-insecure-prefetch-tarballs"` 是我编的 | ① 移到 §2.7；② §7 记录并 P0 不启用；③ 删除 |
| 3 | **上游关键字可信度** | ① `movewindow` 被当成 section 名（错）；② `animations.animation` 曲线名/格式是我编的；③ `workspace.gaps` 键名不确定；④ `$mainMod` 变量在 attrset 生成下顺序不可靠 | ① 改 `bindm`；②③ 删除并改为"用 `hyprctl getoption` 现场读回格式"；④ 全面用字面量 `SUPER`，§2.8 注明原因 |
| 4 | **类型判断自我反证** | v1 我断言"HM settings 只支持段→键两层，`exec-once` 不能写"。回读源码：hyprland 的 `settingValueType` 是**递归**类型，顶层键完全可写；那句限制只适用于 wayfire 模块 | §7 第 1 条公开纠正；systemd 改服务保留，但理由换成运维性 |
| 5 | **能否真的登录进去** | `initialHashedPassword = ""` + `users.mutableUsers = false` → 大概率无法登录；缺 `networking.networkmanager.enable`（却把用户加进 networkmanager 组） | §2.3 改 `initialPassword` + 保持 mutableUsers 默认，§3 步骤 5 立刻 `passwd`；补 networkmanager |
| 6 | **命令是否真实存在** | `nixos-generate-config --no-filesystem` 是我编的 flag；`home-manager --generation list generations` 形态可疑 | §3 步骤 4 改plain `nixos-generate-config` 并警告它会写 configuration.nix；§4/§8 项 5 改为"先看 --help" |
| 7 | **相对路径** | profile 在 `hosts/profiles/` 却写 `../assets/…`；同一 profile 里相对路径基准是**声明它的文件** | §2.2 保留错误示范 + 紧跟正确写法（照抄者最容易在这里翻车，故显式教学） |
| 8 | **Stylix 通路完整性** | target 开了但对应程序没启用（nushell/starship/helix/alacritty），配置落到没人读之处——正是 v3.3 修过的同类错误在新栈复现 | §2.6 只留 §2.7 真启用的程序对应 target，并把理由写成注释 |
| 9 | **失败可诊断性** | profile 包名写错会抛 `attribute missing` 堆栈；回滚只回系统、HM 配置留在新代际；`--dry-activate` 没进主流程 | §2.5 `or throw` 兜底、§4 双代际回滚 + 演练项、§3 步骤 5 强制先干跑 |
| 10 | **诚实边界与验收** | 需要把"我没在真机 eval 过"写显眼；判定标准要可测；两个文档不能互相矛盾 | §7（与 v3.4 的偏差）、§8（确认清单 + 失败改法）、§3 六条完成定义、§9 证据链 |
| 11 | **改完再读一遍（自我反证）** | 前 10 轮的修改本身又引入 5 处问题：① `mkFerrinix` 收了 `name` 参数却用静态路径，参数是死的；② `off` 机仍带 HM 用户配置，"全关"不干净；③ theming 里 `mako/fuzzel` target 无条件开启（与轮 8 的结论自相矛盾）；④ 为教学故意写错的 `wallpaper` 相对路径，照抄时反而成了地雷；⑤ `programs.hyprlock` 那行注释混进了 hypridle 的说明 | 删 `name` 参数；加 `withHome = false`；target 改条件式；代码里只留正确写法＋单独一句提醒；注释拆干净 |
| 12 | **换国内源 + 对换源本身的反证** | ① 常被中文教程推荐的 **TUNA 实测 403**、ZJU 404——凭印象写"用 TUNA"就是第二个 `runst` 式错误；② mirror 换了域名但**签名者没变**，`trusted-public-keys` 若跟着改会导致全部退回源码构建；③ NJU 的 git mirror **滞后于 GitHub**（同分支不同 SHA），吃分支名会静默拿到旧版本；④ `nixexprs.tar.xz` 是移动靶，URL 不变而内容推进，复现性完全依赖 `flake.lock` 的 `narHash`；⑤ `gh-proxy.com` 是第三方代理 = 供应链外部输入；⑥ 我的出口不在大陆，验不了链路质量 | 只写实测过的三个 mirror（§1.5.1 附响应码）；key 保持 `cache.nixos.org-1` 并加显眼说明；git mirror 降级为"仅显式 rev"；§3 步骤 1 强制"update 后立刻 commit lock"；代理风险写成 §1.5.4 第 2 条并给 `ghproxy.net` 备选；链路质量交给 §1.5.3 + §8 项 11–13，由你在目标机自测 |
| 13 | **换源后重读自检脚本** | 第 12 轮我自己写的替换测试 `nix build 'nixpkgs#hello'` 是错的：不带项目路径时它解析到全局 registry 的**境外 GitHub**，跑起来"通过"其实没测镜像；而且它要求 §2 文件已存在，放在换源自检里顺序也不对 | 改成直接吃国内 tarball：`nix build "tarball+https://mirror.nju.edu.cn/nix-channels/nixos-26.05/nixexprs.tar.xz#hello"`，期望写明要看到 `copying path ... from '<mirror>'`；同步修正 §3 完成定义的引用 |
| 14 | **切到大陆出口复测整张网络矩阵** | ① 上一版把 `jsDelivr` 列为可用 raw 镜像——它在大陆 301 跳到被墙的 `raw.githubusercontent.com`，结论作废；② TUNA 403 / ZJU 404 在大陆同样成立（不是被境外 IP 误杀）；③ 按 TTFB 实排后 USTC 最快、SJTU 比 cache.nixos.org 还慢，而我原顺序把 SJTU 放第二位；④ USTC 也镜像 `nixexprs.tar.xz`（多一个主源）；⑤ `releases.nixos.org` 大陆可达，但四家都**没有** ISO 目录 | §1.5.1 整表按大陆实测重写；substituters 改为 USTC→NJU→SJTU→cache.nixos.org（§1.5.2 与 §2.1 两处同步）；§1.5.4 免责改为"已大陆复测，换网重跑 §1.5.3"；ISO 记为 P2 待办 |
| 15 | **用 channel 元数据离线核掉全部可核项**（本轮最大收益） | 拿到 24,698 个选项 / 144,302 个包属性后逐条精确匹配，抓出 3 处真错：① **`services.wireplumber.enable` 在 26.05 不存在**（两份文档都写过），正确是 `services.pipewire.wireplumber.enable`，且默认值 `= config.services.pipewire.enable` ⇒ 我那一行本就多余；② `noto-fonts-cjk` 已改名 `noto-fonts-cjk-sans/-serif`；③ `i18n.inputMethod.enableSupport/types` 已删除，旧教程写法会炸。并独立复现 `runst`/`multibg-wayland` 不存在 | §2.3 删多余 wireplumber 行 + 加注释、补真实 `fonts.packages`；§8 由"13 条待真机"改为"10 条已核 + 6 条待真机"；新增 §1.5.5 离线核对法（本机无 brotli CLI，用 node 的 `zlib.brotliDecompressSync`） |
| 16 | **对第 15 轮自身反证 + 跨文档一致性** | ① 我的前缀扫描被 `hardware.nvidia-container-toolkit` 挤满结果窗口，差点误判成"nvidia 选项整体消失"——改精确匹配后确认 `hardware.nvidia.{open,modesetting.enable,package,nvidiaSettings}` 都在；② `nixos.md` 仍有 4 处与 impl 冲突：§5.6 写 `services.wireplumber.enable`、§5.2 把 `hyprpaper/hypridle` 放**系统层**、§11 用 `nix eval/shell nixpkgs#…`（走境外 registry）、§12 仍称 jsDelivr 可用 | 精确匹配复核；同步修正 `nixos.md` 四处，并在两文档开头确立"冲突时以 impl 为准" |
| 17 | **虚机优先（本轮新增）** | 初稿写了 `mkFerrinix { }.overrideModules { ... }` —— `nixosSystem` **没有** `.overrideModules` 这个方法，照抄会在第一次 eval 就炸；另外 `virtualisation.vmVariant` 一类名字必须逐个核 | 改为给 `mkFerrinix` 加 `vm` 参数并 `imports` qemu-vm 模块（§11.2 把错误写法留在文档里并注明原因）；已核存在：`virtualisation.{vmVariant,vmVariantWithBootLoader,diskImage}`、`virtualisation.qemu.{consoles,diskInterface,drives}`、`boot.loader.grub.{enable,device,devices}`、`services.displayManager.autoLogin.{enable,user}` |
| 18 | **通用安装 ISO（本轮新增）** | ISO 侧的选项名与模块路径不能凭记忆：`isoImage.storePaths` 在 26.05 源码里**查不到**（只有 `contents/volumeID/squashfsCompression/makeEfiBootable/makeUsbBootable`）；`installation-cd-graphical-{wayland,plasma}.nix` 404（gnome 存在）；`documentation.{doc,man,dev}.enable`、`system.extraDependencies`、`hardware.enableRedistributableFirmware` 需逐个确认 | §12 只用已核名字；预置 store 改走 `system.extraDependencies`；离线/联网两种形态做成显式产品决策（选 A 先行）；`pkgs.path` 写法标 ⚠️ 并给出 flake 内的正确形式 |
| 19 | **"通用"的定义与数据安全事故** | "通用安装包"如果只理解成"能 build 出 iso"就完了；真正的差异是 EFI/BIOS、三家的 GPU、无线固件、磁盘布局。且自动分区脚本是最容易毁数据的东西 | §12.1 把四类差异各配一个已核开关；§12.4 明写三个"不做"（不自动分区/不格式化/不给空密码），并要求"换第二块盘重跑"作为通用性验收；§12.6 把"造 ISO"与"发 ISO"分开，官方 ISO 无国内镜像这条如实写出 |
| 20 | **宿主平台与虚机可执行性** | §11.3 里的 `-enable-kvm -cpu host` 是 **Linux 专属**，而这台机器是 macOS Intel —— 照抄第一次就失败；OVMF 文件名在 brew 里也不是我写的那两个 | 改成加速器矩阵（Linux=KVM / macOS=hvf / 只剩 TCG 时不得用作体验结论）+ `qemu -accel help` 与 `ls …/qemu \| grep edk2` 现场确认；补 UTM/VirtualBox 路径与"VirtualBox 需设 EFI"提醒 |
| 21 | **live 环境的账号与覆盖优先级（读源码）** | 我上一版在 §12.3 写了 `home-manager.users.root` 和"待真机核的 live 密码策略"，其实 `profiles/installation-device.nix` 早已定义：用户 `nixos` + `services.getty.autologinUser` + root `initialHashedPassword=""` + 免密 sudo + 内核参数 `live.nixos.passwd=` | §12.3 重写：不再自造账号，只覆写 `services.getty.helpLine`；live 不启用 HM，改为 §2.4/§2.5 新增 `ferrinix.desktop.live` 分支；并写明 `mkOverride 500` 与普通赋值(100) 的优先级关系 ⇒ 覆盖 `isoImage.edition`/`documentation.*` **不需要 mkForce** |
| 22 | **ISO 会重置分区相关配置** | `installation-cd-base.nix` 用 `lib.mkImageMediaOverride` 覆盖 `swapDevices / fileSystems / boot.initrd.luks.devices`；若 host 配置在这些地方写了东西，live 里会被无声重置 | §12.3 明确"live 里不要写这三项"；§12.5 的 LUKS ⚠️ 用选项库确认名字后关闭 |
| 23 | **"通用安装包"的安全边界** | 自动分区=最容易造成不可逆损失的默认行为；且 live 的 root 空密码若被误带进目标机会成为安全事故 | §12.4 的三个"不做"（不分区/不格式化/不给空密码）+ 强制 `--root` 已挂载校验；目标机安装走 `--no-root-passwd` 并显式提示 `passwd alice`；验收要求"换第二块虚拟盘重跑" |
| 24 | **从配置集到发行版的目标差距** | 方案一直在解决"能跑"，没盘点"算不算一个发行版"：身份、首运行、版本线、默认应用集、许可与分发 | 新增 §13：九维差距表 + P0 就该顺手做掉的三件（`os-release` 覆写、loader 条目、`ferrinix-check` shell 版自检）+ 许可边界（nvidia/enableAllFirmware 不可随 ISO 再分发）；§11.4 加第 8 条验收 |
| 25 | **新写的代码自己也要复核** | 我给 §2.5 加 live 分支时，在同一个 attrset 里写了第二个 `environment.systemPackages` —— 这是 **Nix 解析期**错误（重复键），比求值错误更早也更不容易从报错定位 | 合并成一条赋值（`++ lib.optionals …`），并在注释里写明"同名键重复是解析错误，不是选项冲突"；同时纠正 §2.5 下方那条与 live 分支矛盾的说明 |
| 26 | **优先级语义：重复声明 bool 会炸** | §12.3 为了"可读"重复写明的 `isoImage.makeEfiBootable / makeUsbBootable / boot.loader.grub.memtest86.enable / networking.networkmanager.enable`，上游用的是**普通优先级**；bool 无合并函数 ⇒ 同优先级两处定义会报 `has conflicting definitions`，我那句"写明无害"是错的 | 全部删掉并改成反例说明；`hardware.enableRedistributableFirmware` 用 `mkDefault`；同时确立规则：**覆盖 `mkOverride 500` 用普通赋值（不要 mkForce），覆盖普通声明要么不写、要么 mkForce 并说明理由** |

**关于第 11–26 轮**：它们不是凑数——前一层的修复本身就会引入下一层的错，第 13 轮抓的正是我自己在第 12 轮写的验证脚本。照抄前真正的最后一道保险是两条：**§1.5.3 的源自检**（确认 substitute 真的从镜像生效）与 **§3 步骤 2 的四条 `nix eval`**（不构建任何东西就把文档级错误暴露成一条可读报错）。

**这份文档自身的残余风险**（第 10 轮判不出来、只能真机验的）：`hyprctl getoption` 对 section 名的分隔写法（`decoration:blur:enabled` vs `decoration:blur_enabled`）、`services.hyprpaper` 在你机器上是否需要显式 `settings`（Stylix 已给 image）、以及 `initialPassword` 在你选用的 account 模块下是否仍可用。三条都已在 §3/§8 给了现场验证动作。

---

## 11. P0a：先在虚机里跑通（唯一主力机的唯一安全路径）

### 11.1 两条虚机路线，选哪条
| 路线 | 做法 | 适合 | 注意 |
|---|---|---|---|
| **A. 官方 ISO 装裸 NixOS** | 用 `installation-cd-minimal` 的官方 ISO 装一台虚机 → `git clone` 本仓库 → `nixos-rebuild switch --flake .#station` | **P0 主线**：最接近真机行为（引导、systemd-boot、代际、回滚全都真） | 需要 OVMF/EFI 或改用 GRUB，见 §11.3 |
| **B. `virtualisation.vmVariant`** | 直接在 flake 里加一个 `vm` 配置，`nix run`/`nix build` 出 qcow2 就启动 | 快速迭代纯 Nix 改动（几秒级重启） | vmVariant 的引导与磁盘路径与真机不同（`virtualisation.diskImage`、`virtualisation.qemu.{diskInterface,consoles,drives}` 均已核存在）；**不能用它代替 A 的验收** |

### 11.2 加进 `flake.nix` 的 VM 配置（在 §2.1 的 `nixosConfigurations` 里追加）
```nix
        # B 路线：改一行 profile 就能重启的迭代机
        vm = (mkFerrinix { }).overrideModules {
          modules = [
            {
              # 选项名已核存在：virtualisation.vmVariant / vmVariantWithBootLoader / diskImage
              imports = [ nixpkgsPaths.nixpkgs + "/nixos/modules/virtualisation/qemu-vm.nix" ];
              virtualisation.vmVariant = true;
              virtualisation.memorySize = 4096;
              virtualisation.diskSize = 20;
              virtualisation.qemu.diskInterface = "virtio";
              # 虚机里没有你的真键盘/真显卡，见 §11.5 的"不能验的清单"
              ferrinixProfileOverride = { hostname = "vm"; };
            }
          ];
        };
```
> ⚠️ 上面这段**故意写成待验证形态**：`nixosSystem` 并不提供 `.overrideModules`，`ferrinixProfileOverride` 也在 §2.1 的设计里已被 profile 双层注入取代。**照抄时请改用下面这个更笨但一定成立的写法**（我为 review 保留这段，是因为初稿真的写了 `.overrideModules` —— 见 §10 第 17 轮）：
```nix
        vm = mkFerrinix { withHome = true; vm = true; };
        # 然后在 mkFerrinix 里：
        #   mkFerrinix = { override ? { }, withHome ? true, vm ? false }: lib.nixosSystem {
        #     inherit system;
        #     modules = [ ... 原有模块 ... ]
        #       ++ lib.optionals vm [
        #            (nixpkgs + "/nixos/modules/virtualisation/qemu-vm.nix")
        #            { virtualisation.vmVariant = true;
        #              virtualisation.memorySize = 4096;
        #              virtualisation.diskSize = 20; }
        #          ];
        #   };
```

### 11.3 A 路线的具体命令（macOS 上用 QEMU 或 UTM 都行）
```bash
# 1) 取 ISO（大陆实测 releases.nixos.org 可达，但**没有**国内镜像，见 §12.6）
#    在 https://nixos.org/download/ 选 "Minimal Installation Media" x86_64-linux，记下 sha256
shasum -a 256 nixos-minimal-*.iso            # 与官方校验值对上再继续

# 2) 建盘 + 启动。★ 加速器按宿主选（你在这台机器上是 macOS Intel，
#    `-enable-kvm` 是 Linux 专属，照抄会直接报错——这是第 20 轮改掉的真错）
qemu-img create -f qcow2 ferrinix-vm.qcow2 40G

#   Linux 宿主
ACC="-enable-kvm -cpu host"
#   macOS（Intel 与 Apple Silicon 都有 Hypervisor.framework）
ACC="-accel hvf -cpu host"
#   macOS 上确认加速器可用： qemu-system-x86_64 -accel help        # 应看到 hvf
#   只剩 TCG 时别说"hyprland 卡"：纯软件模拟慢一个数量级，测不出真实体验
#   brew 版 OVMF 文件名会随版本变，先列出来再用：
ls /usr/local/share/qemu/ 2>/dev/null | grep -i edk2 || ls /opt/homebrew/share/qemu/ | grep -i edk2

OVMF_CODE=$(echo /usr/local/share/qemu/edk2-x86_64-code.fd)     # 按上一行结果改
OVMF_VARS=$(echo /tmp/edk2-x86_64-vars.fd); cp /usr/local/share/qemu/edk2-i386-vars.fd "$OVMF_VARS"

qemu-system-x86_64 -m 6144 -smp 2 $ACC \
  -drive if=pflash,format=raw,readonly=on,file=$OVMF_CODE \
  -drive if=pflash,format=raw,file=$OVMF_VARS \
  -drive file=ferrinix-vm.qcow2,if=virtio \
  -cdrom nixos-minimal-*.iso -netdev user,id=n1 -device virtio-net-pci,netdev=n1 \
  -vga virtio -boot d
#   嫌命令行麻烦：Intel Mac 上 UTM(虚拟机→新建→其他→Linux) 或 VirtualBox 都能引导同一张 ISO；
#   VirtualBox 记得把系统设为 EFI，否则与 §2.3 的 systemd-boot 假设不一致。

#   非 EFI / VirtualBox 默认 BIOS：把 §2.3 两行 systemd-boot 换成（名字已核存在）
#     boot.loader.grub.enable = true;  boot.loader.grub.device = "/dev/vda";

> **虚机里的 3D/动画不要拿来当上游质量的结论**：`-vga virtio` 无 3D 加速，除非宿主加 `-device virtio-gpu-gl` 且用 `-display gtk,gl=on`（macOS 宿主基本做不到）。所以虚机里动画掉帧、模糊背景开销大，**属于虚机现象**，不能反推 Hyprland 或你的键位预设有问题。

### 11.4 虚机版 P0 验收（比 §3 更严，先全绿再碰真机）
- [ ] §3 步骤 2 的四条 `nix eval` 通过（含 `off` 机 `programs.hyprland.enable == false`）
- [ ] `nixos-rebuild switch --flake` 成功；`--dry-activate` 事先通过
- [ ] 重启后 `start-hyprland` 进桌面；`SUPER+RETURN/D/Q/CTRL+L` 四条键位真实生效
- [ ] 改 `scheme` → rebuild → 边框/waybar/mako 全栈换色（**这条是 Stylix 通路的唯一硬证明**）
- [ ] 断网重放：`nixos-rebuild switch --flake .#station` 在**关掉 virtio-net** 的情况下仍通过（证明包已在本机 store，不需要境外）
- [ ] 回滚演练：故意把 `apps` 写错 → 看到 `ferrinix: 包名不存在: …` → `rollback` 两条都跑一次（§4）
- [ ] `systemctl --user is-active cliphist-store-text mako waybar hyprpaper` 全 active

### 11.5 虚机**不能**替你验的事（别把 P0 绿在虚机上就当真过了）
| 项 | 为什么虚机验不了 | 归属 |
|---|---|---|
| HDR / ICC / 面板色彩 | 虚机没有真实 EDR 面板与驱动链路 | 真机，§1 决策 3 |
| NVIDIA 全链路 | 无 GPU 直通就测不到 | 真机（或带 GPU passthrough 的宿主机） |
| 分数缩放与 HiDPI 文本清晰度 | 虚机分辨率/DPI 与人眼不同 | 真机 |
| 合盖休眠 + `services.hypridle`/`hyprlock` inhibit | 虚机没有 lid switch | 真机 |
| 输入法在 Electron/Chromium 里的候选框位置 | 与窗口/缩放耦合，且需真键盘 | 真机 |
| 引导固件差异（OVMF vs 各家 BIOS/UEFI） | 虚机只有一种固件 | 真机 + P2 ISO |

---

## 12. 通用安装 ISO：让配置能装到"任意机器"

### 12.1 先把"通用"拆开：四类差异必须各自有开关
| 差异 | 处理 | 已核实的选项/机制 |
|---|---|---|
| EFI vs Legacy BIOS | 安装脚本探测并写对应 loader 块 | `boot.loader.systemd-boot.enable` / `boot.loader.grub.{enable,device,devices}` ✅ |
| Intel / AMD / NVIDIA GPU | profile 里 `hardware.nvidia` + firmware | `hardware.nvidia.{open,modesetting.enable,package,nvidiaSettings}`、`hardware.graphics.{enable,extraPackages,enable32Bit}` ✅；**注意 26.05 已移除 `programs.hyprland.enableNvidiaPatches`（"Nvidia patches are no longer needed"）** |
| 无线网卡固件 | ISO 里默认开可再分发固件 | `hardware.enableRedistributableFirmware` ✅（另有 `hardware.enableAllFirmware` ✅，非再分发需显式同意） |
| 磁盘布局 / 加密 | 交给安装者，**脚本不默认动盘** | `boot.initrd.availableKernelModules`、`boot.supportedFilesystems` ✅；LUKS 相关具体选项 §12.5 ⚠️ |

### 12.2 ISO 的两种形态（这是个产品决策，我替你定：先做 A）
| | A. 联网安装盘（**默认**） | B. 离线安装盘 |
|---|---|---|
| 内容 | live 环境 + 仓库 + 安装脚本；包从 **USTC/NJU mirror** 拉 | 额外把目标系统 toplevel 预置进 ISO 的 store |
| 体积 | 约 1–2GB 量级（要实测） | 4GB+（要实测） |
| 前提 | 目标机能上网（已实测大陆到 mirror 通） | 完全离线 |
| 预置 store 的做法 | — | `system.extraDependencies`（✅存在）+ `documentation.{doc,man,dev}.enable = false`（✅存在，减小体积）+ `isoImage.squashfsCompression`（✅存在） |
| 决策 | **P2 先做 A**；B 只在"无网 15 分钟"这条判定被外部要求时才做 | |

### 12.3 `iso/installer.nix`（重写版；每条都对着源码核过）
```nix
{ lib, config, pkgs, nixpkgsPaths, ... }:
{
  # 三个模块文件在 nixos-26.05 均 HTTP 200 核过；路径由 §2.1 传入，避免 pkgs.path 的不确定性
  imports = [
    "${nixpkgsPaths.nixpkgs.outPath}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
    ../modules/ferrinix/options.nix
    ../modules/ferrinix/desktop/hyprland.nix
  ];

  # live 用同一份 profile，但关主题、开 live 分支（见 §2.5 的 live 段）
  _module.args.ferrinixProfile =
    (import ../hosts/profiles/station.nix)
    // { theming = (import ../hosts/profiles/station.nix).theming // { enable = false; }; };
  ferrinix.desktop.live = true;

  # ---- 以下全部来自 installation-cd-base.nix / installation-device.nix 源码，不是猜 ----
  # live 环境：getty 自动登录用户 nixos；root 的 initialHashedPassword = ""（空密码）；
  # nixos 可免密 sudo。上游还支持内核命令行 live.nixos.passwd=<pw> 直接预设密码。
  # ⇒ 我们**不需要也不应该**自己再造一套 live 账号；需要 SSH 就按 helpLine 用 passwd/authorized_keys。
  services.getty.helpLine = lib.mkForce ''
    Ferrinix live: 用户 nixos 已自动登录（空密码），root 空密码。
    要 SSH 请先执行 sudo passwd nixos。装机命令：ferrinix-install --root /mnt --host station
  '';

  # installation-cd-base 用 mkImageMediaOverride 把 swapDevices / fileSystems /
  # boot.initrd.luks.devices 重置为镜像默认值 —— live 里不要假设任何分区布局，
  # 也别在这里写它们（写了要么无意义要么打架）。
  isoImage.volumeID = "FERRINIX";          # 模块里有断言：≤32 字符
  isoImage.edition = "ferrinix";           # base 用 mkOverride 500 设 "minimal"；普通赋值(100)优先级更高 ⇒ 不要写 mkForce

  # ★ 反例说明（第 26 轮）：base 已经用**普通优先级**声明了
  #   isoImage.makeEfiBootable / makeUsbBootable / boot.loader.grub.memtest86.enable
  #   以及 networking.networkmanager.enable（来自 installation-device.nix）。
  #   bool 没有合并函数，同优先级再写一遍会直接报
  #   "The option ... has conflicting definitions" ⇒ 这些一律**不要再写**。

  # installation-cd-minimal 用 mkOverride 500 打开 doc/man（为了 nixos 手册的缓存命中）。
  # 想瘦身就直接普通赋值覆盖；这不是必须项，P0 先留着，等 §12.5 体积报表出来再决定。
  # documentation.doc.enable = false;
  # documentation.man.enable = false;

  # networking.networkmanager.enable / boot.loader.grub.memtest86.enable 由上游模块声明，此处不重复（见上面的 ★）
  hardware.enableRedistributableFirmware = lib.mkDefault true;   # base 里另有 hardware.enableAllHardware = true

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "ferrinix-install" (builtins.readFile ./ferrinix-install.sh))
  ];
}
```
> live 环境的定位是**能验证 + 能救急**，不是"迷你版 Ferrinix 桌面"：主题、键位预设、systemd 用户服务都只在**装完的目标系统**里生效。这样 ISO 更小、live 与目标系统的差异是显式的，而不是"看起来一样其实差一层"。

### 12.4 `iso/ferrinix-install.sh`（骨架，故意保守）
```bash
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

src=$(readlink -f "$(dirname "$0")/../../")            # live 里的仓库位置，按 §12.3 实际路径核对
cp -r "$src" "$root/etc/nixos/ferrinix"
[[ -e "$root/etc/nixos/ferrinix/hosts/$host.nix" ]] || { echo "没有 host: $host"; exit 1; }

# 硬件事实：让 nixos-generate-config 产出的 hardware-configuration 被 host 引入
mkdir -p "$root/etc/nixos/hosts"
cp -f /etc/nixos/hardware-configuration.nix "$root/etc/nixos/ferrinix/hosts/hardware-$host.nix" 2>/dev/null || \
  echo "提醒：没有 hardware-configuration.nix，请在 host 里手工补 boot/filesystems"

nixos-install --flake "$root/etc/nixos/ferrinix#$host" --no-root-passwd
echo "!! 下一步必须设 root/alice 密码：sudo chroot $root passwd alice"
```
> 设计上的三个"不做"：**不自动分区**、**不自动格式化**、**不设默认空密码**。它们不是偷懒——通用安装盘一旦替用户清盘，一次误操作就是一次数据事故。

### 12.5 构建与验收 ISO
```bash
# flake 里加：packages.x86_64-linux.iso = nixosConfigurations.installer.config.system.build.isoImage;
nix build .#packages.x86_64-linux.iso --print-build-logs
ls -lh result/iso/*.iso                      # 记进文档：体积 + 构建耗时（v3.4 §9 的判定要求）
sha256sum result/iso/*.iso                   # 发布就必须给校验值

# 装进虚机做一次"真装机"演练（A 路线：从 ISO 引导 → 手工分区 → ferrinix-install → reboot）
qemu-system-x86_64 -m 6144 -enable-kvm -cpu host -vga virtio -boot d -cdrom result/iso/*.iso \
  -drive file=target.qcow2,if=virtio -netdev user,id=n1 -device virtio-net-pci,netdev=n1
```
**ISO 完成定义**：在虚机里从 ISO 引导 → 手工分区 → 一条 `ferrinix-install` → 重启进 hyprland → §11.4 那七条全绿；且**第二次换一块 qcow2 重跑仍然全绿**（这才叫"通用"）。

**四条 ⚠️ 已全部闭合（源码依据）**：① live 账号 = `nixos` 自动登录 + `root` 空密码 + 免密 sudo（`profiles/installation-device.nix`），无需自造；② LUKS 选项名 `boot.initrd.luks.devices.<name>.{device,header,allowDiscards,fallbackToPassword,crypttabExtraOpts,fido2.*,gpgCard.*}` ✅（选项库核对）；③ live 里**不启用 Home Manager**（改为 §2.5 的 `ferrinix.desktop.live` 分支），避开 `home.stateVersion` 与双份配置；④ ISO 模块路径统一用 `nixpkgsPaths.nixpkgs.outPath`，不再依赖 `pkgs.path`。
剩余待真机核（2 条）：① `lib.mkImageMediaOverride` 的确切优先级数值（不影响使用：理解"live 会重置 swap/fileSystems/luks"即可，§12.3 已写明）；② **`isoImage.*` 与 `system.build.isoImage` 只有在引入 iso-image 模块后才存在于配置里**——所以 `nixos-option -a isoImage` 在普通 host 上查不到是正常的，必须在 installer 配置里查（本轮已核：`isoImage.{contents,volumeID,squashfsCompression,edition,makeEfiBootable,makeUsbBootable}` 来自源码，`system.nixos.release` / `boot.loader.systemd-boot.editor` / `services.getty.helpLine` / `environment.etc.<name>.text` 来自选项库；注意 `system.nixos.version` **不存在**，别用）。

### 12.6 ISO 分发的现实约束（大陆）
- `releases.nixos.org` 本次实测可达（200），但 **USTC/NJU/SJTU/TUNA 都没有 NixOS ISO 镜像目录**（`/nixos/` 全 404/403）→ 官方 ISO 的下发速度是你发布前必须自测的一项。
- 你**自产**的 `ferrinix.iso` 不受此限：它是你自己 `nix build` 出来的，发布时挂到任意静态托管即可，不需要国内镜像。
- 结论：P2 阶段"通用安装包"分两件事——① **造 ISO**（本仓库能自己完成）；② **发 ISO**（下载分发是你的事，不在配置里解决）。别把 ② 当成 Nix 问题。

---

## 13. 从"配置集"到"发行版"：还差什么（以及现在就该做的三件）

目标口径：**能装进虚机、带 Ferrinix 身份、装完就有可用桌面、后续可升级**。按这个口径盘点现状：

| 维度 | 现状 | 差距 | 归属 |
|---|---|---|---|
| 可复现构建 | ✅ flake + 国内 mirror + lock | — | 已完成 |
| 桌面可用 | ✅ hyprland + Stylix 五 target 联动 | live 环境刻意不做主题（§12.3），需在文档里说明差异 | P0a |
| 装机路径 | 🟡 脚本骨架（不分区） | 需要**分区引导**：给出手工分区范本 + `--esp/--legacy` 两种 host 模板，而不是自动清盘 | P1 |
| 发行版身份 | ❌ 还没有 | `os-release` 覆写、systemd-boot / GRUB 条目名、`isoImage.edition="ferrinix"`（已做）、启动动画/帮助文案 | P1（下面三件之一） |
| 首运行体验 | ❌ | `ferrinix-first-run`：设密码/选档位/选输入法/拉主题，一条向导 | P1 |
| 升级通道 | 🟡 `ferrinix update` 有定义 | 缺"版本线"概念（ferrinix-1.0 对应哪个 nixpkgs commit）+ 搬迁表数据 | P1–P3 |
| 默认应用集 | 🟡 只有 4 个包 | 需要定义"最小可用桌面包含什么"（浏览器/文件管理器/编辑器/截图/播放器），并注意**许可** | P1 |
| 许可与再分发 | ❌ 未处理 | nvidia 与 `hardware.enableAllFirmware` 属 non-redistributable；**公开分发的 ISO 只含 redistributable firmware，nvidia 让用户 opt-in**；`nixpkgs.config.allowUnfree` 不是 option（是自由属性），要生效得在 `nixpkgs.config` 里给（真机确认一次） | P2 前必须定 |
| 发布与校验 | ❌ | ISO + sha256 + （建议）签名；无国内 ISO 镜像 → 自己找静态托管（§12.6） | P2 |

**现在（P0/P0a）就该顺手做掉的三件**，因为它们在虚机里就能验，且成本极低：

```nix
# 1) 身份：/etc/os-release 覆写（environment.etc 是已核存在的通用机制；
#    注意 NixOS 默认那版用 source，这里改用 text，真机确认一次不冲突）
environment.etc."os-release".text = lib.mkForce ''
  NAME="Ferrinix"
  ID=ferrinix
  ID_LIKE=nixos
  VERSION_CODENAME=p0
  PRETTY_NAME="Ferrinix (NixOS-based, ${config.system.nixos.release})"
  HOME_URL="https://example.org/ferrinix"
'';

# 2) 启动条目命名（systemd-boot 路径；loader.* 相关选项名已在 26.05 选项库核过存在）
boot.loader.systemd-boot.editor = false;

# 3) 装机后就有的自检：不用等 Rust doctor，先用 shell 版把链路钉死
environment.systemPackages = [ (pkgs.writeShellScriptBin "ferrinix-check" ''
  set -e
  hyprctl version | head -3
  hyprctl getoption general:gaps_out
  systemctl --user is-active --quiet mako waybar hyprpaper cliphist-store-text && echo "user services OK"
  test -s ''${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.conf && echo "hyprland.conf OK"
  grep -q 'col.active_border' ''${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.conf && echo "Stylix OK"
'') ];
```
第 3 件的价值：它在**没有任何自研代码**的前提下，就把"Stylix 通路是否真的生效"变成一条可执行的断言 —— `grep col.active_border` 命中即证明不是你在手写颜色，而是上游 target 在写。P1 的 `ferrinix doctor` 就是把这个 grep 换成 `hyprctl getoption` 的运行时版本。

**虚机验收要加的第 8 条**（并入 §11.4）：`ferrinix-check` 全绿，且 `cat /etc/os-release` 显示 `ID=ferrinix`。到这一步，你在虚机里拥有的就不再是"NixOS + 我的配置"，而是一个**有身份、能自检、可重复安装**的最小发行版雏形。
