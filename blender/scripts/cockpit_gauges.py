"""
Places the live instrument screens of a baked cockpit (cockpit_bake.py output).
    python -I cockpit_gauges.py <Class>
cockpits.json "gauges": [{"id", "ui", "px": [x, y], "size": [w, h]}], a rectangle picked on the driver's-eye review
render (1600x900, FOV 72, pitched 4 degrees down: cockpit_render.py's _eye camera). The centre ray finds the panel's
depth and the surface it lies on; the panel takes that surface's plane, sized so its edges meet the picked
rectangle's rays, raised 2 mm toward the eye. Written into <Class>.json "gauges" in the game's frame (x right, y up,
-z forward): centre, right, up (unit vectors; the panel's front faces the eye) and size [w, h], all in studs.
"""
import json
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "blender", "exports", "cockpits")
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
CLASS = args[0]
CFG = json.load(open(os.path.join(HERE, "cockpits.json")))[CLASS]
INFO_P = os.path.join(OUT, CLASS + ".json")
INFO = json.load(open(INFO_P))
SPM = INFO["studs_per_m"]
W, H, VFOV, PITCH = 1600, 900, math.radians(72), math.radians(-4)

bpy.ops.wm.open_mainfile(filepath=os.path.join(OUT, CLASS + "_final.blend"), load_ui=False, use_scripts=False)
verts, polys = [], []
for ob in bpy.data.objects:
    if ob.type != "MESH" or ob.name == "Glass":
        continue
    base = len(verts)
    verts += [(ob.matrix_world @ v.co)[:] for v in ob.data.vertices]
    polys += [tuple(base + i for i in p.vertices) for p in ob.data.polygons]
bvh = BVHTree.FromPolygons(verts, polys, all_triangles=False)


def ray(px, py):
    t = math.tan(VFOV / 2)
    x, z = (px - W / 2) / (H / 2) * t, (H / 2 - py) / (H / 2) * t
    y = 1.0
    # pitch about +X: forward (0,1,0) turns to (0, cos p, sin p)
    return Vector((x, y * math.cos(PITCH) - z * math.sin(PITCH), y * math.sin(PITCH) + z * math.cos(PITCH))).normalized()


def game(v):
    return [round(v[0], 4), round(v[2], 4), round(-v[1], 4)]


# self-check: the image centre looks 4 degrees down, the top edge 36 degrees above that
assert abs(math.degrees(math.asin(ray(W / 2, H / 2).z)) + 4) < 1e-6
assert abs(math.degrees(math.asin(ray(W / 2, 0).z)) - 32) < 1e-6

out = {}
for g in CFG.get("gauges", []):
    (cx, cy), (gw, gh) = g["px"], g["size"]
    # the face's plane from a ring of rays inside the rectangle (a needle cap or a bezel at one point does not tilt it)
    pts = []
    for k in range(16):
        a = 2 * math.pi * k / 16
        for f in (0.25, 0.55):
            h = bvh.ray_cast(Vector(), ray(cx + math.cos(a) * gw / 2 * f, cy + math.sin(a) * gh / 2 * f), 40)[0]
            if h is not None:
                pts.append(np.array(h[:]))
    if len(pts) < 12:
        sys.exit(f"{CLASS}: gauge {g['id']}: too few surface hits ({len(pts)})")
    pts = np.array(pts)
    dep = np.linalg.norm(pts, axis=1)
    pts = pts[np.abs(dep - np.median(dep)) < 0.06 * SPM]   # drop hits on the wheel rim or a bezel in front
    m0 = pts.mean(0)
    n = Vector(np.linalg.svd(pts - m0)[2][2])
    if n.dot(Vector(m0)) > 0:
        n = -n                               # the side facing the eye
    if n.dot(-Vector(m0).normalized()) < 0.5:   # a curved or stepped face: face the eye instead
        n = -Vector(m0).normalized()
    r0 = ray(cx, cy)
    hit = r0 * (Vector(m0).dot(n) / r0.dot(n))
    d = hit.length
    # raised over whatever stands proud of the face inside the rectangle (needles, caps): the nearest kept hit
    lift = max(0.0, max(float(np.dot(p - m0, n)) for p in pts)) + 0.002 * SPM
    centre = hit + n * lift

    def on_plane(px, py):
        r = ray(px, py)
        return r * (centre.dot(n) / r.dot(n))
    up_w = Vector((0, 0, 1))
    right = up_w.cross(n).normalized() if abs(n.z) < 0.95 else Vector((1, 0, 0))
    if right.dot(Vector((1, 0, 0))) < 0:
        right = -right
    up = n.cross(right).normalized()
    if up.z < 0:
        up = -up
    w = (on_plane(cx + gw / 2, cy) - on_plane(cx - gw / 2, cy)).dot(right)
    h = (on_plane(cx, cy - gh / 2) - on_plane(cx, cy + gh / 2)).dot(up)
    out[g["id"]] = {"ui": g["ui"], "centre": game(centre), "right": game(right), "up": game(up),
                    "size": [round(abs(w), 4), round(abs(h), 4)], "dist": round(d, 3)}
    print(f"{CLASS} {g['id']}: {d:.2f} studs away, {abs(w) / SPM * 100:.1f} x {abs(h) / SPM * 100:.1f} cm, "
          f"facing {math.degrees(math.acos(max(-1, min(1, n.dot(-hit.normalized()))))):.0f} deg off the eye")
INFO["gauges"] = out

# "points": named spots the hands reach for (a gear lever's knob, a paddle). {"px": [x, y]}: where that pixel's ray
# meets the cockpit; {"o": regex}: the middle of the source objects of that name (from the cut, which keeps them).
pts_out = {}
for name, spec in CFG.get("points", {}).items():
    if "px" in spec:
        h = bvh.ray_cast(Vector(), ray(*spec["px"]), 40)[0]
        if h is None:
            sys.exit(f"{CLASS}: point {name}: nothing under it")
        pts_out[name] = game(h)
if any("o" in s for s in CFG.get("points", {}).values()):
    import re
    bpy.ops.wm.open_mainfile(filepath=os.path.join(OUT, CLASS + "_cut.blend"), load_ui=False, use_scripts=False)
    me = bpy.data.objects[CLASS + "_Shell"].data
    so = np.array([d.value for d in me.attributes["src_obj"].data])
    names = json.load(open(os.path.join(OUT, CLASS + "_cut.json")))["objects"]
    cen = np.array([p.center[:] for p in me.polygons])
    for name, spec in CFG["points"].items():
        if "o" in spec:
            rx = re.compile(spec["o"])
            sel = np.array([bool(rx.search(names[i])) for i in so])
            if not sel.any():
                sys.exit(f"{CLASS}: point {name}: no faces from objects matching {spec['o']}")
            pts_out[name] = game(cen[sel].mean(0))
for name, p in pts_out.items():
    print(f"{CLASS} point {name}: {p}")
INFO["points"] = pts_out
with open(INFO_P + ".tmp", "w") as f:
    json.dump(INFO, f, indent=1)
os.replace(INFO_P + ".tmp", INFO_P)
