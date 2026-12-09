"""
Preview-only screen images for car renders (the game draws these screens live with
SurfaceGuis: DashboardScreen for the centre display, PhoneUI in Phase 2).

    python3 preview_screens.py <output_dir>   ->  screen_gps.png, screen_phone.png
"""
import math
import os
import sys

from PIL import Image, ImageDraw, ImageFont

OUT = sys.argv[1] if len(sys.argv) > 1 else "exports"
os.makedirs(OUT, exist_ok=True)

GRAPHITE, OFFWHITE, CONCRETE, AMBER = "#1E2124", "#F2EFEA", "#8A8F94", "#F2A33A"
BG, ROAD, BLOCK = "#0E1116", "#2B3038", "#151920"


def font(size, bold=True):
    for path in ("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                 "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf"):
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default(size=size)


def rounded(d, box, r, fill, outline=None, width=0):
    d.rounded_rectangle(box, r, fill=fill, outline=outline, width=width)


def arrow_right(d, cx, cy, s, color):
    # shaft up then right: a turn-right arrow from thick polylines
    w = int(s * 0.22)
    d.line([(cx - s * 0.2, cy + s * 0.55), (cx - s * 0.2, cy - s * 0.05), (cx + s * 0.25, cy - s * 0.05)], fill=color, width=w, joint="curve")
    d.polygon([(cx + s * 0.2, cy - s * 0.38), (cx + s * 0.62, cy - s * 0.05), (cx + s * 0.2, cy + s * 0.28)], fill=color)


def map_view(img, box, route, car, zoom=1.0):
    d = ImageDraw.Draw(img)
    x0, y0, x1, y1 = box
    d.rectangle(box, fill=BLOCK)
    step = int(110 * zoom)
    for x in range(x0 - step, x1 + step, step):
        d.line([(x + 30, y0), (x - 40, y1)], fill=ROAD, width=int(18 * zoom))
    for y in range(y0 + 40, y1, step):
        d.line([(x0, y), (x1, y + 20)], fill=ROAD, width=int(14 * zoom))
    d.line(route, fill=AMBER, width=int(14 * zoom), joint="curve")
    for p in (route[0], route[-1]):
        d.ellipse([p[0] - 10 * zoom, p[1] - 10 * zoom, p[0] + 10 * zoom, p[1] + 10 * zoom], fill=AMBER)
    cx, cy = car
    s = 26 * zoom
    d.polygon([(cx, cy - s), (cx + s * 0.7, cy + s * 0.75), (cx, cy + s * 0.35), (cx - s * 0.7, cy + s * 0.75)], fill=OFFWHITE, outline=GRAPHITE)


def gps_screen(path):
    W, H = 1024, 560
    img = Image.new("RGB", (W, H), BG)
    map_view(img, (0, 0, W, H), [(560, 520), (560, 300), (820, 260), (900, 120)], (560, 430), zoom=1.1)
    d = ImageDraw.Draw(img)
    # turn card
    rounded(d, (28, 28, 400, 210), 26, fill="#151A21", outline="#2B3038", width=3)
    arrow_right(d, 115, 120, 120, AMBER)
    d.text((205, 62), "250 m", font=font(64), fill=OFFWHITE)
    d.text((208, 140), "Turn right", font=font(30, bold=False), fill=CONCRETE)
    # bottom bar
    rounded(d, (28, H - 110, W - 28, H - 28), 24, fill="#151A21", outline="#2B3038", width=3)
    d.ellipse([56, H - 88, 92, H - 52], fill=AMBER)
    d.text((112, H - 92), "Pickup  ·  Commuter", font=font(30), fill=OFFWHITE)
    d.text((W - 330, H - 92), "1.2 km  ·  2 min", font=font(30, bold=False), fill=CONCRETE)
    # speed chip
    rounded(d, (W - 190, 28, W - 28, 128), 22, fill="#151A21", outline="#2B3038", width=3)
    d.text((W - 168, 36), "86", font=font(54), fill=OFFWHITE)
    d.text((W - 92, 70), "km/h", font=font(22, bold=False), fill=CONCRETE)
    img.save(path)


def phone_screen(path):
    W, H = 540, 1080
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((40, 30), "9:41", font=font(28), fill=OFFWHITE)
    d.text((W - 120, 30), "5G  ▮▮▮", font=font(24, bold=False), fill=OFFWHITE)
    d.text((40, 96), "SURGE RUSH", font=font(42), fill=AMBER)
    d.text((40, 150), "Driver  ·  Online", font=font(26, bold=False), fill=CONCRETE)
    map_view(img, (0, 210, W, 600), [(120, 560), (120, 420), (380, 380), (420, 250)], (120, 500), zoom=0.8)
    d = ImageDraw.Draw(img)
    rounded(d, (24, 560, W - 24, H - 40), 36, fill="#161B22", outline="#2B3038", width=3)
    rounded(d, (56, 596, 220, 640), 20, fill="#22492F")
    d.text((76, 602), "STANDARD", font=font(24), fill="#7BD88F")
    d.text((56, 670), "New ride request", font=font(40), fill=OFFWHITE)
    d.text((56, 728), "Commuter  ·  2.4 km", font=font(28, bold=False), fill=CONCRETE)
    d.text((56, 790), "$48", font=font(72), fill=OFFWHITE)
    d.text((200, 815), "+35 EXP", font=font(30), fill=AMBER)
    # countdown ring
    cx, cy, r = W - 90, 830, 42
    d.ellipse([cx - r, cy - r, cx + r, cy + r], outline="#2B3038", width=10)
    d.arc([cx - r, cy - r, cx + r, cy + r], -90, -90 + 260, fill=AMBER, width=10)
    d.text((cx - 22, cy - 22), "12", font=font(36), fill=OFFWHITE)
    rounded(d, (56, 920, 256, 1000), 28, fill="#2B3038")
    d.text((96, 940), "Decline", font=font(30), fill=OFFWHITE)
    rounded(d, (280, 920, W - 56, 1000), 28, fill=AMBER)
    d.text((326, 940), "Accept", font=font(32), fill=GRAPHITE)
    img.save(path)


gps_screen(os.path.join(OUT, "screen_gps.png"))
phone_screen(os.path.join(OUT, "screen_phone.png"))
print("screens written")


# ---- wide screens for the luxury dashboard band (cluster | centre GPS | passenger)
def cluster_screen(path):
    W, H = 1100, 420
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    for cx, label, value, frac in ((250, "km/h", "86", 0.42), (W - 250, "x1000 rpm", "3.2", 0.4)):
        r = 165
        d.arc([cx - r, 210 - r, cx + r, 210 + r], 135, 405, fill="#2B3038", width=16)
        d.arc([cx - r, 210 - r, cx + r, 210 + r], 135, 135 + 270 * frac, fill=AMBER, width=16)
        d.text((cx - 70, 150), value, font=font(96), fill=OFFWHITE)
        d.text((cx - 60, 270), label, font=font(28, bold=False), fill=CONCRETE)
    rounded(d, (W / 2 - 120, 120, W / 2 + 120, 300), 24, fill="#151A21", outline="#2B3038", width=3)
    arrow_right(d, W / 2 - 50, 205, 80, AMBER)
    d.text((W / 2 + 5, 175), "250", font=font(48), fill=OFFWHITE)
    d.text((W / 2 + 5, 232), "m", font=font(28, bold=False), fill=CONCRETE)
    d.text((W / 2 - 34, 20), "D", font=font(52), fill=AMBER)
    img.save(path)


def gps_wide(path):
    W, H = 1500, 500
    img = Image.new("RGB", (W, H), BG)
    map_view(img, (0, 0, W, H), [(820, 470), (820, 280), (1120, 240), (1240, 90)], (820, 400), zoom=1.0)
    d = ImageDraw.Draw(img)
    rounded(d, (28, 28, 470, 200), 26, fill="#151A21", outline="#2B3038", width=3)
    arrow_right(d, 110, 115, 110, AMBER)
    d.text((200, 58), "250 m", font=font(62), fill=OFFWHITE)
    d.text((202, 132), "Turn right", font=font(30, bold=False), fill=CONCRETE)
    rounded(d, (28, H - 104, 640, H - 28), 24, fill="#151A21", outline="#2B3038", width=3)
    d.ellipse([54, H - 84, 88, H - 50], fill=AMBER)
    d.text((106, H - 88), "Pickup  ·  Commuter", font=font(30), fill=OFFWHITE)
    d.text((W - 330, 40), "1.2 km  ·  2 min", font=font(32, bold=False), fill=OFFWHITE)
    img.save(path)


def passenger_screen(path):
    W, H = 1150, 420
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((48, 36), "YOUR RIDE", font=font(30), fill=AMBER)
    d.text((48, 86), "Old Town  →  Airport", font=font(52), fill=OFFWHITE)
    d.text((48, 160), "Arriving in 7 min  ·  4.8 km", font=font(32, bold=False), fill=CONCRETE)
    rounded(d, (48, 230, 560, 380), 26, fill="#151A21", outline="#2B3038", width=3)
    d.text((80, 252), "Driver", font=font(26, bold=False), fill=CONCRETE)
    d.text((80, 292), "★ 4.9  Surge Pro", font=font(40), fill=OFFWHITE)
    rounded(d, (600, 230, W - 48, 380), 26, fill="#151A21", outline="#2B3038", width=3)
    d.rectangle((632, 262, 742, 348), fill="#3A4E68")
    d.text((770, 262), "Now playing", font=font(26, bold=False), fill=CONCRETE)
    d.text((770, 300), "City Lights", font=font(38), fill=OFFWHITE)
    d.rectangle((770, 352, W - 90, 358), fill="#2B3038")
    d.rectangle((770, 352, 930, 358), fill=AMBER)
    img.save(path)


cluster_screen(os.path.join(OUT, "screen_cluster.png"))
gps_wide(os.path.join(OUT, "screen_gps_wide.png"))
passenger_screen(os.path.join(OUT, "screen_passenger.png"))
print("wide screens written")


def phone_gps(path):
    """Vintage cars: the phone is the navigation."""
    W, H = 540, 1080
    img = Image.new("RGB", (W, H), BG)
    map_view(img, (0, 0, W, H), [(270, 1000), (270, 640), (420, 560), (470, 300)], (270, 880), zoom=0.95)
    d = ImageDraw.Draw(img)
    d.text((36, 26), "9:41", font=font(28), fill=OFFWHITE)
    rounded(d, (24, 80, W - 24, 300), 32, fill="#151A21", outline="#2B3038", width=3)
    arrow_right(d, 110, 190, 110, AMBER)
    d.text((200, 120), "250 m", font=font(64), fill=OFFWHITE)
    d.text((202, 200), "Turn right", font=font(32, bold=False), fill=CONCRETE)
    rounded(d, (24, H - 150, W - 24, H - 40), 30, fill="#151A21", outline="#2B3038", width=3)
    d.ellipse([52, H - 116, 88, H - 80], fill=AMBER)
    d.text((104, H - 124), "Pickup", font=font(32), fill=OFFWHITE)
    d.text((104, H - 84), "1.2 km  ·  2 min", font=font(26, bold=False), fill=CONCRETE)
    img.save(path)


phone_gps(os.path.join(OUT, "screen_phone_gps.png"))
print("phone gps written")
