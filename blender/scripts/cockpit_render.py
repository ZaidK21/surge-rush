"""
Review renders of a cockpit (cockpit_build.py output) from the driver's eye, drawn as Roblox draws it: a face seen
from behind is invisible (so a wrongly turned face shows as a hole).
    python -I cockpit_render.py <Class> <stage: cut|final> <out_prefix>
Writes <out_prefix>_eye.png (16:9 at FOV 72, the game's camera) and _wide.png (21:9 at FOV 80, the widest view).
"""
import json
import math
import os
import re
import sys

import bpy
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
CLASS, STAGE, PREFIX = args[0], args[1], args[2]
bpy.ops.wm.open_mainfile(filepath=os.path.join(ROOT, "blender", "exports", "cockpits", f"{CLASS}_{STAGE}.blend"),
                         load_ui=False, use_scripts=False)
sc = bpy.context.scene
PAINT = tuple(int(os.environ.get("PAINT", "c8501e")[i:i + 2], 16) / 255 for i in (0, 2, 4)) + (1,)
PAINT = tuple(c ** 2.2 for c in PAINT[:3]) + (1,)
GLASSY = re.compile(r"glass|window|windshield|verre|steklo|vidro", re.I)

for m in bpy.data.materials:
    if not m.use_nodes:
        m.use_nodes = True
    nt = m.node_tree
    out = next((n for n in nt.nodes if n.type == "OUTPUT_MATERIAL"), None)
    if out is None or not out.inputs["Surface"].links:
        continue
    for n in list(nt.nodes):
        if n.type == "TEX_IMAGE" and (n.image is None or not (n.image.packed_file or os.path.exists(
                bpy.path.abspath(n.image.filepath)))):
            for lk in list(n.outputs[0].links):
                if lk.to_socket.type == "RGBA":
                    lk.to_socket.default_value = (0.35, 0.35, 0.35, 1)
                nt.links.remove(lk)
    if m.name in ("M_Paint", "M_Accent"):        # the game tints these to the car's colour: show one
        p = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
        lk = p.inputs["Base Color"].links[0]
        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type, mix.blend_type = "RGBA", "MULTIPLY"
        mix.inputs[0].default_value = 1.0
        nt.links.new(lk.from_socket, mix.inputs[6])
        mix.inputs[7].default_value = PAINT
        nt.links.new(mix.outputs[2], p.inputs["Base Color"])
    if os.environ.get("NONORMAL"):                 # review aid: the baked normal maps off
        for n in nt.nodes:
            if n.type == "NORMAL_MAP":
                for lk in list(n.outputs[0].links):
                    nt.links.remove(lk)
    surf = out.inputs["Surface"].links[0].from_socket
    if GLASSY.search(m.name):
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        surf = tr.outputs[0]
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    hole = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(geo.outputs["Backfacing"], mix.inputs[0])
    nt.links.new(surf, mix.inputs[1])
    nt.links.new(hole.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])

sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = int(os.environ.get("SAMPLES", 48))
sc.cycles.use_denoising = True
sc.cycles.transparent_max_bounces = 16
w = bpy.data.worlds.new("W")
sc.world = w
w.use_nodes = True
bg = w.node_tree.nodes["Background"]
bg.inputs["Color"].default_value = (0.62, 0.74, 0.92, 1)
bg.inputs["Strength"].default_value = 1.3
sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
sc.collection.objects.link(sun)
sun.data.energy = 3.0
sun.rotation_euler = (math.radians(50), 0, math.radians(150))
# A road and kerb lines ahead, so the bonnet and the glass read against something.
bpy.ops.mesh.primitive_plane_add(size=400, location=(0, 0, -3.6))
road = bpy.context.object
rm = bpy.data.materials.new("Road")
rm.diffuse_color = (0.08, 0.08, 0.085, 1)
rm.use_nodes = True
rm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.05, 0.05, 0.055, 1)
road.data.materials.append(rm)
for x in (-7, 7):
    bpy.ops.mesh.primitive_plane_add(size=1, location=(x, 100, -3.59))
    ln = bpy.context.object
    ln.scale = (0.25, 200, 1)
    lm = bpy.data.materials.new("Line")
    lm.use_nodes = True
    lm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.8, 0.8, 0.75, 1)
    ln.data.materials.append(lm)

# GAUGES=<dir>: the live screens (cockpit_gauges.py) drawn as <dir>/<Class>_<id>.png, emissive, where the game puts them
if os.environ.get("GAUGES"):
    info = json.load(open(os.path.join(ROOT, "blender", "exports", "cockpits", CLASS + ".json")))
    for gid, g in info.get("gauges", {}).items():
        def bl(v):
            return Vector((v[0], -v[2], v[1]))      # game (x, y, z) -> Blender (x, -z, y)
        c, r, u = bl(g["centre"]), bl(g["right"]), bl(g["up"])
        hw, hh = g["size"][0] / 2, g["size"][1] / 2
        me = bpy.data.meshes.new("G_" + gid)
        me.from_pydata([c - r * hw - u * hh, c + r * hw - u * hh, c + r * hw + u * hh, c - r * hw + u * hh], [],
                       [(0, 1, 2, 3)])
        uv = me.uv_layers.new()
        for i, co in enumerate(((0, 0), (1, 0), (1, 1), (0, 1))):
            uv.data[i].uv = co
        if me.polygons[0].normal.dot(-c) < 0:
            me.flip_normals()
        ob = bpy.data.objects.new("G_" + gid, me)
        sc.collection.objects.link(ob)
        gm = bpy.data.materials.new("G_" + gid)
        gm.use_nodes = True
        nt = gm.node_tree
        p = nt.nodes["Principled BSDF"]
        png = os.path.join(os.environ["GAUGES"], f"{CLASS}_{gid}.png")
        if os.path.exists(png):
            tx = nt.nodes.new("ShaderNodeTexImage")
            tx.image = bpy.data.images.load(png)
            nt.links.new(tx.outputs[0], p.inputs["Base Color"])
            nt.links.new(tx.outputs[0], p.inputs["Emission Color"])
            nt.links.new(tx.outputs[1], p.inputs["Alpha"])
        else:
            p.inputs["Emission Color"].default_value = (0.1, 0.4, 1, 1)
        p.inputs["Emission Strength"].default_value = 1.0
        p.inputs["Roughness"].default_value = 0.3
        me.materials.append(gm)

# HANDS=1: the gloves (hands_build.py) on the wheel at 9 and 3, the sleeves aimed at the elbows as the game does
# glove, strap, knuckle pad colours; None takes the car's accent
GLOVES = {"Vintage": ("5a3a22", "3c2616", "6b4529"), "Super": ("141414", None, None)}
if os.environ.get("HANDS"):
    import numpy as np
    hd = os.path.join(ROOT, "blender", "exports", "cockpits", "hands")
    hj = json.load(open(os.path.join(hd, "hands.json")))[CLASS]
    with bpy.data.libraries.load(os.path.join(hd, f"Hands_{CLASS}.blend"), link=False) as (src_, dst_):
        dst_.objects = list(src_.objects)
    col = GLOVES.get(CLASS, ("161616", "262626", "222222"))

    def bl(v):
        return np.array([v[0], -v[2], v[1]])            # game (x, y, z) -> Blender (x, -z, y)

    knob = os.environ.get("HANDS") == "knob"            # HANDS=knob: the right hand on the gear knob
    for ob in dst_.objects:
        if ob.name.startswith("RK_" if not knob else "R_"):
            continue
        sc.collection.objects.link(ob)
        kind = ob.name.split("_")[1] if not ob.name.startswith("Sleeve") else "Sleeve"
        if kind == "Sleeve":
            side = ob.name[-1]
            w = hj["wrist_" + side]
            at, d0 = bl(w["at"]), bl(w["dir"])
            to = bl(hj["wrist_RK"]["at"]) if knob and side == "R" else at     # the hinge moves with the hand
            d1 = bl(hj["elbow_" + side]) - to
            q = Vector(d0).rotation_difference(Vector(d1 / np.linalg.norm(d1)))
            ob.matrix_basis = Matrix.Translation(Vector(to)) @ q.to_matrix().to_4x4() @ Matrix.Translation(-Vector(at))
        accent = os.environ.get("PAINT", "c8501e")
        hexc = {"Glove": col[0], "Strap": col[1] or accent, "Pad": col[2] or accent, "Sleeve": "3a4a63"}[kind]
        m = bpy.data.materials.new("H_" + ob.name)
        m.use_nodes = True
        bs = m.node_tree.nodes["Principled BSDF"]
        bs.inputs["Base Color"].default_value = tuple((int(hexc[i:i + 2], 16) / 255) ** 2.2 for i in (0, 2, 4)) + (1,)
        bs.inputs["Roughness"].default_value = 0.85 if kind == "Sleeve" else 0.42
        ob.data.materials.clear()
        ob.data.materials.append(m)

cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
sc.collection.objects.link(cam)
sc.camera = cam
cam.location = (0, 0, 0)
cam.rotation_euler = Vector((0, math.cos(math.radians(4)), -math.sin(math.radians(4)))).to_track_quat("-Z", "Y").to_euler()
cam.data.clip_start = 0.05
cam.data.sensor_fit = "VERTICAL"
for name, fov, rx in (("eye", 72, 1600), ("wide", 80, 2100)):
    cam.data.angle_y = math.radians(fov)
    sc.render.resolution_x, sc.render.resolution_y = rx, 900
    sc.render.filepath = f"{PREFIX}_{name}.png"
    bpy.ops.render.render(write_still=True)
