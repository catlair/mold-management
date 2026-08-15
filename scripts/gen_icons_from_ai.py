"""用 AI 生成的真实感螺丝图标作为基础，生成各尺寸 PNG（PC + 移动端共用）。
输入：generated-images/A_realistic_screw_app_icon__ph_2026-08-15T12-41-15.png
输出：
  - src-tauri/icons/icon.png + 各尺寸 PNG + icon.ico
  - mold_mobile/android/app/src/main/res/mipmap-*/ic_launcher.png
  - public/favicon.png（位图备用，原 favicon.svg 也指向新设计）
"""
import os
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(
    ROOT, "generated-images", "A_realistic_screw_app_icon__ph_2026-08-15T12-41-15.png"
)
ICONS_DIR = os.path.join(ROOT, "src-tauri", "icons")

# Tauri 需要的 png 尺寸（与之前 gen_icons_pil 一致）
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

# Android 桌面图标
ANDROID_RES = os.path.join(
    ROOT, "mold_mobile", "android", "app", "src", "main", "res"
)
ANDROID_ICONS = {
    "mipmap-mdpi/ic_launcher.png": 48,
    "mipmap-hdpi/ic_launcher.png": 72,
    "mipmap-xhdpi/ic_launcher.png": 96,
    "mipmap-xxhdpi/ic_launcher.png": 144,
    "mipmap-xxxhdpi/ic_launcher.png": 192,
}

# Web favicon PNG 备用
WEB_FAVICON = os.path.join(ROOT, "public", "favicon.png")

if __name__ == "__main__":
    if not os.path.exists(SRC):
        print("source image not found:", SRC)
        raise SystemExit(1)
    base = Image.open(SRC).convert("RGBA")
    print(f"source size: {base.size}")

    # 1) Tauri icons
    for name, size in SIZES.items():
        out = base.resize((size, size), Image.LANCZOS)
        path = os.path.join(ICONS_DIR, name)
        out.save(path, "PNG")
        print(f"generated {name} ({size}x{size})")

    # 2) icon.ico（多尺寸）
    ico_sizes = [(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    base_ico = base.resize((256, 256), Image.LANCZOS)
    base_ico.save(os.path.join(ICONS_DIR, "icon.ico"), format="ICO", sizes=ico_sizes)
    print("generated icon.ico")

    # 3) Android mipmap
    for rel, size in ANDROID_ICONS.items():
        target = os.path.join(ANDROID_RES, rel)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        out = base.resize((size, size), Image.LANCZOS)
        out.save(target, "PNG")
        print(f"generated android {rel} ({size}x{size})")

    # 4) Web favicon（PNG 备用）
    favicon = base.resize((96, 96), Image.LANCZOS)
    favicon.save(WEB_FAVICON, "PNG")
    print("generated public/favicon.png")

    print("done")