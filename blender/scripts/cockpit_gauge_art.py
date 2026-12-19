"""
Instrument art for the cockpit screens (cockpit_gauges.py places them).
    python -I cockpit_gauge_art.py [preview_dir]
Writes blender/exports/cockpits/gauges/<ui>_face.png (the static faces the game shows under its live needles and
numbers) and needle.png; with preview_dir, also <Class>_<id>.png: each screen as the game draws it at one moment
(88 km/h, 3rd gear, 62% revs), for cockpit_render.py GAUGES=<preview_dir>.
Fonts: Inter (SIL OFL), drawn into the images.
"""
import math
import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "exports", "cockpits", "gauges")
FD = "/usr/share/fonts/opentype/inter/"
SS = 3                                    # supersampling


def font(w, px):
    return ImageFont.truetype(FD + {"b": "Inter-Bold.otf", "s": "Inter-SemiBold.otf", "m": "Inter-Medium.otf",
                                    "l": "Inter-Light.otf", "x": "InterDisplay-Bold.otf",
                                    "serif": "../../truetype/dejavu/DejaVuSerif-Bold.ttf"}[w], int(px * SS))


class Canvas:
    def __init__(self, w, h, bg=(0, 0, 0, 0)):
        self.w, self.h = w, h
        self.im = Image.new("RGBA", (w * SS, h * SS), bg)
        self.d = ImageDraw.Draw(self.im)

    def p(self, x, y):
        return x * SS, y * SS

    def arc(self, cx, cy, r, a0, a1, col, width):
        """a0 -> a1 in dial degrees: 0 = straight up, clockwise positive."""
        box = [(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS]
        self.d.arc(box, a0 - 90, a1 - 90, fill=col, width=max(1, int(width * SS)))

    def tick(self, cx, cy, r0, r1, a, col, width):
        s, c = math.sin(math.radians(a)), -math.cos(math.radians(a))
        self.d.line([self.p(cx + s * r0, cy + c * r0), self.p(cx + s * r1, cy + c * r1)], fill=col,
                    width=max(1, int(width * SS)))

    def text(self, x, y, s, f, col, anchor="mm"):
        self.d.text(self.p(x, y), s, font=f, fill=col, anchor=anchor)

    def glow(self, radius=6):
        g = self.im.filter(ImageFilter.GaussianBlur(radius * SS))
        self.im = Image.alpha_composite(g, self.im)
        self.d = ImageDraw.Draw(self.im)

    def paste(self, other):
        self.im = Image.alpha_composite(self.im, other.im)
        self.d = ImageDraw.Draw(self.im)

    def save(self, path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        self.im.resize((self.w, self.h), Image.LANCZOS).save(path)


SWEEP = (-135, 135)                       # every analog dial: 270 degrees, zero at lower left


def dial_angle(frac):
    return SWEEP[0] + (SWEEP[1] - SWEEP[0]) * max(0.0, min(1.0, frac))


def analog_dial(cv, cx, cy, r, top, major, minor, label, unit, red=None, ink=(236, 236, 232, 255),
                accent=(255, 120, 40, 255), numerals="s"):
    """A classic dial: minor and major ticks, numerals, a red zone from `red` (a fraction) to the end."""
    if red is not None:
        cv.arc(cx, cy, r * 0.93, dial_angle(red), SWEEP[1], (220, 40, 30, 255), r * 0.07)
    n = int(round(top / minor))
    for i in range(n + 1):
        v = i * minor
        a = dial_angle(v / top)
        big = abs(v / major - round(v / major)) < 1e-6
        cv.tick(cx, cy, r * (0.80 if big else 0.87), r * 0.97, a, ink, r * (0.035 if big else 0.015))
        if big:
            s, c = math.sin(math.radians(a)), -math.cos(math.radians(a))
            cv.text(cx + s * r * 0.64, cy + c * r * 0.64, f"{v:g}", font(numerals, r * 0.16), ink)
    cv.text(cx, cy + r * 0.40, label, font("m", r * 0.11), (170, 170, 165, 255))
    cv.text(cx, cy + r * 0.56, unit, font("l", r * 0.09), (150, 150, 145, 255))


def needle(cv, cx, cy, r, frac, col=(255, 110, 30, 255)):
    a = math.radians(dial_angle(frac))
    s, c = math.sin(a), -math.cos(a)
    px, py = -c, s
    tip = (cx + s * r * 0.94, cy + c * r * 0.94)
    tail = (cx - s * r * 0.16, cy - c * r * 0.16)
    w = r * 0.028
    cv.d.polygon([cv.p(tail[0] + px * w, tail[1] + py * w), cv.p(tip[0] + px * w * 0.3, tip[1] + py * w * 0.3),
                  cv.p(tip[0] - px * w * 0.3, tip[1] - py * w * 0.3), cv.p(tail[0] - px * w, tail[1] - py * w)],
                 fill=col)
    cv.d.ellipse([cv.p(cx - r * 0.07, cy - r * 0.07), cv.p(cx + r * 0.07, cy + r * 0.07)], fill=(25, 25, 25, 255),
                 outline=(90, 90, 90, 255), width=SS * 2)


NOW = {"kmh": 88, "rev": 0.62, "gear": 3}


# ----------------------------------------------------------------------------- Economy: two analog dials
def analog2(live):
    cv = Canvas(1024, 328, (10, 10, 11, 255))
    for cx, top, maj, mn, lab, unit, red in ((262, 8, 1, 0.5, "x1000", "r/min", 6.5 / 8),
                                             (762, 240, 40, 10, "", "km/h", None)):
        cv.d.ellipse([cv.p(cx - 158, 164 - 158), cv.p(cx + 158, 164 + 158)], fill=(18, 18, 19, 255),
                     outline=(60, 60, 62, 255), width=SS * 3)
        analog_dial(cv, cx, 164, 150, top, maj, mn, lab, unit, red)
    if live:
        g = Canvas(1024, 328)
        needle(g, 262, 164, 150, NOW["rev"])
        needle(g, 762, 164, 150, NOW["kmh"] / 240)
        g.glow(3)
        cv.paste(g)
    cv.text(512, 120, str(NOW["gear"]) if live else "", font("x", 64), (240, 240, 236, 255))
    cv.text(512, 175, "D", font("s", 26), (150, 150, 145, 255))
    return cv


# ----------------------------------------------------------------------------- Comfort: virtual dials on a screen
def virtual(live):
    cv = Canvas(1024, 410, (6, 9, 14, 255))
    blue, dim = (70, 170, 255, 255), (40, 52, 66, 255)
    for cx, top, lab in ((230, 8, "x1000 r/min"), (794, 240, "km/h")):
        cv.arc(cx, 205, 170, *SWEEP, dim, 14)
        frac = (NOW["rev"] if top == 8 else NOW["kmh"] / 240) if live else 0
        if live:
            g = Canvas(1024, 410)
            g.arc(cx, 205, 170, SWEEP[0], dial_angle(frac), blue, 14)
            g.glow(5)
            cv.paste(g)
        n = 8 if top == 8 else 6
        for i in range(n + 1):
            a = dial_angle(i / n)
            cv.tick(cx, 205, 140, 152, a, (200, 210, 220, 255), 3)
            s, c = math.sin(math.radians(a)), -math.cos(math.radians(a))
            cv.text(cx + s * 118, 205 + c * 118, f"{i * top // n}", font("m", 20), (180, 190, 200, 255))
        cv.text(cx, 330, lab, font("m", 20), (130, 145, 160, 255))
    # the speed sits in the middle: the wheel's rim crosses the right-hand dial from the driver's seat
    if live:
        cv.text(512, 190, str(NOW["kmh"]), font("x", 96), (240, 245, 250, 255))
        cv.text(230, 205, str(NOW["gear"]), font("x", 92), (240, 245, 250, 255))
    cv.text(512, 252, "km/h", font("m", 22), (150, 165, 180, 255))
    cv.text(512, 62, "12:45   22°C", font("m", 22), (170, 182, 195, 255))
    cv.d.rounded_rectangle([cv.p(462, 300), cv.p(562, 344)], radius=SS * 12, outline=(60, 80, 100, 255),
                           width=SS * 2)
    cv.text(512, 322, "D", font("s", 26), blue)
    return cv


# ----------------------------------------------------------------------------- Luxury: wide digital cluster
def digital_wide(live):
    cv = Canvas(1024, 356, (8, 7, 6, 255))
    gold, ivory, dim = (226, 184, 120, 255), (244, 236, 222, 255), (52, 46, 38, 255)
    # rev band: a thin rising curve across the top
    n = 48
    for i in range(n):
        x0 = 120 + i * 16
        on = live and i / n < NOW["rev"]
        red = i / n > 0.82
        col = ((230, 70, 50, 255) if red else gold) if on else dim
        h = 10 + 16 * (i / n) ** 1.5
        cv.d.rounded_rectangle([cv.p(x0, 70 - h), cv.p(x0 + 11, 70)], radius=SS * 2, fill=col)
    if live:
        cv.text(512, 175, str(NOW["kmh"]), font("x", 132), ivory)
        cv.text(512, 262, "km/h", font("l", 26), (180, 170, 155, 255))
        cv.text(830, 175, str(NOW["gear"]), font("x", 84), gold)
        cv.text(830, 245, "GEAR", font("m", 18), (160, 150, 135, 255))
    cv.text(190, 150, "RANGE", font("m", 18), (160, 150, 135, 255))
    cv.text(190, 190, "412 km", font("s", 34), ivory)
    cv.text(190, 250, "ECO  ·  COMFORT  ·  SPORT", font("m", 13), (130, 120, 105, 255))
    cv.d.line([cv.p(80, 310), cv.p(944, 310)], fill=(60, 52, 42, 255), width=SS * 2)
    cv.text(512, 332, "12:45   ·   22°C   ·   ODO 18 204 km", font("m", 18), (170, 160, 145, 255))
    return cv


def infotainment(live):
    cv = Canvas(1024, 570, (10, 11, 13, 255))
    ivory, gold = (240, 236, 228, 255), (226, 184, 120, 255)
    cv.d.rectangle([cv.p(0, 0), cv.p(1024, 64)], fill=(20, 21, 24, 255))
    cv.text(40, 32, "12:45", font("s", 28), ivory, "lm")
    cv.text(984, 32, "22°C", font("m", 26), ivory, "rm")
    cv.d.rounded_rectangle([cv.p(48, 110), cv.p(338, 400)], radius=SS * 18, fill=(36, 30, 24, 255))
    for i in range(18):
        h = 40 + 120 * abs(math.sin(i * 1.7))
        cv.d.rounded_rectangle([cv.p(84 + i * 13, 330 - h), cv.p(92 + i * 13, 330)], radius=SS * 3, fill=gold)
    cv.text(380, 150, "NOW PLAYING", font("m", 22), (150, 145, 135, 255), "lm")
    cv.text(380, 210, "Surge FM", font("x", 54), ivory, "lm")
    cv.text(380, 270, "City drive mix", font("l", 30), (200, 195, 185, 255), "lm")
    cv.d.rounded_rectangle([cv.p(380, 330), cv.p(960, 338)], radius=SS * 4, fill=(50, 48, 46, 255))
    cv.d.rounded_rectangle([cv.p(380, 330), cv.p(640, 338)], radius=SS * 4, fill=gold)
    for i, s in enumerate(("Radio", "Map", "Phone", "Car")):
        x = 48 + i * 240
        cv.d.rounded_rectangle([cv.p(x, 450), cv.p(x + 208, 530)], radius=SS * 14,
                               fill=(44, 38, 30, 255) if i == 0 else (24, 25, 28, 255))
        cv.text(x + 104, 490, s, font("s", 26), gold if i == 0 else (190, 186, 178, 255))
    return cv


# ----------------------------------------------------------------------------- Super: round race display
def race(live):
    cv = Canvas(512, 512, (0, 0, 0, 0))
    cv.d.ellipse([cv.p(6, 6), cv.p(506, 506)], fill=(5, 5, 6, 255))
    cx = cy = 256
    for i in range(41):
        a = dial_angle(i / 40)
        cv.tick(cx, cy, 206, 236 if i % 5 == 0 else 224, a, (225, 225, 225, 255) if i < 34 else (235, 50, 40, 255),
                4 if i % 5 == 0 else 2)
    for i in range(9):
        a = math.radians(dial_angle(i / 8))
        cv.text(cx + math.sin(a) * 178, cy - math.cos(a) * 178, str(i), font("s", 24), (210, 210, 210, 255))
    if live:
        g = Canvas(512, 512)
        g.arc(cx, cy, 236, SWEEP[0], dial_angle(NOW["rev"]), (255, 150, 30, 255), 14)
        g.glow(4)
        cv.paste(g)
        cv.text(cx, cy - 10, str(NOW["gear"]), font("x", 170), (255, 255, 255, 255))
        cv.text(cx, cy + 118, f"{NOW['kmh']}", font("x", 54), (255, 255, 255, 255))
        cv.text(cx, cy + 160, "km/h", font("m", 20), (170, 170, 170, 255))
    # shift lights across the top: 3 green, 3 amber, 3 red, then all blue at the cut
    for i in range(9):
        x = 256 + (i - 4) * 26
        lit = live and (i + 1) / 9 <= max(0, (NOW["rev"] - 0.55) / 0.4)
        col = ((40, 220, 80), (255, 180, 20), (240, 40, 40))[i // 3]
        cv.d.ellipse([cv.p(x - 10, 140 - 10), cv.p(x + 10, 140 + 10)],
                     fill=col + (255,) if lit else tuple(c // 6 for c in col) + (255,))
    return cv


# ----------------------------------------------------------------------------- Vintage: cream dials over the ZIS's own
def vintage(top, major, minor, unit, frac, live):
    cv = Canvas(512, 512)
    ink, cream = (34, 28, 22, 255), (226, 214, 186, 255)
    cv.d.ellipse([cv.p(4, 4), cv.p(508, 508)], fill=(150, 130, 96, 255))          # brass bezel
    cv.d.ellipse([cv.p(22, 22), cv.p(490, 490)], fill=cream)
    g = Canvas(512, 512)                                                           # age: a warm vignette
    g.d.ellipse([g.p(22, 22), g.p(490, 490)], outline=(120, 92, 50, 110), width=SS * 40)
    g.im = g.im.filter(ImageFilter.GaussianBlur(14 * SS))
    cv.paste(g)
    analog_dial(cv, 256, 256, 214, top, major, minor, "", unit, None, ink, numerals="serif")
    cv.d.ellipse([cv.p(256 - 150, 256 - 150), cv.p(256 + 150, 256 + 150)], outline=(150, 132, 100, 255),
                 width=SS * 2)
    if live:
        needle(cv, 256, 256, 214, frac, (24, 20, 16, 255))
    return cv


def needle_png():
    cv = Canvas(512, 512)
    needle(cv, 256, 256, 240, 0.5, (250, 245, 235, 255))  # pointing straight up: the game turns it
    return cv


if __name__ == "__main__":
    for name, fn in (("analog2", analog2), ("virtual", virtual), ("digital_wide", digital_wide),
                     ("infotainment", infotainment), ("race", race)):
        fn(False).save(os.path.join(OUT, f"{name}_face.png"))
    vintage(140, 20, 5, "km/h", 0, False).save(os.path.join(OUT, "vintage_speedo_face.png"))
    vintage(5, 1, 0.25, "x1000 r/min", 0, False).save(os.path.join(OUT, "vintage_rev_face.png"))
    needle_png().save(os.path.join(OUT, "needle.png"))
    assert abs(dial_angle(0.5)) < 1e-9 and dial_angle(2) == SWEEP[1]
    if len(sys.argv) > 1:
        pv = sys.argv[1]
        for cls, gid, fn in (("Economy", "cluster", analog2), ("Comfort", "cluster", virtual),
                             ("Luxury", "cluster", digital_wide), ("Luxury", "centre", infotainment),
                             ("Super", "cluster", race)):
            fn(True).save(os.path.join(pv, f"{cls}_{gid}.png"))
        vintage(140, 20, 5, "km/h", NOW["kmh"] / 140, True).save(os.path.join(pv, "Vintage_speedo.png"))
        vintage(5, 1, 0.25, "x1000 r/min", NOW["rev"], True).save(os.path.join(pv, "Vintage_left.png"))
    print("gauge art written")
