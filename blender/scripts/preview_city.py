"""
Preview renders of converted city models with the game's part colours (Shared/CityParts, default palette).

    python preview_city.py <out.png> <Name> [Name ...]
One row per model: front 3/4, rear 3/4, street-level close-up of the ground floor. Cycles on CPU.
"""
import math
import os
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
CITY = os.path.join(os.path.dirname(HERE), "exports", "city")
# the default palette of Shared/CityParts (keep in step)
PALETTE = {
    "Wall": ("D9D6D0", 0), "Trim": ("3A3F47", 0), "Dark": ("23262B", 0), "Accent": ("B8925A", 0),
    "Brick": ("8C4B3B", 0), "Paint": ("5A6B7A", 0), "Pivot": ("FF00FF", 0), "Roof": ("2E3238", 0), "Plant": ("4E7A45", 0),
    "Glass": ("2B3A48", 0.35), "Clear": ("9FB4C4", 0.75), "WindowDark": ("121417", 0), "WindowLit": ("15181C", 0),
}


def lin(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def material(role):
    hexc, transp = PALETTE.get(role.split(".")[0], ("FF00FF", 0))
    m = bpy.data.materials.new(role)
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = tuple(lin(int(hexc[i:i + 2], 16) / 255) for i in (0, 2, 4)) + (1,)
    b.inputs["Roughness"].default_value = 0.05 if role in ("Glass", "Clear") else 0.6
    if role in ("Glass", "Clear"):
        b.inputs["Transmission Weight"].default_value = 1 - transp * 1.5
        b.inputs["IOR"].default_value = 1.2
    return m


def setup(sc, res):
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 24
    sc.cycles.use_denoising = True
    sc.render.resolution_x, sc.render.resolution_y = res
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs["Color"].default_value = (0.62, 0.7, 0.82, 1)
    w.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.9
    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
    sc.collection.objects.link(sun)
    sun.data.energy = 3.2
    sun.rotation_euler = (0.85, 0.15, 0.7)
    ground = bpy.data.meshes.new("G")
    ground.from_pydata([(-400, -400, -0.05), (400, -400, -0.05), (400, 400, -0.05), (-400, 400, -0.05)], [], [(0, 1, 2, 3)])
    g = bpy.data.objects.new("Preview_Ground", ground)
    sc.collection.objects.link(g)
    gm = bpy.data.materials.new("G")
    gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.3, 0.31, 0.33, 1)
    ground.materials.append(gm)


def shot(sc, lo, hi, view, path):
    c = (lo + hi) / 2
    size = hi - lo
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    if view == "street":  # eye height in front of the ground floor, looking at the entrance
        cam.data.lens = 24
        cam.location = Vector((size.x * 0.25, hi.y + 28, 5.5))
        target = Vector((0, hi.y, 9))
    else:
        cam.data.lens = 50
        d = Vector((0.9, 1.25, 0.55) if view == "front" else (-0.9, -1.25, 0.55)).normalized()
        r = max(size.x, size.y, size.z)
        cam.location = c + d * r * 2.1
        target = c
    cam.rotation_euler = (target - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)


def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    out, names = args[0], args[1:]
    tiles = []
    for name in names:
        bpy.ops.wm.open_mainfile(filepath=os.path.join(CITY, name + ".blend"), load_ui=False, use_scripts=False)
        sc = bpy.context.scene
        for o in sc.objects:
            o.data.materials.clear()
            o.data.materials.append(material(o.name))
        pts = [v.co for o in sc.objects for v in o.data.vertices]
        lo = Vector([min(p[i] for p in pts) for i in range(3)])
        hi = Vector([max(p[i] for p in pts) for i in range(3)])
        setup(sc, (560, 560))
        row = []
        for view in ("front", "rear", "street"):
            p = f"{out}.{name}.{view}.png"
            shot(sc, lo, hi, view, p)
            row.append(p)
        tiles.append((name, row))
    # contact sheet
    import numpy as np  # noqa: E402  (bpy's own numpy)
    W = 560
    sheet = np.zeros((W * len(tiles), W * 3, 4), dtype=np.float32)
    for r, (name, row) in enumerate(tiles):
        for k, p in enumerate(row):
            img = bpy.data.images.load(p)
            a = np.array(img.pixels[:], dtype=np.float32).reshape(W, W, 4)
            sheet[(len(tiles) - 1 - r) * W:(len(tiles) - r) * W, k * W:(k + 1) * W] = a
            bpy.data.images.remove(img)
            os.remove(p)
    img = bpy.data.images.new("sheet", W * 3, W * len(tiles))
    img.pixels = sheet.ravel()
    img.filepath_raw = out
    img.file_format = "PNG"
    img.save()
    print("wrote", out)


main()
