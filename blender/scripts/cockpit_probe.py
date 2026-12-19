"""
Render a source car's OWN interior (its materials and textures, nothing converted) from the driver's eye, to pick
the source of each class's first-person cockpit.
    python cockpit_probe.py <cars.json key> <out_prefix>
Writes <out_prefix>_eye.png (driver looking ahead) and <out_prefix>_dash.png (wider, from behind the driver's
shoulder). Prints the steering wheel centre (source units), the metres per source unit and the front axis.
"""
import json
import math
import os
import re
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asset_io  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
CAR_ID, PREFIX = args[0], args[1]
SPEC = json.load(open(os.path.join(HERE, "cars.json")))[CAR_ID]
SRC = os.path.join(ROOT, "assets_src", SPEC["src"])
if not os.path.exists(SRC):
    SRC = os.path.join(os.path.dirname(os.path.dirname(SRC)), os.path.basename(SRC))
asset_io.load_any(SRC)
asset_io.relink_images(asset_io.asset_root(SRC))
sc = bpy.context.scene
# A probe judges shapes and materials, so: a texture file the source lost renders neutral grey (not magenta), and
# glass is clear (the source's tinted glass, lit by a sun outside, leaves the cabin black).
GLASSY = re.compile(r"glass|window|windshield|verre|steklo|vidro", re.I)
for m in bpy.data.materials:
    if not m.use_nodes:
        continue
    nt = m.node_tree
    for n in list(nt.nodes):
        if n.type == "TEX_IMAGE" and (n.image is None or not n.image.has_data):
            for lk in list(n.outputs[0].links):
                if lk.to_socket.type == "RGBA":
                    lk.to_socket.default_value = (0.35, 0.35, 0.35, 1)
                nt.links.remove(lk)
    if GLASSY.search(m.name):
        out = next((n for n in nt.nodes if n.type == "OUTPUT_MATERIAL"), None)
        if out:
            tr = nt.nodes.new("ShaderNodeBsdfTransparent")
            nt.links.new(tr.outputs[0], out.inputs["Surface"])
dg = bpy.context.evaluated_depsgraph_get()

STEER = re.compile(args[2] if len(args) > 2 else r"steer|volant|lenkrad|st_wheel|stwheel|s_wheel|wheel_?int|int_?wheel|rul", re.I)
pts, wheel = [], []
for o in sc.objects:
    if o.type != "MESH":
        continue
    me = o.evaluated_get(dg).to_mesh()
    mw = o.matrix_world
    names = [(s.material.name if s.material else "") for s in o.material_slots] or [""]
    for p in me.polygons:
        c = mw @ p.center
        pts.append(c)
        mn = names[p.material_index] if p.material_index < len(names) else ""
        if STEER.search(o.name + "|" + mn):
            wheel.append(c)
    o.evaluated_get(dg).to_mesh_clear()

lo = Vector([min(p[i] for p in pts) for i in range(3)])
hi = Vector([max(p[i] for p in pts) for i in range(3)])
ext = hi - lo
long_axis = 0 if ext.x > ext.y else 1
m_per_unit = SPEC["length_m"] / ext[long_axis]
mid = (lo + hi) / 2
if not wheel:
    # No part named like a steering wheel: take the mesh piece shaped like one (a ring 0.33-0.45 m across, under
    # 0.2 m thick) in the front half's upper cabin, nearest the side (the driver sits off-centre).
    best = None
    for o in sc.objects:
        if o.type != "MESH" or not len(o.data.polygons):
            continue
        cs = [o.matrix_world @ Vector(c) for c in o.bound_box]
        d = [(max(c[i] for c in cs) - min(c[i] for c in cs)) * m_per_unit for i in range(3)]
        c = sum(cs, Vector()) / 8
        big = sorted(d)
        rel_z = (c.z - lo.z) / ext.z
        if 0.33 <= big[1] <= 0.45 and big[2] <= 0.47 and big[0] <= 0.2 and 0.45 <= rel_z <= 0.75:
            off = abs((c - mid)[1 - long_axis])
            if best is None or off > best[0]:
                best = (off, c, o.name)
    if best is None:
        sys.exit(f"{CAR_ID}: no steering wheel found; objects: " + ", ".join(o.name for o in sc.objects)[:3000])
    print(f"  wheel by shape: {best[2]}")
    wheel = [best[1]]
wc = sum(wheel, Vector()) / len(wheel)
front = SPEC.get("front")
if not front:   # the steering wheel is always in the car's front half
    front = ("+" if (wc - mid)[long_axis] > 0 else "-") + "XY"[long_axis]
fwd = Vector({"+Y": (0, 1, 0), "-Y": (0, -1, 0), "+X": (1, 0, 0), "-X": (-1, 0, 0)}[front])
u = 1 / m_per_unit                                   # source units per metre
# Eye from the anchor: 0.62 m behind and 0.30 m above a steering wheel; another anchor (an instrument screen) passes
# its own "back,up" metres as the 4th argument.
_back, _up = (float(x) for x in args[3].split(",")) if len(args) > 3 else (0.62, 0.30)
eye = wc - fwd * _back * u + Vector((0, 0, _up * u))
print(f"PROBE {CAR_ID} wheel={tuple(round(x, 3) for x in wc)} m_per_unit={m_per_unit:.5f} front={front} faces={len(pts)}")

sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = 24
sc.cycles.use_denoising = True
sc.render.resolution_x, sc.render.resolution_y = 1280, 720
w = bpy.data.worlds.new("W")
sc.world = w
w.use_nodes = True
w.node_tree.nodes["Background"].inputs["Color"].default_value = (0.75, 0.82, 0.92, 1)
w.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.4
sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
sc.collection.objects.link(sun)
sun.data.energy = 3.5
sun.rotation_euler = (0.7, 0.2, 0.5)
cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
sc.collection.objects.link(cam)
lamp = bpy.data.objects.new("CabinLamp", bpy.data.lights.new("CabinLamp", "POINT"))
sc.collection.objects.link(lamp)
lamp.location = eye + Vector((0, 0, 0.25 * u)) + fwd * 0.2 * u
lamp.data.energy = 60 * u * u          # watts scale with the square of the unit size
lamp.data.shadow_soft_size = 0.3 * u
sc.camera = cam
cam.data.clip_start = 0.02 * u
cam.data.sensor_width = 36


def shoot(name, loc, target, lens):
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = lens
    sc.render.filepath = f"{PREFIX}_{name}.png"
    bpy.ops.render.render(write_still=True)


shoot("eye", eye, eye + fwd * 3 * u - Vector((0, 0, 0.45 * u)), 16)
side = fwd.cross(Vector((0, 0, 1)))                   # towards the car's right
toward_centre = -side if (wc - (lo + hi) / 2).dot(side) > 0 else side
back = eye - fwd * 0.35 * u + toward_centre * 0.35 * u + Vector((0, 0, 0.05 * u))
shoot("dash", back, wc + toward_centre * 0.45 * u + fwd * 0.3 * u - Vector((0, 0, 0.1 * u)), 14)
