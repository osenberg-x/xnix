{
  description = "Xnix - declarative NixOS config set";

  inputs = {
    # 国内源：nixpkgs 走 USTC 的 NixOS channel tarball（含 flake.nix，境内直连）；NJU 尚未同步 26.11
    nixpkgs.url = "tarball+https://mirrors.ustc.edu.cn/nix-channels/nixos-26.11/nixexprs.tar.xz";

    home-manager = {
      url = "tarball+https://gh-proxy.com/https://github.com/nix-community/home-manager/archive/refs/heads/release-26.11.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "tarball+https://gh-proxy.com/https://github.com/danth/stylix/archive/refs/heads/release-26.11.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  # flake 的 nixConfig 需要一次 --accept-flake-config 或写进 /etc/nix/nix.conf 才生效，
  # modules/xnix/base.nix 里同时给了系统级 nix.settings（更可靠）。
  nixConfig = {
    substituters = [
      "https://mirrors.ustc.edu.cn/nix-channels/store"
      "https://mirror.nju.edu.cn/nix-channels/store"
      "https://mirror.sjtu.edu.cn/nix-channels/store"
      "https://cache.nixos.org"
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    ];
  };

  outputs = { self, nixpkgs, home-manager, stylix, ... }:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      pkgs = nixpkgs.legacyPackages.${system};
      baseProfile = import ./hosts/profiles/default.nix;

      # 主机事实：这台 VM 上沿用安装时创建的账号（D11，第一阶段固定）。
      userName = "nixos";

      # ISO 内 /etc/xnix/repo 的来源；self 本身不是 path（R1-17）
      xnixRepo = self.outPath;

      # hosts/*.nix 自动变成 nixosConfigurations（D10）。
      # 排除 hardware-*.nix 与 _ 开头的模板/草稿（R3-5）。
      hostNames = map (lib.removeSuffix ".nix") (builtins.attrNames (lib.filterAttrs
        (n: t: t == "regular"
          && lib.hasSuffix ".nix" n
          && !(lib.hasPrefix "hardware-" n)
          && !(lib.hasPrefix "_" n))
        (builtins.readDir ./hosts)));

      mkXnix =
        { host, override ? { }, withHome ? true }:
        lib.nixosSystem {
          inherit system;
          modules = [
            ./modules/xnix/base.nix
            ./hosts/${host}.nix
            { _module.args.xnixProfile = lib.recursiveUpdate baseProfile override; }
            home-manager.nixosModules.home-manager
            stylix.nixosModules.stylix
            ({ config, ... }: {
              home-manager = lib.mkIf withHome {
                backupFileExtension = "hm-bak";
                users.${userName} = {
                  imports = [ ./home/hyprland.nix ];
                  _module.args.xnixProfile = lib.recursiveUpdate baseProfile override;
                  home.stateVersion = config.xnix.machine.homeStateVersion;
                };
              };
            })
          ];
        };

      # 求值期 fixture：drvPath 带 derivation context；丢掉 context，
      # 否则 pkgs.writeText 会依赖整个 NixOS system，nix flake check 会构建全系统（R1-88）。
      mkMachineFixture = name: machine: pkgs.writeText "xnix-check-${name}" (
        builtins.unsafeDiscardStringContext (
          (lib.nixosSystem {
            inherit system;
            modules = [
              ./modules/xnix/machine.nix
              {
                system.stateVersion = "26.11";
                nixpkgs.config.allowUnfree = true; # gpu=nvidia fixture
                # fixture 只求值不装机，但 NixOS 断言要求根文件系统存在。
                fileSystems."/" = { device = "/dev/sda2"; fsType = "ext4"; };
                xnix.machine = machine // { hostName = name; };
              }
            ];
          }).config.system.build.toplevel.drvPath
        )
      );

      # R3-16：单独保留一个经过 base.nix 的 fixture，验证 base 真的把
      # machine.nix 带进模块图；否则“删掉 base 的 machine import”测试抓不到。
      mkBaseFixture = name: machine: pkgs.writeText "xnix-check-base-${name}" (
        builtins.unsafeDiscardStringContext (
          (lib.nixosSystem {
            inherit system;
            modules = [
              stylix.nixosModules.stylix
              ./modules/xnix/base.nix
              { _module.args.xnixProfile = baseProfile; }
              {
                # base.nix 自己设置 stateVersion；这里只补根文件系统。
                fileSystems."/" = { device = "/dev/sda2"; fsType = "ext4"; };
                xnix.machine = machine // { hostName = name; };
              }
            ];
          }).config.system.build.toplevel.drvPath
        )
      );
    in
    assert lib.assertMsg (!(lib.elem "off" hostNames) && !(lib.elem "installer" hostNames))
      "hosts/ 里不能有 off.nix / installer.nix：会与字面量 nixosConfigurations 重名";
    {
      nixosConfigurations = (lib.genAttrs hostNames (host: mkXnix { inherit host; })) // {
        # "全关"对照机：Xnix 去掉桌面（仍带 sshd/pipewire/fcitx5/users.nixos）
        off = mkXnix {
          host = "station";
          override = {
            desktop.compositor = "none";
            desktop.loginManager = "none";
            theming.enable = false;
          };
          withHome = false;
        };

        # installer 的 imports 里要用 nixpkgs 的 store 路径，必须走 specialArgs：
        # _module.args 要等 config 求值，在 imports 阶段会无限递归。
        installer = lib.nixosSystem {
          inherit system;
          specialArgs = {
            nixpkgsPaths = { inherit nixpkgs; };
            inherit xnixRepo;
          };
          modules = [ ./iso/installer.nix ];
        };
      };

      checks.${system} = {
        # BIOS + GRUB（与 station 同形）
        machine-fixture = mkMachineFixture "fixture-bios" {
          firmwareType = "bios";
          loader = "grub";
          grubDevice = "/dev/sda";
          gpu = "none";
          swap = "none";
        };

        # EFI + systemd-boot
        machine-fixture-efi = mkMachineFixture "fixture-efi" {
          firmwareType = "efi";
          loader = "systemd-boot";
          gpu = "none";
          swap = "zram";
        };

        # EFI + GRUB：必须自动写 device = nodev，否则求值会撞 mirroredBoots 断言
        machine-fixture-efi-grub = mkMachineFixture "fixture-efi-grub" {
          firmwareType = "efi";
          loader = "grub";
          gpu = "none";
          swap = "zram";
        };

        # R3-16：走 base.nix 的 fixture，证明 base 真的把 machine.nix 带进来了。
        machine-fixture-base = mkBaseFixture "fixture-base" {
          firmwareType = "bios";
          loader = "grub";
          grubDevice = "/dev/sda";
          gpu = "none";
          swap = "none";
        };

        # R3-18：NVIDIA 路径必须能被求值；否则 open 默认 null 的断言只在真机上炸。
        machine-fixture-nvidia = mkMachineFixture "fixture-nvidia" {
          firmwareType = "efi";
          loader = "systemd-boot";
          gpu = "nvidia";
          swap = "zram";
        };

        # R1-71：保留 hostname 必须在求值期被拒绝，不能等到擦盘后的 5.5。
        hostname-reserved = pkgs.writeText "xnix-check-hostname" (
          let
            rejected = hostName:
              let
                cfg = (lib.nixosSystem {
                  inherit system;
                  modules = [
                    ./modules/xnix/machine.nix
                    {
                      system.stateVersion = "26.11";
                      nixpkgs.config.allowUnfree = true;
                      fileSystems."/" = { device = "/dev/sda2"; fsType = "ext4"; };
                      xnix.machine = {
                        inherit hostName;
                        firmwareType = "bios";
                        loader = "grub";
                        grubDevice = "/dev/sda";
                        gpu = "none";
                        swap = "none";
                      };
                    }
                  ];
                }).config;
              in
              lib.any
                (a: !a.assertion && lib.hasInfix "hostName" a.message)
                cfg.assertions;
          in
          if lib.all rejected [ "hardware-foo" "off" "installer" ] then "ok\n"
          else throw "hostname-reserved: hardware- 前缀/off/installer 没有被拒绝"
        );

        # R1-82：off 不应该再带图形登录器或 Hyprland session。
        off-baseline = pkgs.writeText "xnix-check-off" (
          let cfg = self.nixosConfigurations.off.config; in
          if !cfg.services.greetd.enable
             && !cfg.programs.hyprland.enable
             && cfg.services.displayManager.sessionPackages == [ ]
          then "ok\n"
          else throw "off-baseline: off 仍然启用了 greetd/Hyprland session"
        );

        # 改名 host 后仍然成立：没有任何属性名以 .nix 结尾，且 host 数与文件数一致。
        hosts-enumeration = pkgs.writeText "xnix-check-hosts" (
          if lib.all (n: !(lib.hasSuffix ".nix" n)) (builtins.attrNames self.nixosConfigurations)
             && builtins.length hostNames > 0
             && builtins.length (builtins.attrNames self.nixosConfigurations) == builtins.length hostNames + 2
          then "ok\n"
          else throw "hosts/ 枚举异常：属性名带 .nix 后缀、host 数为空，或 host 数与 nixosConfigurations 不一致"
        );
      };

      packages.${system} = {
        default = self.nixosConfigurations.station.config.system.build.toplevel;
        iso = self.nixosConfigurations.installer.config.system.build.isoImage;
      };
    };
}
