# Draws the city's original wall art: billboards for made-up brands, murals and LED screen images.
#   venv/bin/python -I tools/make_art.py OUT_DIR
# Everything here is drawn from shapes and the Inter typeface (SIL Open Font License), so the images are
# our own; no real brand appears. tools/upload_art.py uploads them and writes Config/ArtAssets.lua.
import math
import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

FONTS = "/usr/share/fonts/opentype/inter/"
HEAVY = FONTS + "Inter-ExtraBold.otf"
HEAVY_I = FONTS + "InterDisplay-BoldItalic.otf"
SEMI = FONTS + "Inter-SemiBold.otf"


def font(path, size):
    return ImageFont.truetype(path, size)


def hexc(h, a=255):
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a)


def gradient(w, h, top, bottom, horizontal=False):
    im = Image.new("RGBA", (w, h))
    px = im.load()
    a, b = hexc(top), hexc(bottom)
    n = w if horizontal else h
    for i in range(n):
        t = i / max(n - 1, 1)
        c = tuple(round(a[k] + (b[k] - a[k]) * t) for k in range(4))
        if horizontal:
            for y in range(h):
                px[i, y] = c
        else:
            for x in range(w):
                px[x, i] = c
    return im


def text(im, xy, s, f, fill, anchor="mm", shadow=None, stroke=0, stroke_fill=None):
    d = ImageDraw.Draw(im)
    if shadow:
        sh = Image.new("RGBA", im.size, (0, 0, 0, 0))
        ImageDraw.Draw(sh).text((xy[0] + 6, xy[1] + 8), s, font=f, fill=shadow, anchor=anchor)
        im.alpha_composite(sh.filter(ImageFilter.GaussianBlur(4)))
    d.text(xy, s, font=f, fill=fill, anchor=anchor, stroke_width=stroke, stroke_fill=stroke_fill)


def fit(s, path, width, start):
    size = start
    while size > 10 and font(path, size).getlength(s) > width:
        size -= 2
    return font(path, size)


def glow(im, draw_fn, colour, radius=18):
    """Draws a shape twice: blurred underneath (the glow), sharp on top."""
    layer = Image.new("RGBA", im.size, (0, 0, 0, 0))
    draw_fn(ImageDraw.Draw(layer), colour)
    im.alpha_composite(layer.filter(ImageFilter.GaussianBlur(radius)))
    im.alpha_composite(layer)


# ── billboards 1024 x 512 ──
def bb_volt():
    im = gradient(1024, 512, "#1B1446", "#3B1C7A")
    d = ImageDraw.Draw(im)
    for k in range(9):  # speed stripes
        y = 60 + k * 50
        d.polygon([(0, y), (640, y - 40), (640, y - 28), (0, y + 12)], fill=hexc("#5B3BC4", 90))
    glow(im, lambda dd, c: dd.polygon([(806, 40), (700, 270), (790, 270), (730, 472), (900, 210), (806, 210), (880, 40)], fill=c), hexc("#E8FF3A"), 22)
    text(im, (360, 200), "VOLT", font(HEAVY_I, 190), hexc("#E8FF3A"), shadow=(0, 0, 0, 150))
    text(im, (360, 340), "ENERGY", font(HEAVY_I, 96), hexc("#FFFFFF"), shadow=(0, 0, 0, 150))
    text(im, (360, 440), "charge your shift", font(SEMI, 40), hexc("#C9B8FF"))
    return im


def bb_noodle():
    im = Image.new("RGBA", (1024, 512), hexc("#E8433A"))
    d = ImageDraw.Draw(im)
    for k in range(-2, 12):  # sun rays
        a0, a1 = k * 0.28, k * 0.28 + 0.14
        d.polygon([(780, 330), (780 + 900 * math.cos(a0 - math.pi), 330 + 900 * math.sin(a0 - math.pi)),
                   (780 + 900 * math.cos(a1 - math.pi), 330 + 900 * math.sin(a1 - math.pi))], fill=hexc("#F25A45"))
    d.pieslice([620, 200, 940, 520], 0, 180, fill=hexc("#FFFFFF"))  # bowl
    d.rectangle([620, 352, 940, 366], fill=hexc("#1E2124"))
    for k in range(5):  # noodles
        x = 660 + k * 56
        d.arc([x - 30, 230, x + 30, 380], 200, 340, fill=hexc("#FFD24A"), width=10)
    d.line([(700, 150), (860, 320)], fill=hexc("#7A4A2A"), width=12)  # chopsticks
    d.line([(740, 140), (880, 316)], fill=hexc("#7A4A2A"), width=12)
    d.polygon([(690, 150), (720, 96), (760, 136), (780, 80), (800, 136), (840, 96), (870, 150)], fill=hexc("#FFD24A"))  # crown
    text(im, (320, 190), "NOODLE", font(HEAVY, 140), hexc("#FFFFFF"), shadow=(120, 0, 0, 160))
    text(im, (320, 330), "KING", font(HEAVY, 150), hexc("#FFD24A"), shadow=(120, 0, 0, 160))
    text(im, (320, 444), "slurp-sized bowls · open late", font(SEMI, 34), hexc("#FFE8E0"))
    return im


def bb_surge():
    im = gradient(1024, 512, "#0F1216", "#1E2530")
    d = ImageDraw.Draw(im)
    for k in range(7):  # route chevrons
        x = 560 + k * 64
        glow(im, lambda dd, c, x=x: dd.polygon([(x, 180), (x + 40, 256), (x, 332), (x + 20, 332), (x + 60, 256), (x + 20, 180)], fill=c), hexc("#F2A33A", 255 - k * 28), 10)
    text(im, (300, 190), "SURGE", font(HEAVY_I, 150), hexc("#F2A33A"), shadow=(0, 0, 0, 180))
    text(im, (300, 320), "RUSH", font(HEAVY_I, 150), hexc("#FFFFFF"), shadow=(0, 0, 0, 180))
    text(im, (300, 440), "DRIVE · EARN · RANK UP", font(SEMI, 38), hexc("#AEB6C2"))
    d.rectangle([0, 500, 1024, 512], fill=hexc("#F2A33A"))
    return im


def bb_fresh():
    im = Image.new("RGBA", (1024, 512), hexc("#F4F1E8"))
    d = ImageDraw.Draw(im)
    d.ellipse([640, 60, 1060, 480], fill=hexc("#7CC36A"))
    for (cx, cy, r, c) in [(760, 230, 90, "#E8433A"), (880, 300, 80, "#F2A33A"), (800, 360, 70, "#FFD24A")]:  # fruit
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=hexc(c))
        d.ellipse([cx - r * 0.5, cy - r * 0.6, cx - r * 0.1, cy - r * 0.2], fill=(255, 255, 255, 110))
    d.polygon([(760, 140), (800, 110), (790, 150)], fill=hexc("#2F7A3A"))
    text(im, (320, 200), "FRESH", font(HEAVY, 150), hexc("#2F7A3A"))
    text(im, (320, 330), "MART", font(HEAVY, 150), hexc("#E8433A"))
    text(im, (320, 444), "groceries in a hurry", font(SEMI, 40), hexc("#4A5A4A"))
    return im


def bb_radio():
    im = gradient(1024, 512, "#0B3D5C", "#1E8C9A", horizontal=True)
    d = ImageDraw.Draw(im)
    for k in range(5):  # radio waves
        r = 60 + k * 55
        d.arc([800 - r, 256 - r, 800 + r, 256 + r], -50, 50, fill=hexc("#FFFFFF", 230 - k * 40), width=14)
    d.ellipse([776, 232, 824, 280], fill=hexc("#FFD24A"))
    text(im, (330, 180), "SKYLINE FM", fit("SKYLINE FM", HEAVY, 580, 110), hexc("#FFFFFF"), shadow=(0, 0, 0, 120))
    text(im, (330, 310), "101.3", font(HEAVY_I, 150), hexc("#FFD24A"), shadow=(0, 0, 0, 120))
    text(im, (330, 440), "the city's drive-time hits", font(SEMI, 36), hexc("#D8F2F2"))
    return im


def bb_pixel():
    im = gradient(1024, 512, "#FF5FA2", "#7B5CFF", horizontal=True)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([720, 40, 920, 472], 40, fill=hexc("#1E2124"))
    d.rounded_rectangle([736, 70, 904, 440], 26, fill=hexc("#3FD6E8"))
    for k in range(6):
        d.rectangle([760 + (k % 3) * 46, 110 + (k // 3) * 60, 796 + (k % 3) * 46, 146 + (k // 3) * 60], fill=hexc("#FFFFFF", 200))
    text(im, (340, 200), "PIXEL", font(HEAVY_I, 160), hexc("#FFFFFF"), shadow=(60, 0, 90, 150))
    text(im, (340, 330), "PHONES", font(HEAVY_I, 110), hexc("#1E2124"))
    text(im, (340, 440), "the X12 is here", font(SEMI, 40), hexc("#FFFFFF"))
    return im


# ── murals 1024 x 1024 (painted walls) ──
def mural_sunset():
    im = gradient(1024, 1024, "#FF5E7E", "#FFC15E")
    d = ImageDraw.Draw(im)
    d.ellipse([262, 300, 762, 800], fill=hexc("#FFE9A8"))
    for k in range(6):  # sun stripes
        y = 600 + k * 34
        d.rectangle([0, y, 1024, y + 12 + k * 3], fill=hexc("#FF7E6B"))
    for k in range(5):  # sea waves
        y = 800 + k * 46
        pts = [(x, y + 16 * math.sin(x / 60 + k)) for x in range(0, 1025, 16)]
        d.polygon(pts + [(1024, 1024), (0, 1024)], fill=hexc(["#2EC4B6", "#22A6A0", "#178A8C", "#0F6E78", "#0B5564"][k]))
    for (x, s) in [(140, 1.0), (880, 0.8)]:  # palm silhouettes
        d.line([(x, 1024), (x + 30 * s, 560 * s + 1024 * (1 - s) * 0.6)], fill=hexc("#3A1F3D"), width=int(22 * s))
        top = (x + 30 * s, 560 * s + 1024 * (1 - s) * 0.6)
        for a in range(0, 360, 45):
            r = math.radians(a)
            d.line([top, (top[0] + 150 * s * math.cos(r), top[1] + 60 * s * math.sin(r) + 40 * s)], fill=hexc("#3A1F3D"), width=int(18 * s))
    text(im, (512, 180), "SURGE CITY", fit("SURGE CITY", HEAVY_I, 900, 170), hexc("#FFFFFF"), shadow=(120, 20, 60, 160))
    return im


def mural_geo():
    im = Image.new("RGBA", (1024, 1024), hexc("#20243A"))
    d = ImageDraw.Draw(im)
    cols = ["#FF6F61", "#2EC4B6", "#F2A33A", "#9B6BFF", "#FF4FA3", "#3FD6E8"]
    for k in range(18):  # big overlapping triangles and circles
        c = hexc(cols[k % len(cols)], 230)
        x, y = (k * 197) % 1024, (k * 331) % 1024
        if k % 3 == 0:
            d.ellipse([x - 120, y - 120, x + 120, y + 120], fill=c)
        elif k % 3 == 1:
            d.polygon([(x, y - 170), (x + 160, y + 110), (x - 160, y + 110)], fill=c)
        else:
            d.rectangle([x - 90, y - 90, x + 90, y + 90], fill=c)
    for k in range(-10, 20):
        d.line([(k * 80, 0), (k * 80 + 1024, 1024)], fill=(255, 255, 255, 40), width=6)
    return im


def mural_waves():
    im = Image.new("RGBA", (1024, 1024), hexc("#0E5A8A"))
    d = ImageDraw.Draw(im)
    cols = ["#1E7FB8", "#3FA9D6", "#7FD3EE", "#FFFFFF"]
    for k in range(14):  # big curling waves, row by row
        y = 80 + k * 70
        c = hexc(cols[k % 4])
        for x0 in range(-200, 1200, 260):
            d.pieslice([x0, y - 60, x0 + 260, y + 200], 180, 360, fill=c)
            d.ellipse([x0 + 150, y + 10, x0 + 230, y + 90], fill=hexc("#0E5A8A"))
    d.ellipse([700, 90, 900, 290], fill=hexc("#FFD24A"))
    return im


def mural_neon():
    im = Image.new("RGBA", (1024, 1024), hexc("#14101F"))
    for k, c in enumerate(["#FF4FA3", "#3FD6E8", "#9B6BFF", "#FFB347"]):  # neon rings and a lightning bolt
        r = 140 + k * 90
        glow(im, lambda dd, col, r=r: dd.ellipse([512 - r, 512 - r, 512 + r, 512 + r], outline=col, width=14), hexc(c), 16)
    glow(im, lambda dd, col: dd.polygon([(540, 300), (440, 540), (520, 540), (470, 740), (610, 470), (530, 470), (590, 300)], fill=col), hexc("#FFFFFF"), 24)
    text(im, (512, 900), "NEON MARKET", fit("NEON MARKET", HEAVY_I, 820, 110), hexc("#FF4FA3"), stroke=2, stroke_fill=hexc("#FFFFFF"))
    return im


# ── LED screens 1024 x 512 (lit, no shading) ──
def led_city():
    im = gradient(1024, 512, "#2A0E4A", "#E8436A", horizontal=True)
    d = ImageDraw.Draw(im)
    for k in range(14):  # skyline
        x, h = k * 76, 80 + (k * 53) % 170
        d.rectangle([x, 512 - h, x + 62, 512], fill=hexc("#16082A"))
        for y in range(512 - h + 14, 500, 26):
            for wx in (x + 10, x + 34):
                if (wx + y) % 3:
                    d.rectangle([wx, y, wx + 12, y + 10], fill=hexc("#FFD24A", 200))
    text(im, (512, 150), "WELCOME TO SURGE CITY", fit("WELCOME TO SURGE CITY", HEAVY_I, 940, 90), hexc("#FFFFFF"), shadow=(0, 0, 0, 160))
    return im


def led_arcade():
    im = Image.new("RGBA", (1024, 512), hexc("#0A0A14"))
    d = ImageDraw.Draw(im)
    for x in range(0, 1024, 32):  # pixel grid
        d.line([(x, 0), (x, 512)], fill=hexc("#1A1A33"))
    for y in range(0, 512, 32):
        d.line([(0, y), (1024, y)], fill=hexc("#1A1A33"))
    for (x, y, c) in [(120, 120, "#FF4FA3"), (880, 380, "#3FD6E8"), (860, 110, "#FFD24A"), (150, 400, "#9B6BFF")]:  # pixel ghosts
        for k in range(16):
            if k not in (3, 12):
                d.rectangle([x + (k % 4) * 16, y + (k // 4) * 16, x + (k % 4) * 16 + 14, y + (k // 4) * 16 + 14], fill=hexc(c))
    glow(im, lambda dd, c: dd.text((512, 220), "ARCADE", font=font(HEAVY_I, 170), fill=c, anchor="mm"), hexc("#3FD6E8"), 14)
    text(im, (512, 370), "HIGH SCORES · OPEN LATE", font(SEMI, 46), hexc("#FFD24A"))
    return im


def led_ride():
    im = gradient(1024, 512, "#11161C", "#232B36")
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([700, 60, 940, 452], 34, fill=hexc("#F2A33A"))
    d.rounded_rectangle([720, 90, 920, 420], 20, fill=hexc("#11161C"))
    d.ellipse([790, 170, 850, 230], fill=hexc("#F2A33A"))
    d.polygon([(790, 210), (850, 210), (820, 280)], fill=hexc("#F2A33A"))
    text(im, (340, 170), "NEED A RIDE?", fit("NEED A RIDE?", HEAVY_I, 600, 100), hexc("#FFFFFF"))
    text(im, (340, 300), "TAP · RIDE · ARRIVE", fit("TAP · RIDE · ARRIVE", HEAVY, 600, 64), hexc("#F2A33A"))
    text(im, (340, 400), "drivers wanted at the Hub", font(SEMI, 36), hexc("#AEB6C2"))
    return im


ART = {
    "Billboard_Volt": bb_volt, "Billboard_Noodle": bb_noodle, "Billboard_Surge": bb_surge, "Billboard_Fresh": bb_fresh,
    "Billboard_Radio": bb_radio, "Billboard_Pixel": bb_pixel,
    "Mural_Sunset": mural_sunset, "Mural_Geo": mural_geo, "Mural_Waves": mural_waves, "Mural_Neon": mural_neon,
    "Screen_City": led_city, "Screen_Arcade": led_arcade, "Screen_Ride": led_ride,
}

if __name__ == "__main__":
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for name, fn in ART.items():
        im = fn().convert("RGB")
        assert im.size in ((1024, 512), (1024, 1024)), (name, im.size)
        im.save(os.path.join(out, name + ".png"))
        print("ok", name, im.size)
