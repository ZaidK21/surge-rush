"""
Converts Quaternius Stylized Nature MegaKit models (CC0) into Roblox-ready textured props, in studs.

    python convert_nature.py [Name ...]          (default: every model in NATURE below)

For each model:
  * imports the kit's glTF, joins it and scales metres to studs (SCALE); the trunk stays on the origin
  * splits it by material into one mesh per texture; the mesh is named after its role ("Bark", "Leaves",
    "Flowers", "Rock"), which Shared/CityParts reads
  * cuts it down to its triangle budget (the city places thousands of trees): the bark is decimated, never
    below BARK_FLOOR of itself (lower turns roots into spikes); leaf cards are thinned by whole islands only
    if the budget still is not met
  * gives each mesh a plain material: its texture, shrunk to TEX_SIZE, straight into Base Color (and Alpha for
    leaf cards), packed into the .blend. Roblox's FBX importer turns that into a SurfaceAppearance per part,
    which the game switches to see-through alpha (ModelLibrary.PrepareCity)
Writes blender/exports/city/<Name>.blend and prints one report line per model.
"""
import os
import random
import sys

import bpy
import bmesh  # after bpy: the bpy module provides it

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
KIT = os.path.join(ROOT, "assets_src", "city", "Quaternius", "Stylized Nature MegaKit")
OUT = os.path.join(ROOT, "blender", "exports", "city")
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


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name in argv or NATURE:
        convert(name, *NATURE[name])


main()
