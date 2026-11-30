{
  description = "Xnix - declarative NixOS config set";

  inputs = {
    # 国内源：nixpkgs 走 NJU 的 NixOS channel tarball（含 flake.nix，境内直连）
    nixpkgs.url = "tarball+https://mirror.nju.edu.cn/nix-channels/nixos-26.05/nixexprs.tar.xz";

    home-manager = {
      url = "tarball+https://gh-proxy.com/https://github.com/nix-community/home-manager/archive/refs/heads/release-26.05.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "tarball+https://gh-proxy.com/https://github.com/danth/stylix/archive/refs/heads/release-26.05.tar.gz";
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
      baseProfile = import ./hosts/profiles/station.nix;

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
            ({ ... }: {
              home-manager = lib.mkIf withHome {
                backupFileExtension = "hm-bak";
                users.${userName} = {
                  imports = [ ./home/hyprland.nix ];
                  _module.args.xnixProfile = lib.recursiveUpdate baseProfile override;
                };
              };
            })
          ];
        };

      # 求值期 fixture：只求 toplevel 的 drvPath，不进构建。
      mkMachineFixture = name: machine: pkgs.writeText "xnix-check-${name}" (
        (lib.nixosSystem {
          inherit system;
          modules = [
            ./modules/xnix/machine.nix
            {
              system.stateVersion = "26.05";
              # fixture 只求值不装机，但 NixOS 断言要求根文件系统存在。
              fileSystems."/" = { device = "/dev/sda2"; fsType = "ext4"; };
              xnix.machine = machine // { hostName = name; };
            }
          ];
        }).config.system.build.toplevel.drvPath
      );
    in
    assert lib.assertMsg (!(lib.elem "off" hostNames) && !(lib.elem "installer" hostNames))
      "hosts/ 里不能有 off.nix / installer.nix：会与字面量 nixosConfigurations 重名";
    {
      nixosConfigurations = (lib.genAttrs hostNames (host: mkXnix { inherit host; })) // {
        # "全关"对照机：Xnix 去掉桌面（仍带 sshd/pipewire/fcitx5/users.nixos）
        off = mkXnix {
          host = "station";
          override = { desktop.compositor = "none"; theming.enable = false; };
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

        # 改名 host 后仍然成立：没有任何属性名以 .nix 结尾，且枚举非空
        hosts-enumeration = pkgs.writeText "xnix-check-hosts" (
          if lib.all (n: !(lib.hasSuffix ".nix" n)) (builtins.attrNames self.nixosConfigurations)
             && builtins.length (builtins.attrNames self.nixosConfigurations) > 2
          then "ok\n"
          else throw "hosts/ 枚举异常：nixosConfigurations 里出现了带 .nix 后缀的名字，或枚举为空"
        );
      };

      packages.${system} = {
        default = self.nixosConfigurations.station.config.system.build.toplevel;
        iso = self.nixosConfigurations.installer.config.system.build.isoImage;
      };
    };
}
