"""从 src-tauri/icons/icon.svg 生成各尺寸 PNG 图标（对齐 Tauri icons 目录）。
用法：python scripts/gen_icons.py
"""
import io
import os
import sys

import cairosvg

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "src-tauri", "icons", "icon.svg")
ICONS_DIR = os.path.join(ROOT, "src-tauri", "icons")

SIZES = {
    "32x32.png": 32,
    "64x64.png": 64,
    "128x128.png": 128,
    "128x128@2x.png": 256,
    "icon.png": 512,
    "Square30x30Logo.png": 30,
    "Square44x44Logo.png": 44,
    "Square71x71Logo.png": 71,
    "Square89x89Logo.png": 89,
    "Square107x107Logo.png": 107,
    "Square142x142Logo.png": 142,
    "Square150x150Logo.png": 150,
    "Square284x284Logo.png": 284,
    "Square310x310Logo.png": 310,
    "StoreLogo.png": 50,
}

if __name__ == "__main__":
    if not os.path.exists(SRC):
        print("icon.svg not found:", SRC)
        sys.exit(1)
    for name, size in SIZES.items():
        png = cairosvg.svg2png(url=SRC, output_width=size, output_height=size)
        out = os.path.join(ICONS_DIR, name)
        with open(out, "wb") as f:
            f.write(png)
        print(f"generated {name} ({size}x{size}) -> {os.path.getsize(out)} bytes")
    print("done")
