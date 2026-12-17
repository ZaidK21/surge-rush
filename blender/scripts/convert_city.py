"""
Converts City Pack buildings into Roblox-ready, restyled models (one .blend per model, in studs).

    python convert_city.py [Name ...]          (default: every model in city.json)

For each model in city.json:
  * imports the kit's glTF, joins it, scales kit units to studs, turns its front (the street side) to +Y
    (the upload turns +Y to Roblox -Z), and puts the ground centre on the origin
  * restyles it: each face gets a ROLE from the kit texture colour under it (the kits paint with one
    atlas of flat swatches), and the model is split into one mesh per role, named after the role. The
    game colours parts by name (Shared/CityParts), so one model takes each district's palette.
      Glass   light-blue swatches            Wall   light neutral (> 0.78 value)
      Trim    mid neutral                    Dark   dark neutral (roofs, doors, base)
      Accent  saturated (awnings, signs)     Brick / Paint  brick and painted walls (a kit with an atlas cell table)
      Roof    green swatches of a kit whose roofs are green      Plant  green elsewhere
  * real glass: every window island gets a backing a little behind it (WindowLit / WindowDark, half each by
    a stable hash) so the transparent glass never shows the hollow inside; WindowLit glows at night.
Writes blender/exports/city/<Name>.blend and prints a per-model report (roles, triangles, size).
"""
import colorsys
import hashlib
import json
import math
import os
import sys

import bpy
import bmesh  # after bpy: the bpy module provides it
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
CFG = json.load(open(os.path.join(HERE, "city.json")))
SRC = os.path.join(ROOT, "assets_src", "city", "City Pack")
OUT = os.path.join(ROOT, "blender", "exports", "city")
BACK_DEPTH = 0.5  # studs behind the glass
BACK_GROW = 0.6  # studs added round each window backing, so grazing views still hit it
MAX_TRIS = 20000  # Roblox MeshPart limit


def role_of(rgb, kit):
    h, s, v = colorsys.rgb_to_hsv(*rgb)
    hue = h * 360
    if 195 <= hue <= 225 and s >= 0.15 and v >= 0.45:
        return "Glass"
    if 80 <= hue <= 175 and s >= 0.3:
        return "Roof" if kit.get("green_roofs") else "Plant"
    if s >= 0.3 and v >= 0.25:
        return "Accent"
    if v >= 0.78:
        return "Wall"
    if v >= 0.42:
        return "Trim"
    return "Dark"


def texture_sampler(mat):
    img = None
    if mat and mat.use_nodes:
        for n in mat.node_tree.nodes:
            if n.type == "TEX_IMAGE" and n.image:
                img = n.image
                break
    if not img:
        col = mat.diffuse_color[:3] if mat else (0.8, 0.8, 0.8)
        return lambda u, v: tuple(c ** (1 / 2.2) for c in col)
    w, h = img.size
    px = img.pixels[:]  # 8-bit PNG: stored as in the file (sRGB)

    def sample(u, v):
        x = min(w - 1, max(0, int((u % 1.0) * w)))
        y = min(h - 1, max(0, int((v % 1.0) * h)))
        i = (y * w + x) * 4
        return px[i], px[i + 1], px[i + 2]
    return sample


def import_model(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    for o in bpy.context.scene.objects:  # bake parents and transforms into the mesh
        o.select_set(o.type == "MESH")
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
    bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    for o in list(bpy.context.scene.objects):
        if o != obj:
            bpy.data.objects.remove(o)
    return obj


def place(obj, scale, front):
    turn = {"+Y": 0, "-Y": math.pi, "+X": math.pi / 2, "-X": -math.pi / 2}[front]  # front to +Y
    obj.data.transform(Matrix.Rotation(turn, 4, "Z") @ Matrix.Scale(scale, 4))
    vs = [v.co for v in obj.data.vertices]
    lo = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
    hi = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
    obj.data.transform(Matrix.Translation(Vector((-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -lo.z))))
    bm = bmesh.new()  # the kits ship every face on its own vertices: weld, so islands are real parts
    bm.from_mesh(obj.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.002)
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()
    return hi - lo


def classify(obj, kit):
    me = obj.data
    uv = me.uv_layers.active
    samplers = [texture_sampler(m) for m in me.materials] or [texture_sampler(None)]
    cells = kit.get("cells")
    roles = []
    for p in me.polygons:
        if uv:
            u = sum(uv.data[i].uv[0] for i in p.loop_indices) / p.loop_total
            v = sum(uv.data[i].uv[1] for i in p.loop_indices) / p.loop_total
            if cells:  # one role per atlas cell (Blender's v runs up, the cell rows down)
                col = min(cells["cols"] - 1, max(0, int((u % 1.0) * cells["cols"])))
                row = min(cells["rows"] - 1, max(0, int((1 - v % 1.0) * cells["rows"])))
                roles.append(cells["roles"][row * cells["cols"] + col])
                continue
            rgb = samplers[min(p.material_index, len(samplers) - 1)](u, v)
        else:
            rgb = samplers[0](0, 0)
        roles.append(role_of(rgb, kit))
    return roles


def islands(obj, roles, role):
    """Connected faces of one role, as lists of bmesh faces (bm returned so they stay valid)."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.faces.ensure_lookup_table()
    seen, out = set(), []
    for f in bm.faces:
        if roles[f.index] != role or f.index in seen:
            continue
        stack, isl = [f], []
        seen.add(f.index)
        while stack:
            g = stack.pop()
            isl.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h.index not in seen and roles[h.index] == role:
                        seen.add(h.index)
                        stack.append(h)
        out.append(isl)
    return bm, out


def extents(isl):
    pts = [v.co for g in isl for v in g.verts]
    return sorted(max(p[i] for p in pts) - min(p[i] for p in pts) for i in range(3))


def refine_green(obj, roles, kit):
    """Green means roof, bush or painted panel. In a kit with green roofs a Roof island under 7 studs
    is a bush (Plant); a Plant island thinner than 1.5 studs is a panel, awning or sign (Accent), one
    9+ studs across both ways is a roof (Roof)."""
    if kit.get("green_roofs"):
        bm, isls = islands(obj, roles, "Roof")
        for isl in isls:
            if extents(isl)[2] < 7.0:
                for g in isl:
                    roles[g.index] = "Plant"
        bm.free()
    bm, isls = islands(obj, roles, "Plant")
    for isl in isls:
        e = extents(isl)
        new = "Accent" if e[0] < 1.5 else "Roof" if e[1] >= 9.0 else None  # panel / roof (hedges are narrow)
        if new:
            for g in isl:
                roles[g.index] = new
    bm.free()


def split_by_role(obj, roles):
    """One object per role, named after it."""
    names = sorted(set(roles))
    out = {}
    for name in names:
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        bm.faces.ensure_lookup_table()
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if roles[f.index] != name], context="FACES")
        me = bpy.data.meshes.new(name)
        bm.to_mesh(me)
        bm.free()
        me.materials.clear()
        o = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(o)
        out[name] = o
    bpy.data.objects.remove(obj)
    return out


def window_backings(glass):
    """Per glass island: a copy pushed BACK_DEPTH behind it and grown BACK_GROW round, facing out."""
    bm = bmesh.new()
    bm.from_mesh(glass.data)
    bm.faces.ensure_lookup_table()
    seen, islands = set(), []
    for f in bm.faces:
        if f.index in seen:
            continue
        stack, isl = [f], []
        seen.add(f.index)
        while stack:
            g = stack.pop()
            isl.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h.index not in seen and h.normal.dot(g.normal) > 0.9:
                        seen.add(h.index)
                        stack.append(h)
        islands.append(isl)
    groups = {"WindowLit": bmesh.new(), "WindowDark": bmesh.new()}
    for isl in islands:
        n = Vector()
        c = Vector()
        area = 0
        for f in isl:
            a = f.calc_area()
            n += f.normal * a
            c += f.calc_center_median() * a
            area += a
        if area <= 0:
            continue
        n.normalize()
        c /= area
        key = "%.1f,%.1f,%.1f" % tuple(c)
        target = groups["WindowLit" if int(hashlib.md5(key.encode()).hexdigest(), 16) % 100 < 45 else "WindowDark"]
        for f in isl:
            verts = []
            for v in f.verts:
                d = v.co - c
                d -= n * d.dot(n)  # in the window's plane
                grow = d.normalized() * BACK_GROW if d.length > 1e-6 else Vector()
                verts.append(target.verts.new(v.co + grow - n * BACK_DEPTH))
            target.faces.new(verts)
    bm.free()
    out = []
    for name, gbm in groups.items():
        if not gbm.faces:
            gbm.free()
            continue
        me = bpy.data.meshes.new(name)
        gbm.to_mesh(me)
        gbm.free()
        o = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(o)
        out.append(o)
    return out


def add_pivot():
    """A tiny part at the origin (ground centre): the game places models by it, whatever pivot the importer picks."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=0.4)
    me = bpy.data.meshes.new("Pivot")
    bm.to_mesh(me)
    bm.free()
    bpy.context.scene.collection.objects.link(bpy.data.objects.new("Pivot", me))


def convert(name, spec):
    kit = CFG["kits"][spec["kit"]]
    path = os.path.join(SRC, kit["dir"], spec["file"] + kit["ext"])
    obj = import_model(path)
    size = place(obj, spec.get("scale", kit["scale"]), spec.get("front", kit["front"]))
    roles = classify(obj, kit)
    refine_green(obj, roles, kit)
    parts = split_by_role(obj, roles)
    if "Glass" in parts:
        window_backings(parts["Glass"])
    add_pivot()
    report = {}
    for o in bpy.context.scene.objects:
        tris = sum(len(p.vertices) - 2 for p in o.data.polygons)
        if tris > MAX_TRIS:
            raise SystemExit(f"{name}: {o.name} has {tris} triangles (limit {MAX_TRIS})")
        report[o.name] = tris
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, name + ".blend"), compress=True)
    print(f"{name}: {size.x:.0f} x {size.y:.0f} x {size.z:.0f} studs, " + ", ".join(f"{k} {v}" for k, v in sorted(report.items())))


def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    names = args or [n for n in CFG["models"] if not n.startswith("_")]
    for n in names:
        convert(n, CFG["models"][n])


if __name__ == "__main__":
    main()
