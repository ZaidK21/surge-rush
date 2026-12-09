"""
Convert the user-supplied starter sedan (.blend) into a Surge Rush game-ready car.

    python convert_starter.py <source.blend> <output_dir>      (bpy module, Blender 4.2+/5.x)

Stages:
  1. load with scripts disabled, keep only the car, bake parents/modifiers at a lighter
     subdivision level, decimate to budget
  2. metres -> studs (x3), front +X -> +Y, wheels on Z = 0, centred
  3. split by material into the VehicleFactory naming (Shell, Glass, Trim, Chrome,
     Light_Head_L/R, Light_Tail_L/R, Wheel_FL.. + _Rim/_Barrel)
  4. print cabin measurements (used to fit the interior)
"""
import math
import os
import sys

import bpy  # first, when running as the bpy module
import bmesh
from mathutils import Matrix, Vector

SRC, OUT = sys.argv[-2], sys.argv[-1]
STYLE = os.environ.get("SR_INTERIOR", "modern")          # modern | vintage
STEM = os.environ.get("SR_STEM", "PacerSedan")           # output file name stem
os.makedirs(OUT, exist_ok=True)
STUDS_PER_METRE = 3.0
CAR_PARTS = {"carr", "Retrovisor.001", "grade2", "grade3", "macanetaCopia", "Cube.001",
             "roda.000", "roda.001", "roda.002", "roda.003"}

MAT_ROLE = {
    "CARR": "paint", "VD": "glass", "LN": "tail", "Material.883": "chrome", "Alloy.000": "chrome",
    "Material.004": "trim", "Material.005": "trim", "Material.006": "trim", "Material.007": "trim",
    "Material.008": "trim", "GRADES": "trim", "Material.766": "chrome",
    "Material.003": "tire", "Material.002": "rim", "Material.1009": "barrel",
}
SUBSURF_LEVEL = {"carr": 1, "Retrovisor.001": 1, "macanetaCopia": 1, "Cube.001": 1}
DECIMATE = {"paint": 1.0, "trim": 0.6, "tire": 0.14, "rim": 0.3, "barrel": 0.3, "glass": 0.7}  # paint kept whole: decimating it rippled the doors

bpy.ops.wm.open_mainfile(filepath=SRC, load_ui=False, use_scripts=False)
scene = bpy.context.scene


def activate(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


# ------------------------------------------------------------------ 1. keep the car, bake it
for o in list(scene.objects):
    if o.name not in CAR_PARTS:
        bpy.data.objects.remove(o, do_unlink=True)

for o in scene.objects:
    for m in o.modifiers:
        if m.type == "SUBSURF":
            m.levels = m.render_levels = SUBSURF_LEVEL.get(o.name, 1)

dg = bpy.context.evaluated_depsgraph_get()
baked = []
for o in list(scene.objects):
    ev = o.evaluated_get(dg)
    mesh = bpy.data.meshes.new_from_object(ev, preserve_all_data_layers=True, depsgraph=dg)
    mesh.transform(o.matrix_world)
    new = bpy.data.objects.new(o.name + "_baked", mesh)
    scene.collection.objects.link(new)
    baked.append(new)
for o in [o for o in scene.objects if o not in baked]:
    bpy.data.objects.remove(o, do_unlink=True)

# ------------------------------------------------------------------ 2. studs, facing, ground
lo = Vector([min((o.matrix_world @ Vector(c))[i] for o in baked for c in o.bound_box) for i in range(3)])
hi = Vector([max((o.matrix_world @ Vector(c))[i] for o in baked for c in o.bound_box) for i in range(3)])
centre = Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z))
xf = Matrix.Rotation(math.radians(90), 4, "Z") @ Matrix.Scale(STUDS_PER_METRE, 4) @ Matrix.Translation(-centre)
for o in baked:
    o.data.transform(xf)
    o.data.update()

# ------------------------------------------------------------------ 3. split into game parts
def split_by_role(obj):
    """Return {role: [bmesh-faces...]} as new objects per role."""
    out = {}
    roles = {}
    for i, slot in enumerate(obj.material_slots):
        roles[i] = MAT_ROLE.get(slot.material.name if slot.material else "", "trim")
    for role in set(roles.values()):
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if roles.get(f.material_index) != role], context="FACES")
        if len(bm.faces) == 0:
            bm.free()
            continue
        me = bpy.data.meshes.new(f"{obj.name}_{role}")
        bm.to_mesh(me)
        bm.free()
        part = bpy.data.objects.new(me.name, me)
        scene.collection.objects.link(part)
        out[role] = part
    bpy.data.objects.remove(obj, do_unlink=True)
    return out


def decimate(obj, ratio):
    if ratio >= 1:
        return
    mod = obj.modifiers.new("Dec", "DECIMATE")
    mod.ratio = ratio
    activate(obj)
    bpy.ops.object.modifier_apply(modifier=mod.name)


def smooth(obj, degrees=50):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    lim = math.radians(degrees)
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > lim:
            e.smooth = False
    bm.to_mesh(obj.data)
    bm.free()


def join(objs, name):
    objs = [o for o in objs if o]
    if not objs:
        return None
    activate(objs[0])
    for o in objs[1:]:
        o.select_set(True)
    bpy.ops.object.join()
    objs[0].name = objs[0].data.name = name
    return objs[0]


groups = {}            # role -> [objects]
wheels = []
for o in list(baked):
    is_wheel = o.name.startswith("roda")
    parts = split_by_role(o)
    if is_wheel:
        wheels.append(parts)
    else:
        for role, part in parts.items():
            groups.setdefault(role, []).append(part)

for role, objs in groups.items():
    for o in objs:
        decimate(o, DECIMATE.get(role, 1))

# wheels: name by position after the transform (front = +Y, left = -X)
for parts in wheels:
    ref = parts.get("tire") or next(iter(parts.values()))
    c = sum((ref.matrix_world @ Vector(v.co) for v in ref.data.vertices), Vector()) / len(ref.data.vertices)
    wid = ("F" if c.y > 0 else "R") + ("L" if c.x < 0 else "R")
    for role, part in parts.items():
        decimate(part, DECIMATE.get(role, 1))
        part.name = part.data.name = {"tire": f"Wheel_{wid}", "rim": f"Wheel_{wid}_Rim", "barrel": f"Wheel_{wid}_Barrel"}[role]
        smooth(part, 45)

# glass: windows vs headlight lenses (front, below the hood line)
glass = join(groups.get("glass", []), "GlassAll")
bm = bmesh.new()
bm.from_mesh(glass.data)
front_y = max(v.co.y for v in bm.verts)
heads = [f for f in bm.faces if f.calc_center_median().y > front_y - 2.2 and f.calc_center_median().z < 2.9]
print("headlight faces", len(heads), "window faces", len(bm.faces) - len(heads))
bm.free()


def take_faces(src, pred, name):
    bm = bmesh.new()
    bm.from_mesh(src.data)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if not pred(f)], context="FACES")
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    scene.collection.objects.link(o)
    return o


is_head = lambda f: f.calc_center_median().y > front_y - 2.2 and f.calc_center_median().z < 2.9
take_faces(glass, lambda f: is_head(f) and f.calc_center_median().x > 0, "Light_Head_R")
take_faces(glass, lambda f: is_head(f) and f.calc_center_median().x <= 0, "Light_Head_L")
take_faces(glass, lambda f: not is_head(f), "Glass")
bpy.data.objects.remove(glass, do_unlink=True)

tail = join(groups.get("tail", []), "TailAll")
take_faces(tail, lambda f: f.calc_center_median().x > 0, "Light_Tail_R")
take_faces(tail, lambda f: f.calc_center_median().x <= 0, "Light_Tail_L")
bpy.data.objects.remove(tail, do_unlink=True)

join(groups.get("paint", []), "Shell")
join(groups.get("trim", []), "Trim")
join(groups.get("chrome", []), "Chrome")
for name in ("Shell", "Trim", "Chrome", "Glass", "Light_Head_L", "Light_Head_R", "Light_Tail_L", "Light_Tail_R"):
    o = scene.objects.get(name)
    if o:
        smooth(o, 50)

# ------------------------------------------------------------------ 4. lights: smoked lens + lamp inside
def lens_and_lamp(name, lens_name, inward):
    lens = scene.objects[name]
    lens.name = lens.data.name = lens_name
    bm = bmesh.new()
    bm.from_mesh(lens.data)
    c = sum((v.co for v in bm.verts), Vector()) / len(bm.verts)
    for v in bm.verts:                       # shrink toward the centre and sink behind the lens
        v.co = c + (v.co - c) * 0.6 + inward * 0.12
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    lamp = bpy.data.objects.new(name, me)
    scene.collection.objects.link(lamp)
    smooth(lamp, 50)


for side, sx in (("L", -1), ("R", 1)):
    lens_and_lamp(f"Light_Head_{side}", f"HeadLens_{side}", Vector((-sx * 0.3, -1, 0)).normalized())
    lens_and_lamp(f"Light_Tail_{side}", f"TailLens_{side}", Vector((-sx * 0.3, 1, 0)).normalized())

# ------------------------------------------------------------------ 5. clean tyres (the decimated tread was jagged)
def lathe(name, profile, centre, side, segments=40):
    bm = bmesh.new()
    rings = [[bm.verts.new((centre.x + side * dx, centre.y + r * math.cos(a), centre.z + r * math.sin(a))) for (r, dx) in profile]
             for a in (2 * math.pi * i / segments for i in range(segments))]
    n = len(profile)
    for i in range(segments):
        a, b = rings[i], rings[(i + 1) % segments]
        for j in range(n):
            bm.faces.new((a[j], a[(j + 1) % n], b[(j + 1) % n], b[j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    scene.collection.objects.link(o)
    smooth(o, 55)
    return o


for wid in ("FL", "FR", "RL", "RR"):
    old = scene.objects[f"Wheel_{wid}"]
    vs = [v.co for v in old.data.vertices]
    c = sum(vs, Vector()) / len(vs)
    R = (max(v.z for v in vs) - min(v.z for v in vs)) / 2
    h = (max(v.x for v in vs) - min(v.x for v in vs)) / 2
    rim = scene.objects[f"Wheel_{wid}_Rim"]
    r_in = max(((v.co - c) * Vector((0, 1, 1))).length for v in rim.data.vertices) - 0.02
    bpy.data.objects.remove(old, do_unlink=True)
    side = 1 if c.x > 0 else -1
    lathe(f"Wheel_{wid}", [(r_in, -h + 0.04), (r_in + 0.12, -h), (R - 0.1, -h + 0.03), (R, -h + 0.16), (R, h - 0.16),
                           (R - 0.1, h - 0.03), (r_in + 0.12, h), (r_in, h - 0.04)], c, side)

# ------------------------------------------------------------------ 6a. remove the source model's fake-interior panel
trim = scene.objects["Trim"]
bm = bmesh.new()
bm.from_mesh(trim.data)
inside = [f for f in bm.faces if abs(f.calc_center_median().x) < 2.6 and -4.8 < f.calc_center_median().y < 3.0
          and 1.9 < f.calc_center_median().z < 3.6]
print("fake interior trim faces removed:", len(inside))
bmesh.ops.delete(bm, geom=inside, context="FACES")
bm.to_mesh(trim.data)
bm.free()

# ------------------------------------------------------------------ 6. inner cabin skin from the body itself
shell = scene.objects["Shell"]
# The source mesh also has hidden faces on its mirror plane (x = 0) and inner walls inside the cabin;
# they are never visible from outside and would stand in the middle of the cabin.
bm = bmesh.new()
bm.from_mesh(shell.data)
bm.normal_update()
walls = [f for f in bm.faces if abs(f.normal.x) > 0.6 and (
    abs(f.calc_center_median().x) < 0.08 or
    (abs(f.calc_center_median().x) < 2.3 and -4.8 < f.calc_center_median().y < 3.0 and 1.0 < f.calc_center_median().z < 3.4))]
print("hidden inner wall faces removed:", len(walls))
bmesh.ops.delete(bm, geom=walls, context="FACES")
bm.to_mesh(shell.data)
bm.free()
# The source body has a flat floor pan at ~z 1.8 inside the cabin: too high for a seated avatar to fit
# under the roof, and it would hide the seats. Remove it over the cabin; the kit's carpet floor replaces it.
bm = bmesh.new()
bm.from_mesh(shell.data)
bm.normal_update()
pan = [f for f in bm.faces if abs(f.calc_center_median().x) < 2.7 and -5.0 < f.calc_center_median().y < 3.2
       and f.calc_center_median().z < 2.4 and abs(f.normal.z) > 0.6]
print("floor-pan faces removed:", len(pan))
bmesh.ops.delete(bm, geom=pan, context="FACES")
bm.to_mesh(shell.data)
bm.free()

bm = bmesh.new()
bm.from_mesh(shell.data)
bm.normal_update()
bmesh.ops.delete(bm, geom=[f for f in bm.faces if not (-5.0 < f.calc_center_median().y < 3.0 and f.calc_center_median().z > 1.15)
                           or f.normal.z < -0.6], context="FACES")
for v in bm.verts:                           # pull 0.08 toward the cabin's centre line
    axis = Vector((0, v.co.y, 2.8))
    v.co += (axis - v.co).normalized() * 0.08
bm.normal_update()
for f in bm.faces:                           # every face must look into the cabin (Roblox draws one side)
    if f.normal.dot(Vector((0, f.calc_center_median().y, 2.8)) - f.calc_center_median()) < 0:
        f.normal_flip()
upper = bm.copy()
bmesh.ops.delete(upper, geom=[f for f in upper.faces if f.calc_center_median().z <= 3.28], context="FACES")
bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.calc_center_median().z > 3.28], context="FACES")
liner_up = bpy.data.objects.new("Headliner", bpy.data.meshes.new("Headliner"))
upper.to_mesh(liner_up.data)
upper.free()
liner_low = bpy.data.objects.new("DoorSkin", bpy.data.meshes.new("DoorSkin"))
bm.to_mesh(liner_low.data)
bm.free()
for o in (liner_up, liner_low):
    scene.collection.objects.link(o)
    decimate(o, 0.5)          # only seen from inside: half the detail is plenty
    smooth(o, 50)

# ------------------------------------------------------------------ 7. cockpit fitted to this cabin
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import interior_kit  # noqa: E402

info = interior_kit.build(style=STYLE, c=interior_kit.Cabin(
    face_y=1.8, dash_top=3.4, dash_front_y=3.2, floor_z=1.0, half_belt=2.65, half_door=2.95, belt_z=3.28,
    roof_z=4.72, seat_y=-0.3, rear_seat_y=-3.1, b_pillar_y=-2.15, ws_top_y=0.5))
interior = scene.objects["Interior"]
join([interior, liner_low], "Interior")

# ------------------------------------------------------------------ 8. report + save + export
objs = [o for o in scene.objects if o.type == "MESH"]
total = 0
for o in sorted(objs, key=lambda o: o.name):
    o.data.calc_loop_triangles()
    n = len(o.data.loop_triangles)
    total += n
    print(f"  {o.name:22}{n:>7}")
print(f"  {'TOTAL':22}{total:>7}")
lo = Vector([min(v.co[i] for o in objs for v in o.data.vertices) for i in range(3)])
hi = Vector([max(v.co[i] for o in objs for v in o.data.vertices) for i in range(3)])
print("size studs", [round(h - l, 2) for l, h in zip(lo, hi)], "lo", [round(v, 2) for v in lo], "hi", [round(v, 2) for v in hi])
for o in objs:
    if o.name.startswith("Wheel_") and o.name.count("_") == 1:
        vs = [v.co for v in o.data.vertices]
        c = sum(vs, Vector()) / len(vs)
        r = (max(v.z for v in vs) - min(v.z for v in vs)) / 2
        print(f"  {o.name}: centre {tuple(round(x, 2) for x in c)} radius {r:.2f}")
glass = scene.objects["Glass"]
gz = [v.co for v in glass.data.vertices]
print("glass z range", round(min(v.z for v in gz), 2), round(max(v.z for v in gz), 2),
      "y range", round(min(v.y for v in gz), 2), round(max(v.y for v in gz), 2))
shell = scene.objects["Shell"]
sv = [v.co for v in shell.data.vertices]
for y in (2.0, 1.0, 0.0, -1.0, -2.0, -3.0):
    band = [v for v in sv if abs(v.y - y) < 0.25]
    if band:
        print(f"  y={y:+.1f}: shell top z {max(v.z for v in band):.2f}, half width {max(abs(v.x) for v in band):.2f}")
bpy.ops.object.select_all(action="DESELECT")
for o in objs:
    o.select_set(True)
bpy.ops.export_scene.fbx(filepath=os.path.join(OUT, STEM + ".fbx"), use_selection=True, object_types={"MESH"},
                         axis_forward="-Z", axis_up="Y", apply_unit_scale=True, apply_scale_options="FBX_SCALE_NONE",
                         mesh_smooth_type="OFF", add_leaf_bones=False, bake_anim=False)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, STEM + ".blend"))

# preview-only: screen images on the display + phone (the game draws live UI there)
prev_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "exports", "preview")


def screen_image(name, path, center, w, h, extra=Matrix.Identity(4)):
    if not os.path.exists(path):
        return
    bpy.ops.mesh.primitive_plane_add(size=1)
    pl = bpy.context.active_object
    pl.name = name
    pl.scale = (w, h, 1)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    pl.matrix_world = Matrix.Translation(center) @ extra @ Matrix.Rotation(math.radians(90), 4, "X")
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.remove(nt.nodes["Principled BSDF"])
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = bpy.data.images.load(path)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Strength"].default_value = 1.4
    nt.links.new(tex.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], nt.nodes["Material Output"].inputs["Surface"])
    pl.data.materials.append(m)


for key, img in (("display", "screen_gps_wide.png"), ("cluster", "screen_cluster.png"), ("passenger", "screen_passenger.png")):
    if key not in info:
        continue
    sc_c, sc_w, sc_h = info[key]
    screen_image("Preview_" + key, os.path.join(prev_dir, img), sc_c, sc_w, sc_h)
pc, yaw = info["phone"]
phone_img = "screen_phone_gps.png" if STYLE == "vintage" else "screen_phone.png"   # vintage: the phone is the GPS
screen_image("Preview_phone", os.path.join(prev_dir, phone_img), pc + yaw @ Vector((0, -0.05, 0)), 0.27, 0.5, yaw)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, STEM + "_preview.blend"))
