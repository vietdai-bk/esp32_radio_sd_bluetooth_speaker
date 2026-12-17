#!/usr/bin/env python3
"""Tạo main/font.c (chữ tiếng Việt khử răng cưa 4 bit) từ font DejaVu Sans. Chạy: python3 tools/gen_font.py (cần pillow)."""
import os
from PIL import Image, ImageDraw, ImageFont

D = "/usr/share/fonts/truetype/dejavu/"
FONTS = [("font_small", D + "DejaVuSansCondensed.ttf", 16), ("font_big", D + "DejaVuSansCondensed-Bold.ttf", 23)]
CHARS = sorted(set(list(range(0x20, 0x7F)) + list(range(0xA0, 0x100)) + [0x102, 0x103, 0x110, 0x111, 0x128, 0x129, 0x168, 0x169, 0x1A0, 0x1A1,
                   0x1AF, 0x1B0] + list(range(0x1EA0, 0x1EFA)) + [0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2026]))
out = ['// Sinh tự động bởi tools/gen_font.py từ DejaVu Sans (giấy phép tự do). Không sửa tay.', '#include "font.h"']
for name, path, size in FONTS:
    f = ImageFont.truetype(path, size)
    asc, desc = f.getmetrics()
    glyphs, data = [], []
    for c in CHARS:
        x0, y0, x1, y1 = f.getbbox(chr(c))
        w, h = max(0, x1 - x0), max(0, y1 - y0)
        glyphs.append((c, len(data), w, h, x0, y0, round(f.getlength(chr(c)))))
        if w and h:
            im = Image.new("L", (w, h))
            ImageDraw.Draw(im).text((-x0, -y0), chr(c), fill=255, font=f)
            px = [v >> 4 for v in im.tobytes()]
            px += [0] * (len(px) % 2)
            data += [px[i] << 4 | px[i + 1] for i in range(0, len(px), 2)]
    out.append(f"static const uint8_t {name}_px[] = {{")
    out += ["".join(f"{v}," for v in data[i:i + 40]) for i in range(0, len(data), 40)]
    out.append(f"}};\nstatic const glyph_t {name}_g[] = {{")
    out += [f"{{{c},{o},{w},{h},{x},{y},{a}}}," for c, o, w, h, x, y, a in glyphs]
    out.append(f"}};\nconst font_t {name} = {{{asc + desc}, {len(glyphs)}, {name}_g, {name}_px}};")
    print(name, "height", asc + desc, "bytes", len(data) + 12 * len(glyphs))
open(os.path.join(os.path.dirname(__file__), "../main/font.c"), "w").write("\n".join(out) + "\n")
