"""
Catalogue the city packs: one thumbnail + triangle count per asset folder, skipping people and vehicles.

    python city_catalog.py <city root> <out dir>
Writes <out>/catalog.json and <out>/thumbs/<n>.png
"""
import json
import os
import re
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

ROOT, OUT = sys.argv[-2], sys.argv[-1]
os.makedirs(os.path.join(OUT, "thumbs"), exist_ok=True)
SKIP = re.compile(r"(woman|\bman\b|character|adventurer|punk|suit|worker|business|car\b|car model|convertible|suv|nissan|dodge|"
                  r"mitsubishi|police|taxi|stationwagon|hatchback|^bus$|van|pickup|motorcycle|bicycle|sports car)", re.I)
PREF = (".glb", ".gltf", ".fbx", ".obj")


def pick_file(folder):
    files = []
    for dp, _, fs in os.walk(folder):
        for f in fs:
            e = os.path.splitext(f)[1].lower()
            if e in PREF:
                files.append((PREF.index(e), os.path.join(dp, f)))
    return sorted(files)[0][1] if files else None


catalog = []
for pack in sorted(os.listdir(ROOT)):
    pdir = os.path.join(ROOT, pack)
    if not os.path.isdir(pdir):
        continue
    for item in sorted(os.listdir(pdir)):
        idir = os.path.join(pdir, item)
        if not os.path.isdir(idir) or SKIP.search(item):
            continue
        path = pick_file(idir)
        if not path:
            continue
        bpy.ops.wm.read_factory_settings(use_empty=True)
        e = os.path.splitext(path)[1].lower()
        try:
            if e in (".glb", ".gltf"):
                bpy.ops.import_scene.gltf(filepath=path)
            elif e == ".fbx":
                bpy.ops.import_scene.fbx(filepath=path)
            else:
                bpy.ops.wm.obj_import(filepath=path)
        except Exception as exc:  # noqa
            catalog.append({"pack": pack, "item": item, "file": path, "error": str(exc)[:120]})
            continue
        sc = bpy.context.scene
        meshes = [o for o in sc.objects if o.type == "MESH"]
        if not meshes:
            continue
        dg = bpy.context.evaluated_depsgraph_get()
        tris = 0
        for o in meshes:
            me = o.evaluated_get(dg).to_mesh()
            me.calc_loop_triangles()
            tris += len(me.loop_triangles)
            o.evaluated_get(dg).to_mesh_clear()
        pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
        lo = Vector([min(p[i] for p in pts) for i in range(3)])
        hi = Vector([max(p[i] for p in pts) for i in range(3)])
        n = len(catalog)
        for o in sc.objects:
            if o.type in ("CAMERA", "LIGHT"):
                o.hide_render = True
        cpu_render_setup(sc, 256, 256)
        cam = bpy.data.objects.new("C", bpy.data.cameras.new("C"))
        sc.collection.objects.link(cam)
        sc.camera = cam
        ctr, R = (lo + hi) / 2, max((hi - lo).length, 0.01)
        cam.location = ctr + Vector((1, -1.2, 0.8)).normalized() * R * 1.3
        cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
        cam.data.clip_end = R * 20
        cam.data.clip_start = R * 0.001
        sc.render.filepath = os.path.join(OUT, "thumbs", f"{n:03d}.png")
        bpy.ops.render.render(write_still=True)
        catalog.append({"n": n, "pack": pack, "item": item, "file": path, "tris": tris, "objects": len(meshes),
                        "size": [round(v, 2) for v in (hi - lo)]})
        print("CAT", n, pack[:12], item, tris)

with open(os.path.join(OUT, "catalog.json"), "w") as f:
    json.dump(catalog, f, indent=1)
print("CATALOG_DONE", len(catalog))
