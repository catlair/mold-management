"""临时脚本：将生成的 app 图标缩放为 PWA 所需尺寸（192/512 + maskable + favicon）。用完即删。"""
import os
from PIL import Image

SRC = r"c:\Users\Administrator\mold-management\mold_mobile\web\icons-src"
OUT = r"c:\Users\Administrator\mold-management\mold_mobile\web\icons"
os.makedirs(OUT, exist_ok=True)

src_file = os.path.join(SRC, os.listdir(SRC)[0])
img = Image.open(src_file).convert("RGBA")
print("source:", img.size)

def crop_square(im):
    w, h = im.size
    s = min(w, h)
    left = (w - s) // 2
    top = (h - s) // 2
    return im.crop((left, top, left + s, top + s))

def save_resized(im, name, size):
    out = im.resize((size, size), Image.LANCZOS)
    path = os.path.join(OUT, name)
    out.save(path, "PNG")
    print("saved:", name, out.size)

square = crop_square(img)

# any-purpose icons (full-bleed)
save_resized(square, "Icon-192.png", 192)
save_resized(square, "Icon-512.png", 512)

# maskable: content within safe zone (80% center), background solid
bg = Image.new("RGBA", square.size, (61, 111, 224, 255))
inner = square.copy()
inner.putalpha(inner.getchannel("A").point(lambda a: int(a * 0.9)))
w, h = inner.size
# shrink to 78% and center on solid bg
ratio = 0.78
scaled = inner.resize((int(w * ratio), int(h * ratio)), Image.LANCZOS)
bg.paste(scaled, ((w - scaled.size[0]) // 2, (h - scaled.size[1]) // 2), scaled)
save_resized(bg, "Icon-maskable-192.png", 192)
save_resized(bg, "Icon-maskable-512.png", 512)

# favicon 32px
fav = square.resize((32, 32), Image.LANCZOS)
fav.save(os.path.join(OUT, "..", "favicon.png"), "PNG")
print("saved: favicon.png", fav.size)
print("done")
