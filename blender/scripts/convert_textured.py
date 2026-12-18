"""
Converts downloaded models into Roblox-ready models that keep their own textures, in studs.

    python convert_textured.py [Name ...]          (default: every model in NATURE and DOWNLOADED below)

NATURE: Quaternius Stylized Nature MegaKit (CC0). For each model:
  * imports the kit's glTF, joins it and scales metres to studs (SCALE); the trunk stays on the origin
  * splits it by material into one mesh per texture; the mesh is named after its role ("Bark", "Leaves",
    "Flowers", "Rock"), which Shared/CityParts reads
  * cuts it down to its triangle budget (the city places thousands of trees): the bark is decimated, never
    below BARK_FLOOR of itself (lower turns roots into spikes); leaf cards are thinned by whole islands only
    if the budget still is not met
  * gives each mesh a plain material: its texture, shrunk to TEX_SIZE, straight into Base Color (and Alpha for
    leaf cards), packed into the .blend. Roblox's FBX importer turns that into a SurfaceAppearance per part,
    which the game switches to see-through alpha (ModelLibrary.PrepareCity)
DOWNLOADED: Sketchfab models (CC BY), listed with their credits in textured.json.
  * keeps the objects a spec selects, turns its front to +Y, scales it to `width` studs (along the street)
    and puts its ground centre on the origin
  * one mesh per material: a textured one is named "Tex" (keeps its texture), a plain-colour one
    "Col<RRGGBB>" (Shared/CityParts paints it that colour); meshes over MAX_TRIS are halved
Same contract as convert_city.py: front +Y (the upload turns it to Roblox -Z), a Pivot part at the origin.
Writes blender/exports/city/<Name>.blend and prints one report line per model.
"""
import json
import math
import os
import random
import re
import sys

import bpy
import bmesh  # after bpy: the bpy module provides it
from mathutils import Matrix, Vector

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
KIT = os.path.join(ROOT, "assets_src", "city", "Quaternius", "Stylized Nature MegaKit")
OUT = os.path.join(ROOT, "blender", "exports", "city")
SKETCHFAB = os.path.join(ROOT, "assets_src", "city", "sketchfab")
MAX_TRIS = 20000  # Roblox MeshPart limit
MAX_TEX = 1024  # Roblox shrinks bigger textures anyway
SCALE = 3.0  # studs per metre: a 7 m tree is about as tall as the old 19-22 stud script trees
BARK_FLOOR = 0.3
TEX_SIZE = {"Bark": 256, "Leaves": 512, "Flowers": 256, "Rock": 256}

# game name: (kit file, triangle budget)
NATURE = {
    "Leafy_A": ("CommonTree_1", 2900), "Leafy_B": ("CommonTree_2", 2300), "Leafy_C": ("CommonTree_3", 2600),
    "Leafy_E": ("CommonTree_5", 2200),
    "Conifer_A": ("Pine_1", 1500), "Conifer_B": ("Pine_2", 1500), "Conifer_C": ("Pine_4", 1900), "Conifer_D": ("Pine_5", 1650),
    "Shrub_A": ("Bush_Common", 900), "Shrub_B": ("Bush_Common_Flowers", 1400),
    "Boulder_A": ("Rock_Medium_1", 400), "Boulder_B": ("Rock_Medium_2", 400), "Boulder_C": ("Rock_Medium_3", 600),
}
# texture file per kit material (the glTF names its images; some reach Base Color through other nodes)
TEXTURES = {
    "Bark_NormalTree": "Bark_NormalTree.png", "Bark_TwistedTree": "Bark_TwistedTree.png",
    "Leaves_NormalTree": "Leaves_NormalTree_C.png", "Leaves_TwistedTree": "Leaves_TwistedTree_C.png",
    "Leaves_Pine": "Leaf_Pine_C.png", "Flowers": "Flowers.png", "Rocks": "Rocks_Diffuse.png",
}


def role_of(material):
    for prefix, role in (("Bark", "Bark"), ("Leaves", "Leaves"), ("Flowers", "Flowers"), ("Rocks", "Rock")):
        if material.startswith(prefix):
            return role
    raise ValueError("unknown material " + material)


def tris(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


def material(role, kit_material):
    """Image -> Base Color (and Alpha for cut-out roles), the only wiring the FBX exporter writes out."""
    name = os.path.splitext(TEXTURES[kit_material])[0]
    m = bpy.data.materials.get(name)
    if m:
        return m
    img = bpy.data.images.load(os.path.join(KIT, "Textures", TEXTURES[kit_material]))
    size = TEX_SIZE[role]
    if img.size[0] > size:
        img.scale(size, size)
    img.name = name
    img.pack()
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nodes = m.node_tree.nodes
    bsdf = nodes.get("Principled BSDF")
    tex = nodes.new("ShaderNodeTexImage")
    tex.image = img
    m.node_tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    if role in ("Leaves", "Flowers"):
        m.node_tree.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
    return m


def thin(o, keep_tris, rng):
    """Removes whole leaf islands at random until the mesh has about keep_tris triangles."""
    bm = bmesh.new()
    bm.from_mesh(o.data)
    seen, islands = set(), []
    for f in bm.faces:
        if f.index in seen:
            continue
        stack, island = [f], []
        seen.add(f.index)
        while stack:
            g = stack.pop()
            island.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h.index not in seen:
                        seen.add(h.index)
                        stack.append(h)
        islands.append(island)
    rng.shuffle(islands)
    total = sum(len(f.verts) - 2 for f in bm.faces)
    dead = []
    for island in islands:
        if total <= keep_tris:
            break
        dead += island
        total -= sum(len(f.verts) - 2 for f in island)
    bmesh.ops.delete(bm, geom=dead, context="FACES")
    bm.to_mesh(o.data)
    bm.free()


def add_pivot():
    """A tiny part at the origin (ground centre): the game places models by it, whatever pivot the importer picks."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=0.4)
    me = bpy.data.meshes.new("Pivot")
    bm.to_mesh(me)
    bm.free()
    bpy.context.scene.collection.objects.link(bpy.data.objects.new("Pivot", me))


def convert(name, kit_file, budget):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.join(KIT, "glTF", kit_file + ".gltf"))
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    for o in list(bpy.context.scene.objects):  # empties the importer adds
        if o is not obj:
            bpy.data.objects.remove(o)
    obj.parent = None
    obj.scale = [s * SCALE for s in obj.scale]
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.separate(type="MATERIAL")
    bpy.ops.object.mode_set(mode="OBJECT")
    parts = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    rng = random.Random(name)  # the same model every run
    roles = {}
    for o in parts:
        kit_material = o.data.materials[0].name.split(".")[0]
        roles[o] = role_of(kit_material)
        o.data.materials.clear()
        o.data.materials.append(material(roles[o], kit_material))
    # budget: bark first (decimated down to a floor), then leaf islands
    leafy = sum(tris(o) for o in parts if roles[o] != "Bark")
    for o in parts:
        if roles[o] == "Bark":
            target = max(int(tris(o) * BARK_FLOOR), budget - leafy)
            if tris(o) > target:
                mod = o.modifiers.new("cut", "DECIMATE")
                mod.ratio = target / tris(o)
                bpy.context.view_layer.objects.active = o
                bpy.ops.object.modifier_apply(modifier=mod.name)
    over = sum(tris(o) for o in parts) - budget
    if over > 0:
        leaves = [o for o in parts if roles[o] == "Leaves"]
        for o in leaves:
            thin(o, tris(o) - over * tris(o) // max(1, sum(tris(p) for p in leaves)), rng)
    by_role = {}
    for o in parts:
        o.name = o.data.name = roles[o] if roles[o] not in by_role else roles[o] + "_" + str(len(by_role))
        by_role[roles[o]] = by_role.get(roles[o], 0) + tris(o)
    add_pivot()
    lo = [min(v.co[i] for o in parts for v in o.data.vertices) for i in range(3)]
    hi = [max(v.co[i] for o in parts for v in o.data.vertices) for i in range(3)]
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, name + ".blend"), compress=True)
    print(f"NATURE {name:10s} {kit_file:20s} tris {sum(by_role.values()):5d} {by_role} "
          f"size {hi[0] - lo[0]:.1f} x {hi[1] - lo[1]:.1f} x {hi[2] - lo[2]:.1f} (z from {lo[2]:.1f})")


# the downloaded models and their credits: textured.json
HUB_RADIUS = 0.95  # Ferris wheel source: the rim reaches 0.90 from the hub (origin, X axis); the stand legs past 1.1
DOWNLOADED = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "textured.json")))["models"]


def srgb_hex(c):
    def enc(x):
        x = max(0.0, min(1.0, x))
        return x * 12.92 if x <= 0.0031308 else 1.055 * x ** (1 / 2.4) - 0.055
    return "".join(f"{round(enc(x) * 255):02X}" for x in c[:3])


def base_texture(m):
    """The image feeding Base Color (directly or through a few nodes), or None."""
    if not m or not m.use_nodes:
        return None
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    stack = [l.from_node for l in bsdf.inputs["Base Color"].links] if bsdf else []
    while stack:
        n = stack.pop()
        if n.type == "TEX_IMAGE" and n.image:
            return n
        stack += [l.from_node for i in n.inputs for l in i.links]
    # other shaders (unlit, emission): the base-colour image by its name
    images = [n for n in m.node_tree.nodes if n.type == "TEX_IMAGE" and n.image]
    named = [n for n in images if "basecolor" in n.image.name.lower() or "diffuse" in n.image.name.lower()]
    return (named or [None])[0]


def halve(o):
    """Splits a mesh over MAX_TRIS in two along its longer side; returns the pieces."""
    if tris(o) <= MAX_TRIS:
        return [o]
    axis = 0 if o.dimensions.x >= o.dimensions.y else 1
    cs = sorted(p.center[axis] for p in o.data.polygons)
    mid = cs[len(cs) // 2]
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="DESELECT")
    bpy.ops.object.mode_set(mode="OBJECT")
    for p in o.data.polygons:
        p.select = p.center[axis] < mid
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.separate(type="SELECTED")
    bpy.ops.object.mode_set(mode="OBJECT")
    other = [x for x in bpy.context.selected_objects if x is not o][0]
    return halve(o) + halve(other)


def frame_islands(obj, keep):
    """Ferris wheel frame: deletes the islands of the other half (stand: any vertex past HUB_RADIUS from the hub axis)."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    seen, dead = set(), []
    for f in bm.faces:
        if f.index in seen:
            continue
        stack, island = [f], []
        seen.add(f.index)
        while stack:
            g = stack.pop()
            island.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h.index not in seen:
                        seen.add(h.index)
                        stack.append(h)
        stand = any(math.hypot(v.co.y, v.co.z) > HUB_RADIUS for g in island for v in g.verts)
        if stand != (keep == "stand"):
            dead += island
    bmesh.ops.delete(bm, geom=dead, context="FACES")
    bm.to_mesh(obj.data)
    bm.free()


def crop(obj, box, floor):
    """Drops a diorama's ground: faces centred outside box (x0, x1, y0, y1, fractions of the source's
    extent) or lying wholly under `floor` (a fraction of its height)."""
    vs = [v.co for v in obj.data.vertices]
    lo = Vector([min(v[i] for v in vs) for i in range(3)])
    hi = Vector([max(v[i] for v in vs) for i in range(3)])
    x0, x1 = lo.x + box[0] * (hi.x - lo.x), lo.x + box[1] * (hi.x - lo.x)
    y0, y1 = lo.y + box[2] * (hi.y - lo.y), lo.y + box[3] * (hi.y - lo.y)
    zf = lo.z + floor * (hi.z - lo.z)
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    dead = [f for f in bm.faces if not (x0 <= f.calc_center_median().x <= x1 and y0 <= f.calc_center_median().y <= y1)
            or max(v.co.z for v in f.verts) <= zf]
    bmesh.ops.delete(bm, geom=dead, context="FACES")
    bm.to_mesh(obj.data)
    bm.free()


def convert_download(name, spec):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    folder = os.path.join(SKETCHFAB, spec["dir"])
    bpy.ops.import_scene.gltf(filepath=os.path.join(folder, "scene.gltf"))
    keep = re.compile(spec["keep"]) if "keep" in spec else None
    region = spec.get("region")  # x0, x1, y0, y1 in source units: one item of a diorama, by its objects' centres
    bpy.context.view_layer.update()

    def inside(o):
        c = sum((o.matrix_world @ Vector(v) for v in o.bound_box), Vector()) / 8
        return region[0] <= c.x <= region[1] and region[2] <= c.y <= region[3]

    meshes = []
    for o in list(bpy.context.scene.objects):
        if o.type == "MESH" and (not keep or keep.search(o.name)) and (not region or inside(o)):
            meshes.append(o)
    pods = re.compile(spec["pods"]) if "pods" in spec else None
    bpy.context.view_layer.update()
    for o in meshes:  # world transforms into the mesh before the parents (importer empties) go
        mw = o.matrix_world.copy()
        o.data = o.data.copy()
        o.data.transform(mw)
    for o in meshes:
        o.parent = None
        o.matrix_world = Matrix()
    for o in list(bpy.context.scene.objects):
        if o not in meshes:
            bpy.data.objects.remove(o)
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    pod_objs = [o for o in meshes if pods and pods.search(o.name)]
    meshes = [o for o in meshes if o not in pod_objs]
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    if "hub" in spec:
        frame_islands(obj, spec["hub"])
    if "crop" in spec or "floor" in spec:
        crop(obj, spec.get("crop", [0, 1, 0, 1]), spec.get("floor", -1))
    turn = Matrix.Rotation(math.radians(spec["turn"]), 4, "Z")
    obj.data.transform(turn)
    for o in pod_objs:
        o.data.transform(turn)
    vs = [v.co for v in obj.data.vertices]
    lo = Vector([min(v[i] for v in vs) for i in range(3)])
    hi = Vector([max(v[i] for v in vs) for i in range(3)])
    s = spec["scale"] if "scale" in spec else spec["width"] / (hi.x - lo.x) if "width" in spec else spec["height"] / (hi.z - lo.z)
    if "hub" in spec:  # the source's origin is the hub: the wheel pivots there, the stand stands on the ground under it
        cx = cy = 0.0
        lo.z = 0.0 if spec["hub"] == "wheel" else -1.21  # the stand's feet
    elif "keep" in spec:  # one tree of a pack: centre on the trunk's foot, not the leaning crown's box
        foot = [v for v in vs if v.z < lo.z + 0.05 * (hi.z - lo.z)]
        cx, cy = sum(v.x for v in foot) / len(foot), sum(v.y for v in foot) / len(foot)
    else:
        cx, cy = (lo.x + hi.x) / 2, (lo.y + hi.y) / 2
    place = Matrix.Diagonal((s, s, s, 1)) @ Matrix.Translation((-cx, -cy, -lo.z))
    obj.data.transform(place)
    for o in pod_objs:
        o.data.transform(place)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.separate(type="MATERIAL")
    bpy.ops.object.mode_set(mode="OBJECT")
    parts, report = [], {}
    for o in [o for o in bpy.context.scene.objects if o.type == "MESH"]:
        pod = o in pod_objs
        m = o.data.materials[0] if o.data.materials else None
        tex = base_texture(m)
        if tex:
            img = tex.image
            if max(img.size) > MAX_TEX:
                k = MAX_TEX / max(img.size)
                img.scale(max(1, int(img.size[0] * k)), max(1, int(img.size[1] * k)))
            img.pack()
            plain = bpy.data.materials.new(m.name + "_tex")
            plain.use_nodes = True
            bsdf = plain.node_tree.nodes.get("Principled BSDF")
            node = plain.node_tree.nodes.new("ShaderNodeTexImage")
            node.image = img
            plain.node_tree.links.new(node.outputs["Color"], bsdf.inputs["Base Color"])
            if m.blend_method == "BLEND" or "Leaf" in m.name:
                plain.node_tree.links.new(node.outputs["Alpha"], bsdf.inputs["Alpha"])
            role = "Pod" if pod else "Tex"
        else:
            bsdf = m.node_tree.nodes.get("Principled BSDF") if m and m.use_nodes else None
            colour = bsdf.inputs["Base Color"].default_value if bsdf else (m.diffuse_color if m else (0.8, 0.8, 0.8))
            plain = bpy.data.materials.new("plain")
            plain.diffuse_color = colour
            plain.use_nodes = True
            plain.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value = colour
            hexc = spec.get("recolour", {}).get(srgb_hex(colour), srgb_hex(colour))  # a garish source colour toned down
            role = "Pod" if pod else "Col" + hexc
        o.data.materials.clear()
        o.data.materials.append(plain)
        for piece in halve(o):
            n = sum(1 for p in parts if p.name.split("_")[0] == role)
            piece.name = piece.data.name = role if n == 0 else f"{role}_{n}"
            parts.append(piece)
            report[role] = report.get(role, 0) + tris(piece)
    add_pivot()
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, name + ".blend"), compress=True)
    size = (hi - lo) * s
    print(f"MODEL {name:14s} tris {sum(report.values()):6d} parts {len(parts):2d} size {size.x:.1f} x {size.y:.1f} x {size.z:.1f} {report}")


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name in argv or list(NATURE) + list(DOWNLOADED):
        if name in NATURE:
            convert(name, *NATURE[name])
        else:
            convert_download(name, DOWNLOADED[name])


main()
