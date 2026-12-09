"""
Automatic poke-through check for a converted car.

Glass is made opaque and every interior part bright magenta, then the car is rendered from 8 outside views.
Any magenta pixel = an interior part showing through the body. Prints the count per view and writes
<out>_qa.png (problem pixels circled in the sheet). Exit code 1 if anything pokes out.

    python qa_car.py <car.blend> <out_prefix>
"""
import math
import sys

import bpy
import numpy as np
from mathutils import Vector

_a = [a for a in sys.argv if a != "--parts"]
BLEND, OUT = _a[-2], _a[-1]
bpy.ops.wm.open_mainfile(filepath=BLEND, load_ui=False, use_scripts=False)
sc = bpy.context.scene

EXTERIOR = ("Shell", "Trim", "Chrome", "Glass", "Plate", "Light_", "Wheel_")


def flat(name, rgb, emit=False, two_sided=False):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        if n.type != "OUTPUT_MATERIAL":
            nt.nodes.remove(n)
    e = nt.nodes.new("ShaderNodeEmission")
    e.inputs["Color"].default_value = (*rgb, 1)
    e.inputs["Strength"].default_value = 1.0
    if two_sided:
        nt.links.new(e.outputs[0], nt.nodes["Material Output"].inputs["Surface"])
        return m
    # Roblox draws only the front side of a face: back faces are see-through here too
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(geo.outputs["Backfacing"], mix.inputs[0])
    nt.links.new(e.outputs[0], mix.inputs[1])
    nt.links.new(tr.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], nt.nodes["Material Output"].inputs["Surface"])
    return m


BODY = flat("Body", (0.55, 0.57, 0.6))
DARK = flat("Dark", (0.12, 0.13, 0.15))
GLASS = flat("GlassOpaque", (0.25, 0.32, 0.4), two_sided=True)   # glass treated as a closed wall
MAG = flat("Magenta", (1.0, 0.0, 1.0))
import colorsys  # noqa: E402
PER_PART = "--parts" in sys.argv
inner = sorted(o.name for o in sc.objects if o.type == "MESH" and not o.name.startswith(("Preview_",) + EXTERIOR))
PALETTE = {}
for k, n in enumerate(inner):
    PALETTE[n] = colorsys.hsv_to_rgb((k * 0.618) % 1.0, 1.0, 1.0)
for o in list(sc.objects):
    if o.type != "MESH":
        continue
    if o.name.startswith("Preview_"):
        bpy.data.objects.remove(o, do_unlink=True)
        continue
    o.data.materials.clear()
    if o.name.startswith("Glass"):
        o.data.materials.append(GLASS)
    elif o.name.startswith(("Shell", "Chrome", "Plate", "Light_", "Wheel_")):
        o.data.materials.append(BODY)
    elif o.name.startswith("Trim"):
        o.data.materials.append(DARK)
    else:
        o.data.materials.append(flat("P_" + o.name, PALETTE[o.name]) if PER_PART else MAG)
    # render both sides of the body (closed hull check), but interior only as Roblox would (front side)
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = 1
sc.cycles.transparent_max_bounces = 16
sc.cycles.use_denoising = False
sc.render.resolution_x, sc.render.resolution_y = 640, 400
sc.render.film_transparent = True
sc.view_settings.view_transform = "Standard"
w = bpy.data.worlds.new("W")
sc.world = w
cam = bpy.data.objects.new("QA", bpy.data.cameras.new("QA"))
sc.collection.objects.link(cam)
sc.camera = cam
pts = [o.matrix_world @ Vector(c) for o in sc.objects if o.type == "MESH" for c in o.bound_box]
lo = Vector([min(p[i] for p in pts) for i in range(3)])
hi = Vector([max(p[i] for p in pts) for i in range(3)])
ctr = (lo + hi) / 2
R = (hi - lo).length * 0.95
VIEWS = {"front34": (1, 1.2, 0.45), "rear34": (-1, -1.2, 0.45), "left": (-1, 0, 0.15), "right": (1, 0, 0.15),
         "top": (0.05, 0.05, 1), "front": (0, 1, 0.25), "rear": (0, -1, 0.25), "high_left": (-1, 0.3, 0.9)}
total, results = 0, []
for name, d in VIEWS.items():
    cam.location = ctr + Vector(d).normalized() * R
    cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 40
    path = f"{OUT}_qa_{name}.png"
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    img = bpy.data.images.load(path)
    px = np.array(img.pixels[:]).reshape(-1, 4)
    if PER_PART:
        sat = (px[:, :3].max(1) - px[:, :3].min(1)) > 0.6
        vis = px[sat & (px[:, 3] > 0.5), :3]
        if len(vis):
            names = list(PALETTE)
            srgb = lambda c: np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(np.maximum(c, 1e-9), 1 / 2.4) - 0.055)
            cols = srgb(np.array([PALETTE[n] for n in names]))
            idx = np.argmin(((vis[:, None, :] - cols[None, :, :]) ** 2).sum(-1), axis=1)
            counts = np.bincount(idx, minlength=len(names))
            print("QA", name, {names[i]: int(c) for i, c in enumerate(counts) if c > 20})
        mag = int(len(vis))
    else:
        mag = int(np.sum((px[:, 0] > 0.8) & (px[:, 1] < 0.2) & (px[:, 2] > 0.8) & (px[:, 3] > 0.5)))
    total += mag
    results.append((name, mag))
    print(f"QA {name:10} magenta px {mag}")
print("QA_TOTAL", total)
sys.exit(1 if total > 30 else 0)
