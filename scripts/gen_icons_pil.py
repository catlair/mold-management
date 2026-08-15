"""用 PIL 绘制精致的「螺丝」应用图标。
设计：
- 蓝色渐变圆角方块背景
- 金属感圆头螺丝（盘头 pan head）
- 顶部高光、底部阴影，立体感强
- 细密螺纹斜线
- 纤细十字槽（带深度阴影）
"""
import math
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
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

# 品牌色（蓝渐变）
C_BG_TOP = (64, 158, 255)
C_BG_BOT = (36, 99, 200)
# 金属色
C_METAL_HI = (255, 255, 255)
C_METAL_LIGHT = (228, 234, 242)
C_METAL_MID = (170, 182, 196)
C_METAL_DARK = (105, 118, 132)
C_METAL_DEEP = (60, 72, 86)
# 螺纹凹槽色（用背景蓝）
C_THREAD = (52, 116, 210)


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def vertical_gradient(d, x0, y0, x1, y1, top, bot):
    """在矩形内填充垂直渐变。"""
    h = int(y1 - y0)
    for i in range(h + 1):
        t = i / max(h, 1)
        c = lerp(top, bot, t)
        d.line([(int(x0), int(y0) + i), (int(x1), int(y0) + i)], fill=c)


def draw_icon(size):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img, "RGBA")
    S = lambda v: v * size  # 归一化坐标 -> 像素

    # === 背景：圆角方块 + 垂直渐变 ===
    bg_pad = S(0.03)
    radius = S(0.22)
    d.rounded_rectangle(
        [bg_pad, bg_pad, size - bg_pad, size - bg_pad],
        radius=radius,
        fill=C_BG_TOP,
    )
    # 覆盖渐变（圆角内）
    bg_box = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bg_box)
    bd.rounded_rectangle(
        [bg_pad, bg_pad, size - bg_pad, size - bg_pad],
        radius=radius,
        fill=C_BG_BOT,
    )
    # 用蒙版绘制垂直渐变（顶部亮、底部暗）
    for y in range(int(bg_pad), int(size - bg_pad)):
        t = (y - bg_pad) / (size - 2 * bg_pad)
        c = lerp(C_BG_TOP, C_BG_BOT, t)
        d.line([(int(bg_pad), y), (int(size - bg_pad), y)], fill=c)
    # 顶部轻微高光带
    hi_box = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    hd = ImageDraw.Draw(hi_box)
    hd.rounded_rectangle(
        [bg_pad, bg_pad, size - bg_pad, size - bg_pad],
        radius=radius,
        outline=(255, 255, 255, 60),
        width=max(1, int(S(0.008))),
    )
    img.alpha_composite(hi_box)

    # === 螺丝参数（归一化坐标，整体放大、紧凑居中） ===
    cx = 0.5
    # 螺头：宽 0.56，宽度比螺杆大
    head_left = cx - 0.28
    head_right = cx + 0.28
    head_top_y = 0.13
    head_mid_y = 0.34
    head_bot_y = 0.40
    # 螺杆：宽 0.24，从螺头下方延伸
    shaft_x0 = cx - 0.12
    shaft_x1 = cx + 0.12
    shaft_top_y = head_bot_y + 0.04   # 避开螺头半圆下沿
    shaft_bot_y = 0.84
    tip_radius = 0.05

    # === 螺头：圆顶 + 直边（盘头螺丝 pan head） ===
    # 整体底色（用浅一点的金属色，更亮）
    # 顶部半圆（圆顶）
    d.pieslice(
        [S(head_left), S(head_top_y), S(head_right), S(head_mid_y + (head_mid_y - head_top_y))],
        start=180, end=360,
        fill=(238, 243, 248),
    )
    # 直边部分
    d.rectangle(
        [S(head_left), S(head_mid_y), S(head_right), S(head_bot_y)],
        fill=(238, 243, 248),
    )
    # 头部底部柔和暗影（金属厚度感，极轻）
    shadow_h = 0.006
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(shadow)
    for i in range(int(S(shadow_h))):
        a = int(90 * (1 - i / S(shadow_h)))
        sdraw.rectangle(
            [S(head_left), S(head_bot_y - shadow_h) + i,
             S(head_right), S(head_bot_y - shadow_h) + i + 1],
            fill=(100, 112, 128, a),
        )
    img.alpha_composite(shadow)
    # 头部顶部高光（白色弧形）
    hl = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    hd2 = ImageDraw.Draw(hl)
    hd2.ellipse(
        [S(cx - 0.18), S(head_top_y + 0.02), S(cx + 0.18), S(head_mid_y - 0.02)],
        fill=(255, 255, 255, 170),
    )
    img.alpha_composite(hl)
    # 顶部更亮的小高光
    hl2 = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    hd3 = ImageDraw.Draw(hl2)
    hd3.ellipse(
        [S(cx - 0.12), S(head_top_y + 0.04), S(cx + 0.05), S(head_top_y + 0.10)],
        fill=(255, 255, 255, 230),
    )
    img.alpha_composite(hl2)
    # 头部右侧暗影（增加立体感）
    rs = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rs)
    rd.pieslice(
        [S(head_left), S(head_top_y), S(head_right), S(head_mid_y + (head_mid_y - head_top_y))],
        start=270, end=360,
        fill=(60, 72, 86, 60),
    )
    img.alpha_composite(rs)

    # === 十字槽（纤细、带深度阴影） ===
    slot_w = 0.04   # 槽宽（窄）
    slot_h = 0.16   # 槽长（占螺头高度大部分）
    slot_cx = cx
    slot_cy = head_top_y + 0.10  # 偏上
    # 阴影（稍偏移，营造深度）
    sh_offset = S(0.006)
    sh = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sh)
    sd.rectangle(
        [S(slot_cx - slot_w / 2) + sh_offset, S(slot_cy),
         S(slot_cx + slot_w / 2) + sh_offset, S(slot_cy + slot_h)],
        fill=(0, 0, 0, 130),
    )
    sd.rectangle(
        [S(slot_cx - slot_h / 2) + sh_offset, S(slot_cy + slot_w / 2 - slot_w / 2),
         S(slot_cx + slot_h / 2) + sh_offset, S(slot_cy + slot_w / 2 + slot_w / 2)],
        fill=(0, 0, 0, 130),
    )
    img.alpha_composite(sh)
    # 槽主体（深色，几乎黑）
    d.rectangle(
        [S(slot_cx - slot_w / 2), S(slot_cy),
         S(slot_cx + slot_w / 2), S(slot_cy + slot_h)],
        fill=C_METAL_DEEP,
    )
    d.rectangle(
        [S(slot_cx - slot_h / 2), S(slot_cy + slot_w / 2),
         S(slot_cx + slot_h / 2), S(slot_cy + slot_w + slot_w / 2)],
        fill=C_METAL_DEEP,
    )

    # === 螺杆 ===
    # 横向渐变（中间亮、两侧暗，体现圆柱立体感）
    shaft_h = int(S(shaft_bot_y - shaft_top_y))
    for x_off in range(int(S(shaft_x0)), int(S(shaft_x1))):
        t = (x_off - S(shaft_x0)) / (S(shaft_x1) - S(shaft_x0))
        # 中间最亮，两侧较暗
        if t < 0.5:
            shade = t * 2
        else:
            shade = (1 - t) * 2
        # 顶部到底部：略变暗
        for y_off in range(int(S(shaft_top_y)), int(S(shaft_bot_y) - tip_radius)):
            yt = (y_off - S(shaft_top_y)) / max(shaft_h, 1)
            # 综合：亮度的中央高光 + 顶部稍亮、底部稍暗
            base_v = 0.85 + 0.15 * (1 - yt)  # 顶部更亮
            v = base_v * (0.55 + 0.45 * shade)  # 中央更亮
            col = lerp(C_METAL_DARK, C_METAL_HI, min(max(v, 0.4), 1.0))
            d.point((x_off, y_off), fill=col)
    # 螺尖（圆弧底部）
    tip_top_y = shaft_bot_y - tip_radius * 2
    d.pieslice(
        [S(shaft_x0), S(tip_top_y), S(shaft_x1), S(shaft_bot_y)],
        start=180, end=360,
        fill=C_METAL_LIGHT,
    )

    # === 螺纹斜线（明显倾斜，每道凸起+凹槽感） ===
    thread_step = 0.038   # 螺距
    thread_thick = 0.010  # 凹槽粗
    thread_color = C_THREAD
    pad_x = 0.014  # 螺杆内边距
    y = shaft_top_y + 0.010
    slope = thread_step * 0.6  # 更大斜率，让螺纹更明显倾斜
    while y < shaft_bot_y - tip_radius * 1.5:
        x0 = shaft_x0 + pad_x
        x1 = shaft_x1 - pad_x
        y_end = y - slope
        # 斜线起点 y 比终点 y 大（从左下到右上倾斜）
        d.line(
            [(S(x0), S(y)), (S(x1), S(y_end))],
            fill=thread_color,
            width=max(1, int(S(thread_thick))),
        )
        y += thread_step

    # === 螺丝整体阴影（贴在螺头/螺杆下方）增加悬浮感 ===
    sh_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sd2 = ImageDraw.Draw(sh_layer)
    sd2.ellipse(
        [S(cx - 0.22), S(head_bot_y + 0.012), S(cx + 0.22), S(head_bot_y + 0.030)],
        fill=(20, 30, 50, 70),
    )
    img.alpha_composite(sh_layer)

    return img


# Android 桌面图标（mipmap 各密度）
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

def draw_simple_icon(size):
    """小尺寸简化版：粗轮廓+大槽+无螺纹（避免缩放后细节糊在一起）。"""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img, "RGBA")
    S = lambda v: v * size

    # 背景
    bg_pad = S(0.03)
    radius = S(0.22)
    for y in range(int(bg_pad), int(size - bg_pad)):
        t = (y - bg_pad) / (size - 2 * bg_pad)
        c = lerp(C_BG_TOP, C_BG_BOT, t)
        d.line([(int(bg_pad), y), (int(size - bg_pad), y)], fill=c)

    # 螺丝（简化）
    cx = 0.5
    # 螺头
    head_left = cx - 0.28
    head_right = cx + 0.28
    head_top_y = 0.14
    head_mid_y = 0.34
    head_bot_y = 0.42
    # 螺杆
    shaft_x0 = cx - 0.11
    shaft_x1 = cx + 0.11
    shaft_top_y = head_bot_y + 0.02
    shaft_bot_y = 0.86
    tip_radius = 0.05

    # 螺头整体
    d.pieslice(
        [S(head_left), S(head_top_y), S(head_right),
         S(head_mid_y + (head_mid_y - head_top_y))],
        start=180, end=360,
        fill=(238, 243, 248),
    )
    d.rectangle(
        [S(head_left), S(head_mid_y), S(head_right), S(head_bot_y)],
        fill=(238, 243, 248),
    )
    # 螺杆（中央亮、两侧暗，简化为两个色块）
    d.rectangle(
        [S(shaft_x0), S(shaft_top_y), S(shaft_x1), S(shaft_bot_y - tip_radius * 2)],
        fill=(200, 210, 222),
    )
    # 中央亮带
    mid_w = (shaft_x1 - shaft_x0) * 0.35
    d.rectangle(
        [S(cx - mid_w / 2), S(shaft_top_y), S(cx + mid_w / 2), S(shaft_bot_y - tip_radius * 2)],
        fill=(245, 248, 252),
    )
    # 螺尖
    d.pieslice(
        [S(shaft_x0), S(shaft_bot_y - tip_radius * 2), S(shaft_x1), S(shaft_bot_y)],
        start=180, end=360,
        fill=(238, 243, 248),
    )
    # 十字槽（粗、清晰）
    slot_w = 0.05
    slot_h = 0.18
    slot_cy = head_top_y + 0.10
    d.rectangle(
        [S(cx - slot_w / 2), S(slot_cy), S(cx + slot_w / 2), S(slot_cy + slot_h)],
        fill=C_METAL_DEEP,
    )
    d.rectangle(
        [S(cx - slot_h / 2), S(slot_cy + slot_w / 2),
         S(cx + slot_h / 2), S(slot_cy + slot_w + slot_w / 2)],
        fill=C_METAL_DEEP,
    )
    return img


if __name__ == "__main__":
    base = draw_icon(512)
    for name, size in SIZES.items():
        if size <= 64:
            # 小尺寸用简化版（避免螺纹模糊成一片）
            out = draw_simple_icon(size)
        elif size == 512:
            out = base
        else:
            out = base.resize((size, size), Image.LANCZOS)
        path = os.path.join(ICONS_DIR, name)
        out.save(path, "PNG")
        print(f"generated {name} ({size}x{size})")
    for rel, size in ANDROID_ICONS.items():
        target = os.path.join(ANDROID_RES, rel)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        if size <= 64:
            out = draw_simple_icon(size)
        else:
            out = base.resize((size, size), Image.LANCZOS)
        out.save(target, "PNG")
        print(f"generated android {rel} ({size}x{size})")
    print("done")