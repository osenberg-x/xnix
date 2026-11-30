{
  # 这不是 NixOS option，是普通 attrset：fnix 写回时没有类型/优先级陷阱
  hostname = "station";
  timezone = "Asia/Shanghai";
  locale = "zh_CN.UTF-8";

  desktop = {
    compositor = "hyprland";        # "hyprland" | "wayfire" | "sway" | "none"
    keymap = "omarchy-like";        # 对应 home/keybinds/<name>.nix
    configType = "hyprlang";        # 必须显式：HM 默认随 home.stateVersion 漂到 "lua"
    notifications = "mako";         # "mako" | "swaync" | "none"
    launcher = "fuzzel";            # "fuzzel" | "anyrun" | "none"
    # "hyprpaper" | "swaybg"。本 VM 的 vmwgfx 没有显式 DRM modifier，
    # hyprpaper 0.8.4 的 dmabuf attach 会被 Hyprland 0.55.4 拒掉 → 用 swaybg。
    wallpaper = "swaybg";
    # "regreet" | "tuigreet" | "none"。greetd + ReGreet（都是 Rust）在 cage 里跑。
    loginManager = "regreet";
  };

  theming = {
    enable = true;
    wallpaper = ../../assets/wallpaper.jpg;   # 相对**本文件**（在 hosts/profiles/），不是相对 flake 根
    scheme = "gruvbox-dark-hard";             # pkgs.base16-schemes 里的主题名
  };

  # 声明式装包入口：`ferrinix install <pkg>` 就是往这里加一行
  apps = [ "firefox" "git" "curl" "helix" ];
}
