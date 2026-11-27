{
  description = "Ferrinix - declarative NixOS config set";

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
  # hosts/station.nix 里同时给了系统级 nix.settings（更可靠）。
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
      baseProfile = import ./hosts/profiles/station.nix;

      # 主机事实：这台 VM 上沿用安装时创建的账号。
      userName = "nixos";

      # profile 同时注入 NixOS 层与 HM 层的 _module.args。
      # 两层的模块系统各自独立，NixOS 的 _module.args 不会传给 HM。
      mkFerrinix =
        { override ? { }, withHome ? true }:
        lib.nixosSystem {
          inherit system;
          modules = [
            ./hosts/station.nix
            {
              _module.args.ferrinixProfile = lib.recursiveUpdate baseProfile override;
              _module.args.nixpkgsPaths = { inherit nixpkgs; };
            }
            home-manager.nixosModules.home-manager
            stylix.nixosModules.stylix
            ({ ... }: {
              home-manager = lib.mkIf withHome {
                useGlobalConfig = false;
                backupFileExtension = "hm-bak";
                users.${userName} = {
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
        iso = self.nixosConfigurations.installer.config.system.build.isoImage;
      };
    };
}
