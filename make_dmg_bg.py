#!/usr/bin/env python3
"""生成 NetFix DMG 窗口背景图：Apple 风格深色渐变 + 大图标 + 拖拽箭头 + 文件夹 + 中文提示。"""
from PIL import Image, ImageDraw, ImageFilter
import os, glob

W, H = 820, 480
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dmg_background.png")

# ---------- 字体探测（中文优先 STHeiti，回退 PingFang 等） ----------
from PIL import ImageFont

KNOWN_FONTS = {
    "bold": ["/System/Library/Fonts/STHeiti Medium.ttc", "/System/Library/Fonts/PingFang.ttc"],
    "reg":  ["/System/Library/Fonts/STHeiti Light.ttc", "/System/Library/Fonts/PingFang.ttc"]
}

def load_cjk_font(path, size):
    for idx in (0, 1):
        try:
            return ImageFont.truetype(path, size, index=idx)
        except Exception:
            continue
    raise RuntimeError(f"无法加载字体 {path}")

def pick_font(bold=False):
    paths = KNOWN_FONTS["bold"] if bold else KNOWN_FONTS["reg"]
    for p in paths:
        if os.path.exists(p):
            return p
    # 兜底：用 fc-list 找任何 CJK 字体
    for root in ["/System/Library/AssetsV2/com_apple_MobileAsset_Font7"]:
        for dp, _, fs in os.walk(root):
            for f in fs:
                if f.endswith((".ttc", ".ttf", ".otf")):
                    return os.path.join(dp, f)
    return None

def font(size, bold=False):
    path = pick_font(bold=bold)
    if not path:
        return ImageFont.load_default()
    try:
        return load_cjk_font(path, size)
    except Exception:
        return ImageFont.load_default()

# ---------- 圆角矩形辅助 ----------
def rounded(draw, box, r, fill=None, outline=None, width=1):
    draw.rounded_rectangle(box, radius=r, fill=fill, outline=outline, width=width)

def make_squircle(size, scale=1.0, radius_ratio=0.223):
    """生成一个 Apple squircle 圆角矩形遮罩（白色），用于裁切图标成圆角。"""
    s = int(size * scale)
    mask = Image.new("L", (s, s), 0)
    md = ImageDraw.Draw(mask)
    r = int(s * radius_ratio)
    md.rounded_rectangle([0, 0, s-1, s-1], radius=r, fill=255)
    return mask

# ---------- 背景渐变 ----------
bg = Image.new("RGB", (W, H), (0, 0, 0))
px = bg.load()
# 对角线深蓝灰 -> 近黑
c1 = (28, 33, 44)   # 左上 偏蓝灰
c2 = (11, 13, 18)   # 右下 近黑
for y in range(H):
    for x in range(W):
        t = (x / W + y / H) / 2
        r = int(c1[0] + (c2[0]-c1[0])*t)
        g = int(c1[1] + (c2[1]-c1[1])*t)
        b = int(c1[2] + (c2[2]-c1[2])*t)
        px[x, y] = (r, g, b)

draw = ImageDraw.Draw(bg, "RGBA")

# 顶部柔光
glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
gd = ImageDraw.Draw(glow)
gd.ellipse([-150, -260, W+150, 160], fill=(70, 110, 180, 40))
glow = glow.filter(ImageFilter.GaussianBlur(60))
bg = Image.alpha_composite(bg.convert("RGBA"), glow).convert("RGB")
draw = ImageDraw.Draw(bg, "RGBA")

# ---------- 标题 ----------
title = "NetFix 网络诊断与修复"
sub   = "macOS 断网自动检测与一键修复"
ft = font(30, bold=True)
tb = draw.textbbox((0, 0), title, font=ft)
tw = tb[2]-tb[0]
draw.text(((W-tw)/2, 54), title, font=ft, fill=(245, 248, 252, 255))
fs = font(16)
sb = draw.textbbox((0, 0), sub, font=fs)
sw = sb[2]-sb[0]
draw.text(((W-sw)/2, 54 + (tb[3]-tb[1]) + 8), sub, font=fs, fill=(150, 160, 175, 230))

# ---------- 左侧 NetFix 图标 ----------
icon_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "AppIcon_1024.png")
src = Image.open(icon_path).convert("RGBA")
ICON = 168
src = src.resize((ICON, ICON), Image.LANCZOS)
# 加柔和投影
shadow = Image.new("RGBA", (ICON+20, ICON+20), (0, 0, 0, 0))
sd = ImageDraw.Draw(shadow)
sd.rounded_rectangle([10, 12, ICON+10, ICON+12], radius=int(ICON*0.223), fill=(0, 0, 0, 110))
shadow = shadow.filter(ImageFilter.GaussianBlur(10))
bg.paste(shadow, (165, 168), shadow)
bg.paste(src, (170, 170), src)

# ---------- 右侧 Applications 文件夹图标（自绘 Apple 风格） ----------
FX, FY, FSZ = 560, 178, 150
# 投影
fold_sh = Image.new("RGBA", (FSZ+20, FSZ+20), (0, 0, 0, 0))
fsh = ImageDraw.Draw(fold_sh)
fsh.rounded_rectangle([8, 14, FSZ+8, FSZ+14], radius=22, fill=(0, 0, 0, 95))
fold_sh = fold_sh.filter(ImageFilter.GaussianBlur(9))
bg.paste(fold_sh, (FX-5, FY-7), fold_sh)
# 文件夹主体（淡蓝渐变圆角）
folder = Image.new("RGBA", (FSZ, FSZ), (0, 0, 0, 0))
fd = ImageDraw.Draw(folder)
# 文件夹右下角缺口的圆角矩形
body_top = 38
fd.rounded_rectangle([0, body_top, FSZ-1, FSZ-1], radius=20, fill=(120, 170, 235, 255))
fd.rounded_rectangle([0, body_top, FSZ-1, FSZ-1], radius=20, outline=(90, 140, 210, 255), width=2)
# 顶部标签（标签页）
fd.rounded_rectangle([0, 12, int(FSZ*0.45), body_top+12], radius=12, fill=(150, 195, 245, 255))
folder = folder.filter(ImageFilter.GaussianBlur(0.3))
bg.paste(folder, (FX, FY), folder)

# ---------- 中间拖拽箭头 ----------
arrow_y = FY + FSZ//2 - 10
ar_l, ar_r = 360, 540
# 画一个粗箭头（线段 + 箭头头）
draw.line([(ar_l, arrow_y), (ar_r-40, arrow_y)], fill=(200, 208, 220, 235), width=10)
ah = 26
draw.polygon([(ar_r-10, arrow_y), (ar_r-46, arrow_y-ah), (ar_r-46, arrow_y+ah)],
             fill=(200, 208, 220, 235))

# ---------- 底部提示 ----------
hint = "将 NetFix 拖入「应用程序」文件夹即可使用"
fh = font(17)
hb = draw.textbbox((0, 0), hint, font=fh)
hw = hb[2]-hb[0]
draw.text(((W-hw)/2, H-56), hint, font=fh, fill=(180, 190, 205, 255))

bg.convert("RGB").save(OUT, "PNG")
print("saved", OUT, os.path.getsize(OUT), "bytes")
