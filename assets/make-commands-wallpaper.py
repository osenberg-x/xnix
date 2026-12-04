#!/usr/bin/env python3
"""生成 assets/commands.jpg（Xnix 常用命令速查壁纸）。

用法：python assets/make-commands-wallpaper.py
依赖 Pillow；字体走 Windows 自带 consola / msyh（换机器时改 FONTS 即可）。
布局：深色渐变底 + 右下角一块约 1/4 屏的半透明面板，两栏（系统/重建、桌面/Hyprland）。
"""
import os

from PIL import Image, ImageDraw, ImageFont

W, H = 1920, 1080

BG_TOP = (29, 32, 33)
BG_BOT = (50, 48, 47)
FG = (235, 219, 178)
DIM = (168, 153, 132)
GREEN = (184, 187, 38)
BLUE = (131, 165, 152)
ORANGE = (215, 153, 33)
RULE = (80, 73, 69)

FONTS = {
    "mono": r"C:\Windows\Fonts\consola.ttf",
    "mono_bold": r"C:\Windows\Fonts\consolab.ttf",
    "cjk": r"C:\Windows\Fonts\msyh.ttc",
    "cjk_bold": r"C:\Windows\Fonts\msyhbd.ttc",
}

# 面板几何：右下角，约 0.51 x 0.55 屏 = 28% 面积
PANEL = (884, 452, 1862, 1044)

COLS = [
    {
        "x": 906,
        "w": 400,
        "step": 48,
        "title": "系统 / 重建",
        "items": [
            ("sudo nixos-rebuild switch --flake .#station", "重建并切换"),
            ("sudo nixos-rebuild test --flake .#station", "试运行，不切系统"),
            ("nix flake update", "更新 flake.lock"),
            ("sudo nixos-rebuild switch --rollback", "回滚系统代"),
            ("home-manager generations", "用户层代，可回滚"),
            ("xnix-check", "一键体检"),
            ("sudo nix-collect-garbage -d", "清理旧代"),
            ("sudo systemctl restart greetd", "重启登录界面"),
            ('git add -A && git commit -m "…"', "提交仓库"),
            ("git bundle create /tmp/x.bundle --all", "导出复刻包"),
        ],
    },
    {
        "x": 1332,
        "w": 500,
        "step": 44,
        "title": "桌面 / Hyprland",
        "items": [
            ("SUPER + Return", "终端 foot"),
            ("SUPER + D", "启动器 fuzzel"),
            ("SUPER + Q", "关窗口（SHIFT+Q 退出）"),
            ("SUPER + 1…9 / 0", "切 workspace（滚轮换页）"),
            ("SUPER + SHIFT + 1…9 / 0", "窗口移到 workspace"),
            ("SUPER + Left / Right / U I", "移动焦点"),
            ("SUPER + SHIFT + Left / Right", "移动窗口"),
            ("SUPER + CTRL + Left / Right", "调整窗口大小"),
            ("SUPER + LMB / RMB drag", "移动 / 缩放窗口"),
            ("SUPER + F / W", "全屏 / 分割切换"),
            ("SUPER + CTRL + L", "锁屏（swaylock）"),
        ],
    },
]


def gradient():
    img = Image.new("RGB", (W, H), BG_TOP)
    d = ImageDraw.Draw(img)
    for y in range(H):
        t = y / (H - 1)
        c = tuple(int(a + (b - a) * t) for a, b in zip(BG_TOP, BG_BOT))
        d.line([(0, y), (W, y)], fill=c)
    return img


def main():
    img = gradient()

    # 左上角只留一个低调的字标，不抢桌面
    d = ImageDraw.Draw(img)
    d.text((72, 58), "Xnix", font=ImageFont.truetype(FONTS["mono_bold"], 58), fill=(235, 219, 178))
    d.text((76, 128), "26.11  ·  常用命令", font=ImageFont.truetype(FONTS["cjk"], 18), fill=(120, 112, 100))

    # 半透明面板 + 细边框
    panel = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    pd = ImageDraw.Draw(panel)
    pd.rounded_rectangle(PANEL, radius=18, fill=(20, 21, 21, 208), outline=RULE, width=2)
    img = Image.alpha_composite(img.convert("RGBA"), panel).convert("RGB")

    d = ImageDraw.Draw(img)
    px0, py0, px1, py1 = PANEL
    d.text((px0 + 24, py0 + 16), "常用命令", font=ImageFont.truetype(FONTS["cjk_bold"], 21), fill=BLUE)
    tag = "Xnix Linux 26.11"
    tf = ImageFont.truetype(FONTS["mono"], 12)
    d.text((px1 - 24 - d.textlength(tag, font=tf), py0 + 24), tag, font=tf, fill=(120, 112, 100))
    d.rectangle([px0 + 24, py0 + 52, px1 - 24, py0 + 53], fill=RULE)

    def fit(text, size, max_w, min_size=10):
        s = size
        while s > min_size and d.textlength(text, font=ImageFont.truetype(FONTS["mono"], s)) > max_w:
            s -= 1
        return ImageFont.truetype(FONTS["mono"], s)

    cmd_font = ImageFont.truetype(FONTS["mono"], 16)
    desc_font = ImageFont.truetype(FONTS["cjk"], 12)

    top = py0 + 86
    for col in COLS:
        cx = col["x"]
        w = col["w"]
        d.text((cx, top - 24), col["title"], font=ImageFont.truetype(FONTS["cjk_bold"], 15), fill=ORANGE)
        y = top
        for cmd, desc in col["items"]:
            d.text((cx, y), cmd, font=fit(cmd, 16, w), fill=GREEN)
            d.text((cx, y + 21), desc, font=desc_font, fill=DIM)
            y += col["step"]

    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "commands.jpg")
    img.save(out, "JPEG", quality=93)
    print(out, os.path.getsize(out))


if __name__ == "__main__":
    main()
