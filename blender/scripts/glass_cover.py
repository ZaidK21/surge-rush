"""Shape check for window openings: which glass does the cabin trim hide from an eye?

Leak and crumb audits find holes; they say nothing about shape. This overlays a `look` render (preview_car.py with
CC_PREVIEW_LOOK) with red where the Headliner (pillar and roof trim) hides clear glass, and orange where it hides the
blacked-out band (glass with body right behind it, which may be hidden). In a clean opening the red is at most a hairline
and its edge is the glass's own straight edge. A red band means the trim bulges over the window.

usage: ./venv/bin/python -I blender/scripts/glass_cover.py -- <car.blend> <look.png> "ex ey ez tx ty tz lens" <out.png>
Prints COVER_PX: clear-glass pixels hidden (sampled every 2 px, so a multiple of 4).
"""
import sys

import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from PIL import Image

blend, png, look, out = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.open_mainfile(filepath=blend)
dg = bpy.context.evaluated_depsgraph_get()


def tree(objs):
    V, P, lab = [], [], []
    for o, l in objs:
        m = o.evaluated_get(dg).to_mesh()
        m.transform(o.matrix_world)
        m.calc_loop_triangles()
        n = len(V)
        V += [v.co.copy() for v in m.vertices]
        for t in m.loop_triangles:
            P.append([n + i for i in t.vertices])
            lab.append(l)
    return BVHTree.FromPolygons(V, P), lab


W, wl = tree([(o, o.name.startswith("Glass")) for o in bpy.data.objects if o.type == "MESH" and
              o.name.startswith(("Shell", "Trim", "Chrome", "Glass", "Plate", "Light_"))])
T, _ = tree([(bpy.data.objects["Headliner"], 0)])
v = [float(x) for x in look.split()]
E, Tg, lens = Vector(v[:3]), Vector(v[3:6]), v[6]
f = (Tg - E).normalized()
r = f.cross(Vector((0, 0, 1))).normalized()
u = r.cross(f)
img = np.asarray(Image.open(png).convert("RGB")).astype(float)
H, Wd = img.shape[:2]
k = 18.0 / lens           # preview_car's look camera: 36 mm sensor width
cov = 0
for py in range(0, H, 2):
    for px in range(0, Wd, 2):
        d = (f + r * ((px - Wd / 2) / (Wd / 2) * k) + u * ((H / 2 - py) / (Wd / 2) * k)).normalized()
        ht = T.ray_cast(E, d, 20)
        if ht[0] is None:
            continue
        hw = W.ray_cast(E, d, 20)
        if hw[0] is None or not wl[hw[2]] or hw[3] <= ht[3]:
            continue
        o2, frit = hw[0] + d * 0.002, False
        for _ in range(4):                       # through the glass: body right behind it = blacked-out band
            h2 = W.ray_cast(o2, d, 0.35)
            if h2[0] is None:
                break
            if not wl[h2[2]]:
                frit = True
                break
            o2 = h2[0] + d * 0.002
        col = np.array([255, 170, 0]) if frit else np.array([255, 0, 0])
        img[py:py + 2, px:px + 2] = img[py:py + 2, px:px + 2] * 0.3 + col * 0.7
        cov += 0 if frit else 1
Image.fromarray(img.astype(np.uint8)).save(out)
print("COVER_PX", cov * 4)
