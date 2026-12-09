"""
Audit one 3D model: import it (scripts disabled), report triangles / objects / materials / size, and render
two quick preview images (3/4 and side). Writes <out>.json and <out>_a.png / <out>_b.png.

    python audit_model.py <model file> <out prefix>
"""
import json
import math
import os
import sys

import bpy
from mathutils import Vector

def cpu_render_setup(sc, res_x, res_y):
    """Cycles on CPU (no GPU here): quick, evenly lit preview."""
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 12
    sc.cycles.use_denoising = True
    sc.render.resolution_x, sc.render.resolution_y, sc.render.resolution_percentage = res_x, res_y, 100
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs["Color"].default_value = (0.75, 0.8, 0.88, 1)
    w.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.9
    sun = bpy.data.objects.new("AuditSun", bpy.data.lights.new("AuditSun", "SUN"))
    sc.collection.objects.link(sun)
    sun.data.energy = 3.0
    sun.rotation_euler = (0.8, 0.2, 0.6)

SRC, OUT = sys.argv[-2], sys.argv[-1]
ext = os.path.splitext(SRC)[1].lower()
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asset_io  # noqa: E402

asset_io.load_any(SRC)
relinked, still_missing = asset_io.relink_images(asset_io.asset_root(SRC))

sc = bpy.context.scene
dg = bpy.context.evaluated_depsgraph_get()
meshes = [o for o in sc.objects if o.type == "MESH"]
tris = 0
for o in meshes:
    ev = o.evaluated_get(dg)
    me = ev.to_mesh()
    me.calc_loop_triangles()
    tris += len(me.loop_triangles)
    ev.to_mesh_clear()
pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
lo = Vector([min(p[i] for p in pts) for i in range(3)])
hi = Vector([max(p[i] for p in pts) for i in range(3)])
size = hi - lo
mats = sorted({s.material.name for o in meshes for s in o.material_slots if s.material})
images = [i for i in bpy.data.images if i.source == "FILE"]
info = {
    "file": SRC, "objects": len(meshes), "tris": tris, "materials": len(mats), "material_names": mats[:40],
    "images": len(images), "images_missing": sum(1 for i in images if not i.has_data and i.packed_file is None and not os.path.exists(bpy.path.abspath(i.filepath))),
    "size": [round(v, 3) for v in size], "lo": [round(v, 3) for v in lo], "hi": [round(v, 3) for v in hi],
    "names": sorted(o.name for o in meshes)[:60], "relinked": relinked, "still_missing": still_missing[:20],
}
with open(OUT + ".json", "w") as f:
    json.dump(info, f, indent=1)

# quick previews (Cycles CPU)
for o in sc.objects:
    if o.type in ("CAMERA", "LIGHT"):
        o.hide_render = True
cpu_render_setup(sc, 640, 400)
cam = bpy.data.objects.new("AuditCam", bpy.data.cameras.new("AuditCam"))
sc.collection.objects.link(cam)
sc.camera = cam
ctr = (lo + hi) / 2
R = size.length
up_axis = 2  # assume Z-up after import
for tag, d in (("a", Vector((1.0, -1.1, 0.55))), ("b", Vector((-1.0, -1.1, 0.55)))):
    cam.location = ctr + d.normalized() * R * 1.25
    cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 40
    cam.data.clip_end = R * 10
    sc.render.filepath = f"{OUT}_{tag}.png"
    bpy.ops.render.render(write_still=True)
print("AUDIT", json.dumps({k: info[k] for k in ("objects", "tris", "materials", "size")}))
