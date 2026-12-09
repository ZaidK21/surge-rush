"""Render a *_roles.blend with one flat colour per role: python roles_preview.py <roles.blend> <out_prefix>"""
import math
import sys

import bpy
from mathutils import Vector

BLEND, OUT = sys.argv[-2], sys.argv[-1]
bpy.ops.wm.open_mainfile(filepath=BLEND, load_ui=False, use_scripts=False)
sc = bpy.context.scene
COL = {"paint": (0.9, 0.85, 0.75), "trim": (0.05, 0.05, 0.06), "chrome": (0.2, 0.6, 1.0), "glass": (0.2, 0.9, 0.9),
       "head": (1.0, 0.95, 0.2), "tail": (1.0, 0.1, 0.1), "tyre": (0.25, 0.1, 0.35), "rim": (0.1, 0.9, 0.2),
       "disc": (1.0, 0.5, 0.0), "plate": (1, 1, 1), "under": (0.4, 0.25, 0.15), "interior": (1.0, 0.2, 0.8)}
for o in sc.objects:
    r = o.name.replace("ROLE_", "")
    m = bpy.data.materials.new(r)
    m.use_nodes = True
    m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (*COL.get(r, (0.5, 0.5, 0.5)), 1)
    m.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.7
    o.data.materials.clear()
    o.data.materials.append(m)
    if r == "interior" and "int" not in OUT:
        o.hide_render = True
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = 10
sc.cycles.use_denoising = True
sc.render.resolution_x, sc.render.resolution_y = 640, 400
w = bpy.data.worlds.new("W")
sc.world = w
w.use_nodes = True
w.node_tree.nodes["Background"].inputs["Color"].default_value = (0.8, 0.8, 0.85, 1)
sun = bpy.data.objects.new("S", bpy.data.lights.new("S", "SUN"))
sc.collection.objects.link(sun)
sun.data.energy = 3
sun.rotation_euler = (0.7, 0.2, 0.5)
cam = bpy.data.objects.new("C", bpy.data.cameras.new("C"))
sc.collection.objects.link(cam)
sc.camera = cam
ctr = Vector((0, 0, 2))
for tag, d in (("a", (1, 1.2, 0.6)), ("b", (-1, -1.2, 0.6)), ("c", (1.0, 0.0, 0.05)), ("u", (0.3, 0.2, -1))):
    cam.location = ctr + Vector(d).normalized() * 24
    cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = f"{OUT}_{tag}.png"
    bpy.ops.render.render(write_still=True)
