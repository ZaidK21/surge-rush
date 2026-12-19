"""Top-down picture of a map layout dump (the JSON the layout probe returns).

usage: python3 tools/render_layout.py IN.json OUT.png [x0 z0 x1 z1] [px_per_stud]
JSON: { r: [[x,z]*4 ...] road/ground quads, b: [[name, [x,z]*4], ...] building footprints,
        p: [[name, x, z], ...] props, g: [[x,z], ...] graph nodes (optional) }
"""
import json
import sys
import zlib

from PIL import Image, ImageDraw


def colour(name: str):
    h = zlib.crc32(name.encode())
    return (120 + h % 100, 110 + (h >> 8) % 90, 100 + (h >> 16) % 80)


def main():
    d = json.load(open(sys.argv[1]))
    x0, z0, x1, z1 = (float(v) for v in sys.argv[3:7]) if len(sys.argv) >= 7 else (-2600, -2600, 2600, 2600)
    k = float(sys.argv[7]) if len(sys.argv) >= 8 else 0.25
    w, h = int((x1 - x0) * k), int((z1 - z0) * k)
    img = Image.new("RGB", (w, h), (92, 130, 74))
    dr = ImageDraw.Draw(img)

    def pt(x, z):
        return ((x - x0) * k, (z - z0) * k)

    def quad(q):
        return [pt(q[i], q[i + 1]) for i in range(0, 8, 2)]

    for q in d.get("w", []):
        dr.polygon(quad(q), fill=(70, 130, 180))
    for q in d.get("r", []):
        dr.polygon(quad(q), fill=(70, 72, 78))
    for name, q in d.get("b", []):
        dr.polygon(quad(q), fill=colour(name), outline=(30, 30, 30))
    for name, x, z in d.get("p", []):
        c = (40, 90, 40) if any(t in name for t in ("Leafy", "Conifer", "Palm", "Shrub")) else (200, 200, 200)
        px, pz = pt(x, z)
        dr.point((px, pz), fill=c)
    for x, z in d.get("g", []):
        px, pz = pt(x, z)
        dr.ellipse((px - 1, pz - 1, px + 1, pz + 1), fill=(255, 200, 40))
    img.save(sys.argv[2])
    print(sys.argv[2], w, h)


if __name__ == "__main__":
    main()
