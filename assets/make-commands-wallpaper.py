#!/usr/bin/env python3
"""生成 assets/commands.jpg（Xnix 常用命令速查壁纸）。

用法：python assets/make-commands-wallpaper.py
依赖 Pillow；字体走 Windows 自带 consola / msyh（换机器时改 FONTS 即可）。
背景色与 Xnix 的 gruvbox-dark-hard 主题一致，改条目只动 COLS。
"""
import os

from PIL import Image, ImageDraw, ImageFont, ImageFilter

W, H = 1920, 1080

BG_TOP = (29, 32, 33)
BG_BOT = (50, 48, 47)
FG = (235, 219, 178)
DIM = (168, 153, 132)
GREEN = (184, 187, 38)
BLUE = (131, 165, 152)
ORANGE = (215, 153, 33)
RULE = (60, 56, 54)

FONTS = {
    "mono": r"C:\Windows\Fonts\consola.ttf",
    "mono_bold": r"C:\Windows\Fonts\consolab.ttf",
    "cjk": r"C:\Windows\Fonts\msyh.ttc",
    "cjk_bold": r"C:\Windows\Fonts\msyhbd.ttc",
}

COL_W = 520
COLS = [
    (
        80,
        "系统 / 重建",
        [
            ("sudo nixos-rebuild switch --flake .#station", "重建并切换（改完配置先 eval）"),
            ("nix flake update", "更新 flake.lock（换源 / 升级）"),
            ("sudo nixos-rebuild switch --rollback", "回滚到上一个系统代"),
            ("home-manager generations", "列出用户层代，可回滚"),
            ("xnix-check", "一键体检：Hyprland / 服务 / 配色"),
            ("sudo nix-collect-garbage -d", "清理旧代（确认能回滚再跑）"),
        ],
    ),
    (
        700,
        "桌面 / Hyprland",
        [
            ("SUPER + Return", "打开 foot 终端"),
            ("SUPER + D", "fuzzel 启动器"),
            ("SUPER + Q", "关闭当前窗口"),
            ("SUPER + 1…9 / 0", "切 workspace 1…10（滚轮换页）"),
            ("SUPER + CTRL + L", "锁屏（swaylock）"),
            ("hyprctl reload", "改完 hypr 配置后重载"),
            ("hyprctl dispatch exec <cmd>", "从命令行起一个窗口"),
        ],
    ),
    (
        1320,
        "会话 / 排查",
        [
            ("systemctl --user --failed", "看用户单元哪些挂了"),
            ("sudo systemctl restart greetd", "重启登录界面"),
            ("journalctl -u greetd -b", "看本次启动的登录日志"),
            ("loginctl terminate-session $XDG_SESSION_ID", "退出当前图形会话"),
            ("systemctl status home-manager-nixos", "看 HM 激活状态"),
            ('git add -A && git commit -m "…"', "改完仓库记得提交"),
            ("git bundle create /tmp/x.bundle --all", "导出可复刻的单一文件"),
        ],
    ),
]


def main():
    img = Image.new("RGB", (W, H), BG_TOP)
    px = img.load()
    for y in range(H):
        t = y / (H - 1)
        row = tuple(int(BG_TOP[i] + (BG_BOT[i] - BG_TOP[i]) * t) for i in range(3))
        for x in range(W):
            px[x, y] = row

    glow = Image.new("L", (W, H), 0)
    ImageDraw.Draw(glow).ellipse([-300, -420, 1100, 500], fill=70)
    glow = glow.filter(ImageFilter.GaussianBlur(180))
    img = Image.composite(
        Image.new("RGB", (W, H), ORANGE), img, glow.point(lambda v: int(v * 0.18))
    )

    d = ImageDraw.Draw(img)

    def F(key, size):
        return ImageFont.truetype(FONTS[key], size)

    def fit(text, size, max_w, min_size=14):
        s = size
        while s > min_size and d.textlength(text, font=F("mono", s)) > max_w:
            s -= 1
        return F("mono", s)

    d.text((80, 64), "Xnix", font=F("mono_bold", 84), fill=FG)
    d.text((86, 178), "26.05  ·  常用命令速查", font=F("cjk", 26), fill=DIM)
    d.rectangle([80, 226, 760, 230], fill=ORANGE)
    d.text((80, 248), "改完配置先 eval，再 switch；仓库在 ~/xnix", font=F("cjk", 19), fill=DIM)

    for cx, title, items in COLS:
        d.text((cx, 300), title, font=F("cjk_bold", 27), fill=BLUE)
        d.rectangle([cx, 344, cx + COL_W, 346], fill=RULE)
        y = 380
        # 每栏条目数可能不同：按栏高压缩行距，避免最后一栏压到页脚
        step = min(84, (958 - y) // max(1, len(items)))
        for cmd, desc in items:
            d.text((cx, y), cmd, font=fit(cmd, 22, COL_W), fill=GREEN)
            d.text((cx, y + min(32, step - 24)), desc, font=F("cjk", 17), fill=DIM)
            y += step

    for x in (660, 1280):
        d.rectangle([x, 296, x + 2, 950], fill=RULE)

    d.rectangle([80, 986, 1840, 988], fill=RULE)
    d.text(
        (80, 1000),
        "~/xnix  ·  hosts/profiles/station.nix 是唯一意图面  ·  NOTES.md 记了全部偏差",
        font=F("cjk", 18),
        fill=DIM,
    )
    d.text(
        (1840 - d.textlength("Xnix Linux", font=F("mono", 18)), 1000),
        "Xnix Linux",
        font=F("mono", 18),
        fill=DIM,
    )

    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "commands.jpg")
    img.save(out, "JPEG", quality=92)
    print(out, os.path.getsize(out))


if __name__ == "__main__":
    main()
