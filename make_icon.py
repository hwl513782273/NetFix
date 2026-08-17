#!/usr/bin/env python3
# make_icon.py —— 生成 NetFix 的 macOS 图标（Apple HIG 风格）
# 蓝→青渐变圆角方块 + 白色 WiFi 信号 + 绿色对勾徽章（表示网络已修复）
import os
import numpy as np
from PIL import Image, ImageDraw

S = 1024
OUT = os.path.dirname(os.path.abspath(__file__))
ICONSET = os.path.join(OUT, "AppIcon.iconset")

# ---------- 1. 渐变底色（对角线：蓝 #0a6cff → 青 #00c8b8）----------
top = np.array([10, 108, 255], dtype=np.float32)
bot = np.array([0, 200, 184], dtype=np.float32)
yy, xx = np.mgrid[0:S, 0:S]
t = (xx + yy) / (2 * S)            # 0..1 对角线
grad = top * (1 - t[..., None]) + bot * t[..., None]
grad = grad.astype(np.uint8)
grad_img = Image.fromarray(grad, "RGB")

# ---------- 2. 圆角方块蒙版（squircle，圆角半径 ~22.5%）----------
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, S, S], radius=int(S * 0.225), fill=255)

icon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
icon.paste(grad_img, (0, 0), mask)

# ---------- 3. WiFi 信号（白色，三个上弧 + 中心点）----------
d = ImageDraw.Draw(icon)
cx, cy = 512, 650
white = (255, 255, 255, 255)
for R, W in [(300, 46), (218, 46), (138, 46)]:
    d.arc([cx - R, cy - R, cx + R, cy + R], 180, 360, fill=white, width=W)
d.ellipse([cx - 32, cy - 32, cx + 32, cy + 32], fill=white)

# ---------- 4. 绿色对勾徽章（右下角，表示已修复）----------
bx, by, br = 842, 842, 98
d.ellipse([bx - br, by - br, bx + br, by + br], fill=(52, 199, 89, 255))   # #34c759
# 白色描边环，增强与背景分离
d.ellipse([bx - br, by - br, bx + br, by + br], outline=(255, 255, 255, 230), width=10)
# 对勾
d.line([(806, 848), (834, 878)], fill=white, width=26, joint="curve")
d.line([(834, 878), (884, 812)], fill=white, width=26, joint="curve")

# ---------- 5. 保存 1024 主图 ----------
master = os.path.join(OUT, "AppIcon_1024.png")
icon.save(master)

# ---------- 6. 生成 iconset 全套尺寸 ----------
sizes = {
    "icon_16x16.png": 16,
    "icon_16x16@2x.png": 32,
    "icon_32x32.png": 32,
    "icon_32x32@2x.png": 64,
    "icon_128x128.png": 128,
    "icon_128x128@2x.png": 256,
    "icon_256x256.png": 256,
    "icon_256x256@2x.png": 512,
    "icon_512x512.png": 512,
    "icon_512x512@2x.png": 1024,
}
os.makedirs(ICONSET, exist_ok=True)
for name, sz in sizes.items():
    img = icon.resize((sz, sz), Image.LANCZOS)
    img.save(os.path.join(ICONSET, name))

print("已生成:", master)
print("iconset 目录:", ICONSET)
print("尺寸:", sorted(set(sizes.values())))
